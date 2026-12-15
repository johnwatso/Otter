"""Check the local Sparkle feed and an optional macOS release build."""
import argparse
import base64
from pathlib import Path
import plistlib
import subprocess
import xml.etree.ElementTree as ET


SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def read_feed(data):
    releases = {}
    for item in ET.fromstring(data).findall("./channel/item"):
        build = int(item.findtext(SPARKLE + "version", "0"))
        version = item.findtext(SPARKLE + "shortVersionString")
        archive = item.find("enclosure")
        if build <= 0 or build in releases or not version or archive is None:
            raise ValueError(f"Invalid or duplicate appcast entry for build {build}")
        url = archive.get("url", "")
        size = int(archive.get("length", "0"))
        signature = base64.b64decode(archive.get(SPARKLE + "edSignature", ""), validate=True)
        if not url.startswith("https://") or size <= 0 or len(signature) != 64:
            raise ValueError(f"Invalid archive metadata for build {build}")
        releases[build] = (version, url, size, signature)
    if not releases:
        raise ValueError("Appcast contains no releases")
    return releases


def check_update(current, previous):
    for build, archive in current.items():
        if build in previous and previous[build] != archive:
            raise ValueError(f"Build {build} already identifies a different release. Increase the build number.")
        if build not in previous and build <= max(previous):
            raise ValueError(f"New build {build} must exceed {max(previous)}.")
    if max(current) < max(previous):
        raise ValueError("The latest appcast build would go backwards.")


def check_app(app, releases, candidate):
    contents = app / "Contents"
    with (contents / "Info.plist").open("rb") as file:
        info = plistlib.load(file)
    for executable in ("Otter", "otterctl"):
        binary = contents / "MacOS" / executable
        architectures = subprocess.check_output(["lipo", "-archs", str(binary)], text=True).split()
        if not {"arm64", "x86_64"}.issubset(architectures):
            raise ValueError(f"{executable} needs arm64 and x86_64. Found {architectures}.")
    build = int(info["CFBundleVersion"])
    version = info["CFBundleShortVersionString"]
    latest = max(releases)
    if build < latest or (candidate and build == latest):
        raise ValueError(f"Release build {build} must exceed published build {latest}.")
    if build == latest and version != releases[latest][0]:
        raise ValueError(f"Build {build} has already been used for version {releases[latest][0]}.")
    print(f"Verified universal Otter {version} ({build}) and otterctl")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--feed", type=Path, default=Path("docs/appcast.xml"))
    parser.add_argument("--previous", type=Path, help="Appcast before the proposed update")
    parser.add_argument("--app", type=Path, help="Built Otter.app")
    parser.add_argument("--candidate", action="store_true", help="Require a new, unpublished build")
    args = parser.parse_args()
    if args.candidate and not args.app:
        parser.error("--candidate needs --app")
    try:
        releases = read_feed(args.feed.read_bytes())
        if args.previous:
            check_update(releases, read_feed(args.previous.read_bytes()))
        if args.app:
            check_app(args.app, releases, args.candidate)
        print(f"Appcast metadata checked through build {max(releases)}")
    except (OSError, KeyError, ValueError, ET.ParseError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Release check failed: {error}\n")


if __name__ == "__main__":
    main()
