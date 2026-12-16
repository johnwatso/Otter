import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Otter

final class AppIconAssetTests: XCTestCase {
    @MainActor
    func testAppIconRendersDifferentLightAndDarkAppearances() throws {
        let lightImage = try XCTUnwrap(AdaptiveOtterIcon.image(for: .light))
        let darkImage = try XCTUnwrap(AdaptiveOtterIcon.image(for: .dark))
        let lightData = try XCTUnwrap(lightImage.tiffRepresentation)
        let darkData = try XCTUnwrap(darkImage.tiffRepresentation)

        XCTAssertNotEqual(lightData, darkData)
    }
}

final class NetworkShareTests: XCTestCase {
    func testSavedSMBShareBuildsAnEncodedConnectionURL() throws {
        let savedShare = try XCTUnwrap(
            SavedSMBShare(host: "  nas.local  ", path: "/Family Photos/", port: 445)
        )

        XCTAssertEqual(savedShare.displayName, "Family Photos")
        XCTAssertEqual(savedShare.detail, "nas.local/Family Photos")
        XCTAssertEqual(savedShare.connectionURL?.absoluteString, "smb://nas.local/Family%20Photos")
        XCTAssertTrue(savedShare.hasSharePath)
    }

    func testSavedSMBShareWithoutPathUsesServerRootForNativeSharePicker() throws {
        let savedShare = try XCTUnwrap(SavedSMBShare(host: "archive.local"))

        XCTAssertEqual(savedShare.displayName, "archive.local")
        XCTAssertEqual(savedShare.connectionURL?.absoluteString, "smb://archive.local/")
        XCTAssertFalse(savedShare.hasSharePath)
    }

    func testSavedSMBShareRejectsInvalidAddresses() {
        XCTAssertNil(SavedSMBShare(host: ""))
        XCTAssertNil(SavedSMBShare(host: "server.local/path"))
        XCTAssertNil(SavedSMBShare(host: "server.local", port: 70_000))
        // Port 0 is how Keychain records the default SMB port, so it is a
        // valid saved connection rather than an invalid address.
        XCTAssertNotNil(SavedSMBShare(host: "server.local", port: 0))
    }

    func testMountedSuggestionMatchesBonjourDiscoveryIdentity() {
        let suggestion = MountedShareSuggestion(
            displayName: "Media",
            urlString: "smb://Living%20Room%20NAS._smb._tcp.local/Media",
            mountPath: "/Volumes/Media"
        )
        let matchingServer = DiscoveredSMBServer(name: "Living Room NAS", domain: "local.")
        let otherServer = DiscoveredSMBServer(name: "Archive NAS", domain: "local.")

        XCTAssertTrue(suggestion.matches(server: matchingServer))
        XCTAssertFalse(suggestion.matches(server: otherServer))
    }

    func testMountedSuggestionRecognizesTheSameShareAfterFinderRenamesItsMountPoint() {
        let original = MountedShareSuggestion(
            displayName: "Media",
            urlString: "smb://nas.local/Media",
            mountPath: "/Volumes/Media"
        )
        let remounted = MountedShareSuggestion(
            displayName: "Media-1",
            urlString: "smb://nas.local/Media/Movies",
            mountPath: "/Volumes/Media-1"
        )
        let differentShare = MountedShareSuggestion(
            displayName: "Backups",
            urlString: "smb://nas.local/Backups",
            mountPath: "/Volumes/Backups"
        )

        XCTAssertTrue(original.isSameShare(as: remounted))
        XCTAssertFalse(original.isSameShare(as: differentShare))
    }

    func testMountedSuggestionMatchesAnEquivalentCredentialBearingRemountURL() throws {
        let suggestion = MountedShareSuggestion(
            displayName: "Media",
            urlString: "smb://nas.local/Media",
            mountPath: "/Volumes/Media"
        )

        XCTAssertTrue(suggestion.matches(url: try XCTUnwrap(URL(string: "smb://john@NAS/Media/Movies"))))
        XCTAssertFalse(suggestion.matches(url: try XCTUnwrap(URL(string: "smb://nas.local/Backups"))))
        XCTAssertFalse(suggestion.matches(url: try XCTUnwrap(URL(string: "smb://nas.local/"))))
    }

    func testMountedSuggestionMatchesExactSavedShareAcrossServerAliases() throws {
        let suggestion = MountedShareSuggestion(
            displayName: "Vault",
            urlString: "smb://RoonieNAS-Pro.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        let sameShare = try XCTUnwrap(
            SavedSMBShare(host: "RoonieNAS-Pro._smb._tcp.local", path: "Vault")
        )
        let otherShare = try XCTUnwrap(
            SavedSMBShare(host: "RoonieNAS-Pro", path: "Media")
        )
        let serverOnly = try XCTUnwrap(
            SavedSMBShare(host: "RoonieNAS-Pro._smb._tcp.local")
        )

        XCTAssertTrue(suggestion.matches(savedShare: sameShare))
        XCTAssertFalse(suggestion.matches(savedShare: otherShare))
        XCTAssertFalse(suggestion.matches(savedShare: serverOnly))
    }

    func testFinderImportCandidatesPreferTheSelectedBonjourServer() {
        let selectedServer = DiscoveredSMBServer(name: "Living Room NAS", domain: "local.")
        let selectedShare = MountedShareSuggestion(
            displayName: "Media",
            urlString: "smb://Living%20Room%20NAS._smb._tcp.local/Media",
            mountPath: "/Volumes/Media"
        )
        let unrelatedShare = MountedShareSuggestion(
            displayName: "Archive",
            urlString: "smb://archive.local/Archive",
            mountPath: "/Volumes/Archive"
        )

        let candidates = MountedShareSuggestion.finderImportCandidates(
            in: [unrelatedShare, selectedShare],
            for: selectedServer,
            excludingMountPaths: [unrelatedShare.mountPath]
        )

        XCTAssertEqual(candidates, [selectedShare])
    }

    func testInferredShareNameFromURL() {
        XCTAssertEqual(NetworkShare.inferredShareName(from: "smb://server.local/Dawn"), "Dawn")
        XCTAssertEqual(NetworkShare.inferredShareName(from: "smb://server.local/media/Movies"), "Movies")
        XCTAssertEqual(NetworkShare.inferredShareName(from: "smb://server.local/My%20Share"), "My Share")
        XCTAssertNil(NetworkShare.inferredShareName(from: "smb://server.local"))
    }

    func testRecognizesSupportedNetworkProtocols() {
        XCTAssertEqual(NetworkShareProtocol(urlScheme: "smb"), .smb)
        XCTAssertEqual(NetworkShareProtocol(urlScheme: "nfs"), .nfs)
        XCTAssertEqual(NetworkShareProtocol(urlScheme: "https"), .webdav)
        XCTAssertNil(NetworkShareProtocol(urlScheme: "ftp"))

        let nfsShare = NetworkShare(
            displayName: "Archive",
            urlString: "nfs://server.local/export/archive",
            mountPath: "/Volumes/Archive"
        )
        XCTAssertEqual(nfsShare.connectionProtocol, .nfs)
    }

    func testReachabilityUsesTheDefaultPortForEachSupportedProtocol() throws {
        XCTAssertEqual(NetworkReachabilityService.reachabilityPort(for: try XCTUnwrap(URL(string: "smb://nas/Share"))), 445)
        XCTAssertEqual(NetworkReachabilityService.reachabilityPort(for: try XCTUnwrap(URL(string: "nfs://nas/export"))), 2049)
        XCTAssertEqual(NetworkReachabilityService.reachabilityPort(for: try XCTUnwrap(URL(string: "http://nas/dav"))), 80)
        XCTAssertEqual(NetworkReachabilityService.reachabilityPort(for: try XCTUnwrap(URL(string: "https://nas/dav"))), 443)
        XCTAssertEqual(NetworkReachabilityService.reachabilityPort(for: try XCTUnwrap(URL(string: "nfs://nas:2200/export"))), 2200)
    }

    func testSharesOnTheSameServerAreGroupedForPresentation() {
        let media = NetworkShare(
            displayName: "Media",
            urlString: "smb://HomeNAS.local/Media",
            mountPath: "/Volumes/Media"
        )
        let backups = NetworkShare(
            displayName: "Backups",
            urlString: "smb://homenas/Backups",
            mountPath: "/Volumes/Backups"
        )
        let archive = NetworkShare(
            displayName: "Archive",
            urlString: "smb://archive.example.com/Archive",
            mountPath: "/Volumes/Archive"
        )

        let groups = NetworkShareServerGroup.make(from: [media, archive, backups])

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].serverName, "HomeNAS")
        XCTAssertEqual(groups[0].shares.map(\.displayName), ["Media", "Backups"])
        XCTAssertTrue(groups[0].isGrouped)
        XCTAssertEqual(groups[0].shareCountLabel, "2 shares")
        XCTAssertEqual(groups[1].shares, [archive])
        XCTAssertFalse(groups[1].isGrouped)
        XCTAssertEqual(groups[1].shareCountLabel, "1 share")

        XCTAssertEqual(
            NetworkShareServerGroup.diagnosticShares(containing: backups, in: [media, archive, backups]),
            [media, backups]
        )
        XCTAssertEqual(
            NetworkShareServerGroup.diagnosticShares(containing: archive, in: [media, archive, backups]),
            [archive]
        )
    }

    func testBonjourServerDisplayNameOmitsServiceSuffix() {
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://Living%20Room%20NAS._smb._tcp.local/Media",
            mountPath: "/Volumes/Media"
        )

        XCTAssertEqual(share.serverDisplayName, "Living Room NAS")
    }

    func testCustomServerNameNamesEveryShareOnAnyServer() throws {
        let media = NetworkShare(displayName: "Media", urlString: "smb://192.168.1.20/Media", mountPath: "/Volumes/Media")
        let backups = NetworkShare(displayName: "Backups", urlString: "smb://192.168.1.20/Backups", mountPath: "/Volumes/Backups")
        let named = NetworkShare(displayName: "Archive", urlString: "smb://homenas.local/Archive", mountPath: "/Volumes/Archive")

        XCTAssertTrue(media.isAddressedByIP)
        XCTAssertFalse(named.isAddressedByIP)
        XCTAssertTrue(NetworkShare(displayName: "V6", urlString: "smb://[fe80::1]/V6", mountPath: "/Volumes/V6").isAddressedByIP)

        let serverNames = [
            try XCTUnwrap(media.serverIdentity): "Basement NAS",
            try XCTUnwrap(named.serverIdentity): "Upstairs NAS"
        ]
        let groups = NetworkShareServerGroup.make(from: [media, backups, named], serverNames: serverNames)
        XCTAssertEqual(groups.map(\.serverName), ["Basement NAS", "Upstairs NAS"])
        XCTAssertEqual(backups.serverDisplayName(customNames: serverNames), "Basement NAS")
        XCTAssertEqual(named.serverDisplayName(customNames: serverNames), "Upstairs NAS")
        XCTAssertEqual(NetworkShareServerGroup.make(from: [media]).first?.serverName, "192.168.1.20")

        // Blank names are dropped, and preferences saved before server names existed still load.
        var preferences = AppPreferences()
        preferences.serverNames = ["192.168.1.20": "  Basement NAS ", "10.0.0.2": "   "]
        preferences.normalize()
        XCTAssertEqual(preferences.serverNames, ["192.168.1.20": "Basement NAS"])
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: JSONEncoder().encode(preferences))
        XCTAssertEqual(decoded.serverNames, ["192.168.1.20": "Basement NAS"])
        XCTAssertEqual(try JSONDecoder().decode(AppPreferences.self, from: Data("{}".utf8)).serverNames, [:])
    }

    func testDefaultMountPathPrefersShareName() {
        XCTAssertEqual(
            NetworkShare.defaultMountPath(displayName: "Anything", urlString: "smb://server.local/Dawn"),
            "/Volumes/Dawn"
        )
        XCTAssertEqual(
            NetworkShare.defaultMountPath(displayName: "Backups", urlString: "smb://server.local"),
            "/Volumes/Backups"
        )
        XCTAssertEqual(
            NetworkShare.defaultMountPath(displayName: "  ", urlString: "smb://server.local"),
            "/Volumes/Share"
        )
    }

    func testNormalizedMountPathFallsBackForEmptyAndRootPaths() {
        for invalidPath in ["", "   ", "/", "/Volumes", "/Volumes/"] {
            XCTAssertEqual(
                NetworkShare.normalizedMountPath(invalidPath, displayName: "Dawn", urlString: "smb://server.local/Dawn"),
                "/Volumes/Dawn",
                "Path \"\(invalidPath)\" should fall back to the default"
            )
        }
    }

    func testNormalizedMountPathKeepsVolumesPaths() {
        XCTAssertEqual(
            NetworkShare.normalizedMountPath("/Volumes/Media", displayName: "Dawn", urlString: "smb://server.local/Dawn"),
            "/Volumes/Media"
        )
    }

    func testNormalizedMountPathMapsRelativeAndForeignPathsIntoVolumes() {
        XCTAssertEqual(
            NetworkShare.normalizedMountPath("Media", displayName: "Dawn", urlString: "smb://server.local/Dawn"),
            "/Volumes/Media"
        )
        XCTAssertEqual(
            NetworkShare.normalizedMountPath("/tmp/Media", displayName: "Dawn", urlString: "smb://server.local/Dawn"),
            "/Volumes/Media"
        )
    }

    func testDecodingDefaultsNewFieldsToFalse() throws {
        let json = """
        {
            "id": "00000000-0000-0000-0000-000000000001",
            "displayName": "Dawn",
            "urlString": "smb://server.local/Dawn",
            "mountPath": "/Volumes/Dawn",
            "keepMounted": true,
            "mountAtLaunch": true,
            "createdAt": 0,
            "updatedAt": 0
        }
        """

        let share = try JSONDecoder().decode(NetworkShare.self, from: Data(json.utf8))
        XCTAssertEqual(share.connectionMode, .keepConnected)
        XCTAssertEqual(share.pauseState, .inactive)
        XCTAssertFalse(share.wakeOnLAN.isEnabled)
        XCTAssertEqual(share.wakeOnLAN.broadcastAddress, WakeOnLANConfiguration.defaultBroadcastAddress)
        XCTAssertEqual(share.wakeOnLAN.port, WakeOnLANConfiguration.defaultPort)
        XCTAssertFalse(share.rules.hasVPNRule)
        XCTAssertFalse(share.rules.hasWiFiNetworkRule)
        XCTAssertTrue(share.prefersIPv4)
        XCTAssertTrue(share.cachedIPAddresses.isEmpty)
        XCTAssertFalse(share.cachedIPAddressesAreSessionVerified)
        XCTAssertTrue(share.ipAddressChangeObservations.isEmpty)
    }

    func testLegacySingleAddressMigratesIntoDualStackCache() throws {
        let json = """
        {
            "id": "00000000-0000-0000-0000-000000000001",
            "displayName": "Dawn",
            "urlString": "smb://server.local/Dawn",
            "mountPath": "/Volumes/Dawn",
            "keepMounted": true,
            "mountAtLaunch": true,
            "cachedIPAddress": "192.168.1.20",
            "createdAt": 0,
            "updatedAt": 0
        }
        """

        let share = try JSONDecoder().decode(NetworkShare.self, from: Data(json.utf8))

        XCTAssertTrue(share.prefersIPv4)
        XCTAssertEqual(share.cachedIPAddresses, ["192.168.1.20"])
        XCTAssertEqual(share.cachedIPAddress, "192.168.1.20")
        XCTAssertFalse(share.cachedIPAddressesAreSessionVerified)
    }

    func testIPAddressIdentification() {
        XCTAssertTrue(NetworkShare.isIPAddress("127.0.0.1"))
        XCTAssertTrue(NetworkShare.isIPAddress("192.168.1.1"))
        XCTAssertTrue(NetworkShare.isIPAddress("2001:0db8:85a3:0000:0000:8a2e:0370:7334"))
        XCTAssertTrue(NetworkShare.isIPAddress("::1"))

        XCTAssertFalse(NetworkShare.isIPAddress("localhost"))
        XCTAssertFalse(NetworkShare.isIPAddress("my-nas.local"))
        XCTAssertFalse(NetworkShare.isIPAddress("apple.com"))
    }

    func testDualStackCacheDefaultsToIPv4AndCanPreferIPv6() {
        var share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            cachedIPAddresses: ["fd00::20", "192.168.1.20"]
        )

        XCTAssertEqual(share.orderedCachedIPAddresses, ["192.168.1.20", "fd00::20"])
        XCTAssertEqual(share.cachedIPAddress, "192.168.1.20")

        share.prefersIPv4 = false
        XCTAssertEqual(share.orderedCachedIPAddresses, ["fd00::20", "192.168.1.20"])
        XCTAssertEqual(share.cachedIPAddress, "fd00::20")
    }

    func testScopedIPv6AddressIsRecognized() {
        XCTAssertTrue(NetworkShare.isIPv6Address("fe80::1%en0"))
        XCTAssertFalse(NetworkShare.isIPv4Address("fe80::1%en0"))
    }

    func testDNSResolutionUsesInjectedResolver() async {
        let resolved = await NetworkShare.resolveIPAddress(
            for: "server.local",
            using: StubHostResolver(result: "192.168.1.20")
        )
        XCTAssertEqual(resolved, "192.168.1.20")

        let invalid = await NetworkShare.resolveIPAddress(
            for: "missing.local",
            using: StubHostResolver(result: nil)
        )
        XCTAssertNil(invalid)
    }

    func testBonjourSMBServiceIdentityIsParsedBeforeAddressLookup() {
        XCTAssertEqual(
            SystemHostResolver.bonjourServiceIdentity(for: "Living Room NAS._smb._tcp.local"),
            BonjourServiceIdentity(name: "Living Room NAS", type: "_smb._tcp.", domain: "local.")
        )
        XCTAssertNil(SystemHostResolver.bonjourServiceIdentity(for: "living-room-nas.local"))
    }

    func testResolvedIPAddressCacheKeepsHostnameAndTracksInstability() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        var share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )

        XCTAssertEqual(
            share.recordSessionVerifiedIPAddress("192.168.1.20", observedAt: now.addingTimeInterval(-300)),
            .initial
        )
        XCTAssertEqual(
            share.recordSessionVerifiedIPAddress("192.168.1.20", observedAt: now.addingTimeInterval(-200)),
            .unchanged
        )
        XCTAssertEqual(
            share.recordSessionVerifiedIPAddress("192.168.1.21", observedAt: now.addingTimeInterval(-100)),
            .changed(recentChangeCount: 1)
        )
        XCTAssertEqual(
            share.recordSessionVerifiedIPAddress("192.168.1.22", observedAt: now),
            .changed(recentChangeCount: 2)
        )

        XCTAssertEqual(share.host, "server.local")
        XCTAssertEqual(share.cachedIPAddress, "192.168.1.22")
        XCTAssertTrue(share.cachedIPAddressesAreSessionVerified)
        XCTAssertEqual(share.recentIPAddressChangeCount(at: now), 2)
        XCTAssertTrue(share.hasUnstableIPAddress(at: now))
    }

    func testMountOverrideRequiresSessionEvidenceOrUserApproval() throws {
        let configuredURL = try XCTUnwrap(URL(string: "smb://server.local/Media"))
        let verifiedURL = try XCTUnwrap(URL(string: "smb://192.168.1.20/Media"))
        let aliasURL = try XCTUnwrap(URL(string: "smb://server/Media"))
        let otherPathURL = try XCTUnwrap(URL(string: "smb://192.168.1.20/Private"))
        let unverified = NetworkShare(
            displayName: "Media",
            urlString: configuredURL.absoluteString,
            mountPath: "/Volumes/Media",
            cachedIPAddress: "192.168.1.20"
        )
        let verified = NetworkShare(
            displayName: "Media",
            urlString: configuredURL.absoluteString,
            mountPath: "/Volumes/Media",
            cachedIPAddress: "192.168.1.20",
            cachedIPAddressesAreSessionVerified: true
        )

        XCTAssertFalse(MountOverrideTrust.none.authorizes(verifiedURL, for: verified))
        XCTAssertFalse(MountOverrideTrust.none.authorizes(aliasURL, for: verified))
        XCTAssertFalse(MountOverrideTrust.sessionVerifiedAddress.authorizes(verifiedURL, for: unverified))
        XCTAssertTrue(MountOverrideTrust.sessionVerifiedAddress.authorizes(verifiedURL, for: verified))
        XCTAssertTrue(MountOverrideTrust.userApprovedDiagnostic.authorizes(verifiedURL, for: unverified))
        XCTAssertFalse(MountOverrideTrust.userApprovedDiagnostic.authorizes(otherPathURL, for: verified))
    }

    func testLegacyRuleActionFieldsRemainDecodable() throws {
        let legacyJSON = """
        {
            "wifiNetworkName": "Home",
            "wifiNetworkAction": "disconnect",
            "registeredSubnets": ["192.168.1.0/24"],
            "vpnRuleEnabled": true,
            "vpnName": "Work VPN",
            "vpnAction": "disconnect"
        }
        """

        let rules = try JSONDecoder().decode(ShareRules.self, from: Data(legacyJSON.utf8))

        XCTAssertEqual(rules.requiredWiFiNetworkName, "Home")
        XCTAssertEqual(rules.registeredSubnets, ["192.168.1.0/24"])
        XCTAssertEqual(rules.requiredVPNName, "Work VPN")
        XCTAssertTrue(rules.connectVPNAutomatically)
    }

    func testVPNRuleDecodesManualConnectionPreference() throws {
        let json = """
        {
            "vpnRuleEnabled": true,
            "vpnName": "Work VPN",
            "connectVPNAutomatically": false
        }
        """

        let rules = try JSONDecoder().decode(ShareRules.self, from: Data(json.utf8))

        XCTAssertTrue(rules.hasVPNRule)
        XCTAssertFalse(rules.connectVPNAutomatically)
        XCTAssertFalse(rules.shouldConnectVPNAutomatically)
    }

    func testEditorDraftPreservesPauseState() {
        let resumeAt = Date().addingTimeInterval(3_600)
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            pauseState: .paused(until: resumeAt)
        )

        XCTAssertEqual(DraftShare(share: share).pauseState, .paused(until: resumeAt))
    }

    func testEditorDraftRetiresNetworkRestrictionsWhilePreservingVPNRules() {
        let networkOnlyShare = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(wifiNetworkName: "Home")
        )
        let networkDraft = DraftShare(share: networkOnlyShare)

        XCTAssertFalse(networkDraft.usesVPNRule)
        XCTAssertFalse(networkDraft.rules.hasNetworkRule)
        XCTAssertFalse(networkDraft.rules.hasVPNRule)

        let vpnOnlyShare = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(
                vpnRuleEnabled: true,
                vpnName: "Work VPN",
                connectVPNAutomatically: false
            )
        )
        let vpnDraft = DraftShare(share: vpnOnlyShare)

        XCTAssertTrue(vpnDraft.usesVPNRule)
        XCTAssertFalse(vpnDraft.connectVPNAutomatically)
        XCTAssertEqual(vpnDraft.rules.requiredVPNName, "Work VPN")
        XCTAssertFalse(vpnDraft.rules.shouldConnectVPNAutomatically)
    }

    func testEditorDraftRetiresLegacyUnnamedVPNRule() {
        let legacyShare = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(
                wifiNetworkName: "Home",
                vpnRuleEnabled: true,
                vpnName: ""
            )
        )

        let draft = DraftShare(share: legacyShare)

        XCTAssertFalse(draft.usesVPNRule)
        XCTAssertFalse(draft.rules.hasNetworkRule)
        XCTAssertFalse(draft.rules.hasVPNRule)
    }

    func testEditorDraftDefaultsToKeepConnectedAndHidesRemoteAccessForIt() {
        var draft = DraftShare(share: nil)

        XCTAssertEqual(draft.connectionMode, .keepConnected)
        XCTAssertFalse(draft.showsRemoteAccess)

        for mode in [ConnectionMode.adaptive, .manual, .connectOnce] {
            draft.connectionMode = mode
            XCTAssertTrue(draft.showsRemoteAccess, "\(mode) configures its route")
        }
    }

    func testEditorDraftKeepsVPNConfigurationWhileKeepConnectedHidesIt() {
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN")
        )
        var draft = DraftShare(share: share)

        draft.connectionMode = .keepConnected

        XCTAssertFalse(draft.showsRemoteAccess)
        XCTAssertTrue(draft.usesVPNRule)
        XCTAssertEqual(draft.rules.requiredVPNName, "Work VPN")
    }
}

final class WakeOnLANConfigurationTests: XCTestCase {
    func testMACAddressNormalizationAcceptsCommonFormats() {
        XCTAssertEqual(WakeOnLANConfiguration.normalizedMACAddress("aa:bb:cc:dd:ee:ff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(WakeOnLANConfiguration.normalizedMACAddress("AA-BB-CC-DD-EE-FF"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(WakeOnLANConfiguration.normalizedMACAddress("aabb.ccdd.eeff"), "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(WakeOnLANConfiguration.normalizedMACAddress("aabbccddeeff"), "AA:BB:CC:DD:EE:FF")
    }

    func testMACAddressNormalizationRejectsInvalidValues() {
        XCTAssertNil(WakeOnLANConfiguration.normalizedMACAddress(""))
        XCTAssertNil(WakeOnLANConfiguration.normalizedMACAddress("AA:BB:CC:DD:EE"))
        XCTAssertNil(WakeOnLANConfiguration.normalizedMACAddress("AA:BB:CC:DD:EE:GG"))
        XCTAssertNil(WakeOnLANConfiguration.normalizedMACAddress("AA BB CC DD EE FF"))
    }

    func testWakeOnLANConfigurationNormalizesDefaults() {
        let configuration = WakeOnLANConfiguration(
            isEnabled: true,
            macAddress: "aa-bb-cc-dd-ee-ff",
            broadcastAddress: " ",
            port: 70_000
        )

        XCTAssertEqual(configuration.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(configuration.broadcastAddress, WakeOnLANConfiguration.defaultBroadcastAddress)
        XCTAssertEqual(configuration.port, 65_535)
    }

    func testWakeOnLANDiscoveryParsesMACAddressAndInterfaceFromARPOutput() {
        let output = "? (192.168.1.25) at aa:bb:cc:dd:ee:ff on en0 ifscope [ethernet]"

        let neighbour = WakeOnLANConfigurationDiscoveryService.parseARPNeighbour(output)

        XCTAssertEqual(neighbour?.macAddress, "AA:BB:CC:DD:EE:FF")
        XCTAssertEqual(neighbour?.interface, "en0")
    }

    func testWakeOnLANDiscoveryRejectsIncompleteARPEntry() {
        XCTAssertNil(WakeOnLANConfigurationDiscoveryService.parseARPNeighbour("? (192.168.1.25) at (incomplete) on en0"))
    }
}

final class WakeOnLANServiceTests: XCTestCase {
    func testMagicPacketLayout() throws {
        let packet = try WakeOnLANService.magicPacket(macAddress: "01:23:45:67:89:AB")
        let macAddressBytes: [UInt8] = [0x01, 0x23, 0x45, 0x67, 0x89, 0xab]

        XCTAssertEqual(packet.count, 102)
        XCTAssertEqual(Array(packet.prefix(6)), Array(repeating: 0xff, count: 6))

        for offset in stride(from: 6, to: packet.count, by: macAddressBytes.count) {
            XCTAssertEqual(Array(packet[offset..<(offset + macAddressBytes.count)]), macAddressBytes)
        }
    }

    func testIPv4BroadcastValidation() {
        XCTAssertTrue(WakeOnLANService.isValidIPv4Address("255.255.255.255"))
        XCTAssertTrue(WakeOnLANService.isValidIPv4Address("192.168.1.255"))
        XCTAssertFalse(WakeOnLANService.isValidIPv4Address("example.local"))
        XCTAssertFalse(WakeOnLANService.isValidIPv4Address("999.999.999.999"))
    }
}

final class ShareRulesEvaluationTests: XCTestCase {
    func testNoRulesAllowsConnectionWithoutForcingMount() {
        let evaluation = ShareRules().evaluate(
            currentWiFiNetworkName: "Home",
            isVPNConnected: false,
            activeVPNNames: []
        )

        XCTAssertEqual(evaluation, .noRules)
    }

    func testWiFiConnectRuleMatchesCaseInsensitively() {
        let rules = ShareRules(wifiNetworkName: "home")

        let matching = rules.evaluate(currentWiFiNetworkName: "Home", isVPNConnected: false, activeVPNNames: [])
        XCTAssertTrue(matching.allowsConnection)
        XCTAssertTrue(matching.shouldAttemptMount)

        let blocked = rules.evaluate(currentWiFiNetworkName: "Coffee Shop", isVPNConnected: false, activeVPNNames: [])
        XCTAssertFalse(blocked.allowsConnection)
        XCTAssertTrue(blocked.shouldDisconnectMountedShare)
        XCTAssertEqual(blocked.blockedStatus, .waitingForAllowedNetwork("the registered network"))
    }

    func testRegisteredSubnetRuleMatchesRegisteredSubnet() {
        let rules = ShareRules(registeredSubnets: ["192.168.50.0/24"])

        // Same subnet, regardless of Wi-Fi vs Ethernet -> succeeds
        let onHomeSubnet = rules.evaluate(
            currentWiFiNetworkName: nil,
            isVPNConnected: false,
            activeVPNNames: [],
            currentIPv4Subnets: ["192.168.50.0/24"]
        )
        XCTAssertTrue(onHomeSubnet.allowsConnection)
        XCTAssertTrue(onHomeSubnet.shouldAttemptMount)

        // Different wired network -> blocked, unlike the legacy Ethernet fallback
        let onForeignSubnet = rules.evaluate(
            currentWiFiNetworkName: nil,
            isVPNConnected: false,
            activeVPNNames: [],
            currentIPv4Subnets: ["10.0.0.0/24"]
        )
        XCTAssertFalse(onForeignSubnet.allowsConnection)
        XCTAssertTrue(onForeignSubnet.shouldDisconnectMountedShare)

        // An arbitrary active VPN cannot bypass a registered-network rule.
        let onVPNElsewhere = rules.evaluate(
            currentWiFiNetworkName: nil,
            isVPNConnected: true,
            activeVPNNames: [],
            currentIPv4Subnets: ["10.0.0.0/24"]
        )
        XCTAssertFalse(onVPNElsewhere.allowsConnection)
    }

    func testSubnetAndWiFiNameEachMatchIndependently() {
        let rules = ShareRules(wifiNetworkName: "Home", registeredSubnets: ["192.168.50.0/24"])

        // Registered subnet matches even when the SSID differs (renamed
        // network) or is unreadable without Location Services access.
        let renamedWiFi = rules.evaluate(
            currentWiFiNetworkName: "New Network Name",
            isVPNConnected: false,
            activeVPNNames: [],
            currentIPv4Subnets: ["192.168.50.0/24"]
        )
        XCTAssertTrue(renamedWiFi.allowsConnection)

        // The Wi-Fi name still matches on its own if the subnet changed.
        let newSubnet = rules.evaluate(
            currentWiFiNetworkName: "Home",
            isVPNConnected: false,
            activeVPNNames: [],
            currentIPv4Subnets: ["192.168.86.0/24"]
        )
        XCTAssertTrue(newSubnet.allowsConnection)
    }

    func testRegisteredSubnetDoesNotTrustForeignEthernet() {
        let rules = ShareRules(wifiNetworkName: "Home", registeredSubnets: ["192.168.50.0/24"])

        // A wired connection on some other network must not count as home
        // once a subnet is registered.
        let foreignEthernet = rules.evaluate(
            currentWiFiNetworkName: nil,
            isVPNConnected: false,
            activeVPNNames: [],
            currentIPv4Subnets: ["10.20.30.0/24"]
        )
        XCTAssertFalse(foreignEthernet.allowsConnection)
    }

    func testConfiguredVPNPathAcceptsIdentifiedAndUnidentifiedTunnels() {
        let rules = ShareRules(vpnRuleEnabled: true, vpnName: "VPN A")

        let onVPNA = rules.evaluate(currentWiFiNetworkName: nil, isVPNConnected: true, activeVPNNames: ["VPN A"])
        XCTAssertTrue(onVPNA.allowsConnection)
        XCTAssertTrue(onVPNA.shouldAttemptMount)

        let onVPNB = rules.evaluate(currentWiFiNetworkName: nil, isVPNConnected: true, activeVPNNames: ["VPN B"])
        XCTAssertTrue(onVPNB.allowsConnection)

        // App-managed Network Extensions such as WireGuard can expose a live
        // tunnel without exposing their profile name to Otter.
        let onUnnamedVPN = rules.evaluate(currentWiFiNetworkName: nil, isVPNConnected: true, activeVPNNames: [])
        XCTAssertTrue(onUnnamedVPN.allowsConnection)

        let disconnected = rules.evaluate(currentWiFiNetworkName: nil, isVPNConnected: false, activeVPNNames: [])
        XCTAssertFalse(disconnected.allowsConnection)
        XCTAssertEqual(disconnected.blockedStatus, .waitingForVPN("VPN A"))
    }

    func testUnnamedVPNRuleNeverMatchesAnArbitraryTunnel() {
        let rules = ShareRules(vpnRuleEnabled: true, vpnName: "")

        let connected = rules.evaluate(currentWiFiNetworkName: nil, isVPNConnected: true, activeVPNNames: [])
        XCTAssertFalse(connected.allowsConnection)
        XCTAssertFalse(connected.shouldAttemptMount)
        XCTAssertEqual(
            connected.blockedStatus,
            .waitingForAllowedNetwork("a VPN selected in this share’s settings")
        )

        let disconnected = rules.evaluate(currentWiFiNetworkName: nil, isVPNConnected: false, activeVPNNames: [])
        XCTAssertFalse(disconnected.allowsConnection)
        XCTAssertEqual(
            disconnected.blockedStatus,
            .waitingForAllowedNetwork("a VPN selected in this share’s settings")
        )
    }

    func testCombinedNetworkAndVPNRulesAllowEitherPath() {
        var rules = ShareRules(wifiNetworkName: "Home")
        rules.vpnRuleEnabled = true
        rules.vpnName = "Work VPN"

        // Wifi matches -> succeeds directly
        let wifiOnlyIsEnough = rules.evaluate(currentWiFiNetworkName: "Home", isVPNConnected: false, activeVPNNames: [])
        XCTAssertTrue(wifiOnlyIsEnough.allowsConnection)

        // Wired Ethernet -> succeeds directly (legacy share with no registered
        // subnet keeps the old any-Ethernet behavior)
        let ethernetOnlyIsEnough = rules.evaluate(currentWiFiNetworkName: nil, isVPNConnected: false, activeVPNNames: [])
        XCTAssertTrue(ethernetOnlyIsEnough.allowsConnection)

        // Unregistered Wi-Fi, no VPN -> blocked
        let foreignWifiNoVPN = rules.evaluate(currentWiFiNetworkName: "Coffee Shop", isVPNConnected: false, activeVPNNames: [])
        XCTAssertFalse(foreignWifiNoVPN.allowsConnection)
        XCTAssertEqual(foreignWifiNoVPN.blockedStatus, .waitingForAllowedNetwork("the registered network or VPN “Work VPN”"))

        // Unregistered Wi-Fi, correct VPN -> succeeds
        let foreignWifiWithVPN = rules.evaluate(currentWiFiNetworkName: "Coffee Shop", isVPNConnected: true, activeVPNNames: ["Work VPN"])
        XCTAssertTrue(foreignWifiWithVPN.allowsConnection)

        // Otter cannot identify another app's profile reliably. A live tunnel
        // triggers the server check; an unusable VPN fails at reachability.
        let foreignWifiWithWrongVPN = rules.evaluate(currentWiFiNetworkName: "Coffee Shop", isVPNConnected: true, activeVPNNames: ["Other VPN"])
        XCTAssertTrue(foreignWifiWithWrongVPN.allowsConnection)
    }
}

final class VPNConnectionIdentityTests: XCTestCase {
    func testWaitingForVPNStatusUsesDirectRecoveryWording() {
        let status = ShareStatus.waitingForVPN("Tunnel to Work")

        XCTAssertEqual(status.label, "Waiting for VPN")
        XCTAssertEqual(status.detail, "Connect to “Tunnel to Work” to access this server.")
        XCTAssertTrue(status.needsAttention)
    }

    func testAppManagedVPNFailureExplainsTheMacOSLimitation() {
        let message = SystemVPNConnectionError.notControllable("Work VPN").localizedDescription

        XCTAssertTrue(message.contains("does not allow Otter to start"))
        XCTAssertTrue(message.contains("managed by another VPN app"))
        XCTAssertTrue(message.contains("Connect it manually"))
    }

    func testUnidentifiedTunnelCountsAsConnectedWithoutInventingAName() {
        let identity = VPNConnectionIdentity(hasActiveTunnel: true, identifiedNames: [])

        XCTAssertTrue(identity.isConnected)
        XCTAssertTrue(identity.hasUnidentifiedTunnel)
        XCTAssertTrue(identity.activeNames.isEmpty)
    }

    func testIdentifiedVPNCountsAsConnectedAndSortsNames() {
        let identity = VPNConnectionIdentity(
            hasActiveTunnel: true,
            identifiedNames: ["Work VPN", "Personal VPN"]
        )

        XCTAssertTrue(identity.isConnected)
        XCTAssertFalse(identity.hasUnidentifiedTunnel)
        XCTAssertEqual(identity.activeNames, ["Personal VPN", "Work VPN"])
    }

    func testProviderNameDoesNotPretendToIdentifyTheActiveProfile() {
        let identity = VPNConnectionIdentity(
            hasActiveTunnel: true,
            identifiedNames: ["WireGuard"],
            hasIdentifiedProfile: false
        )

        XCTAssertTrue(identity.isConnected)
        XCTAssertTrue(identity.hasUnidentifiedTunnel)
        XCTAssertEqual(identity.activeNames, ["WireGuard"])
    }

    func testSystemReportedVPNNameCountsAsConnectedDuringInterfaceRefresh() {
        let identity = VPNConnectionIdentity(
            hasActiveTunnel: false,
            identifiedNames: ["Work VPN"]
        )

        XCTAssertTrue(identity.isConnected)
        XCTAssertFalse(identity.hasUnidentifiedTunnel)
        XCTAssertEqual(identity.activeNames, ["Work VPN"])
    }

    func testVPNVerificationAcceptsAnActiveTunnelBeforeServerCheck() {
        let connected = VPNVerificationResult.connected("Tunnel to Work")
        let different = VPNVerificationResult.differentVPN(
            required: "Tunnel to Work",
            active: ["Personal VPN"]
        )
        let unidentified = VPNVerificationResult.unidentifiedTunnel("Tunnel to Work")

        XCTAssertTrue(connected.isVerified)
        XCTAssertTrue(different.isVerified)
        XCTAssertTrue(unidentified.isVerified)
        XCTAssertTrue(connected.message.contains("will check the server"))
        XCTAssertTrue(different.message.contains("will check the server"))
        XCTAssertTrue(unidentified.message.contains("will check the server"))
    }
}

final class RetryBackoffTests: XCTestCase {
    func testBackoffProgressionAndClamping() {
        XCTAssertEqual(RetryBackoff.delay(afterFailures: 0), 10)
        XCTAssertEqual(RetryBackoff.delay(afterFailures: 1), 10)
        XCTAssertEqual(RetryBackoff.delay(afterFailures: 2), 30)
        XCTAssertEqual(RetryBackoff.delay(afterFailures: 3), 120)
        XCTAssertEqual(RetryBackoff.delay(afterFailures: 4), 300)
        XCTAssertEqual(RetryBackoff.delay(afterFailures: 100), 300)
    }

    func testBackoffWithJitter() {
        for failures in 0...10 {
            let baseDelay = RetryBackoff.delay(afterFailures: failures)
            let maxJitter = min(baseDelay * 0.1, 30.0)
            
            for _ in 0..<100 {
                let delayWithJitter = RetryBackoff.delayWithJitter(afterFailures: failures)
                XCTAssertGreaterThanOrEqual(delayWithJitter, baseDelay - maxJitter)
                XCTAssertLessThanOrEqual(delayWithJitter, baseDelay + maxJitter)
                XCTAssertGreaterThanOrEqual(delayWithJitter, 1.0)
            }
        }
    }

    func testAutomaticRetryBudgetIsBounded() {
        XCTAssertTrue(RetryBackoff.shouldRetry(afterFailures: 0))
        XCTAssertTrue(RetryBackoff.shouldRetry(afterFailures: RetryBackoff.maxAutomaticAttempts - 1))
        XCTAssertFalse(RetryBackoff.shouldRetry(afterFailures: RetryBackoff.maxAutomaticAttempts))
        XCTAssertFalse(RetryBackoff.shouldRetry(afterFailures: RetryBackoff.maxAutomaticAttempts + 1))
    }

    func testUnexpectedDisconnectRecoveryStaysFastAndClampsAtThirtySeconds() {
        XCTAssertEqual(UnexpectedDisconnectRetryPolicy.delay(afterFailures: 0), 2)
        XCTAssertEqual(UnexpectedDisconnectRetryPolicy.delay(afterFailures: 1), 2)
        XCTAssertEqual(UnexpectedDisconnectRetryPolicy.delay(afterFailures: 2), 5)
        XCTAssertEqual(UnexpectedDisconnectRetryPolicy.delay(afterFailures: 3), 10)
        XCTAssertEqual(UnexpectedDisconnectRetryPolicy.delay(afterFailures: 4), 15)
        XCTAssertEqual(UnexpectedDisconnectRetryPolicy.delay(afterFailures: 5), 30)
        XCTAssertEqual(UnexpectedDisconnectRetryPolicy.delay(afterFailures: 100), 30)
    }
}

final class ShareMonitorRegressionTests: XCTestCase {
    @MainActor
    private func makeMonitor(
        _ name: String,
        mount: StubMountService,
        health: StubMountHealthService = StubMountHealthService(),
        network: StubNetworkReachability,
        managed: Bool = false,
        vpn: Bool = false
    ) throws -> (ShareMonitor, SettingsStore, NetworkShare) {
        let suite = "OtterTests.ShareMonitorRegression.\(name)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://192.0.2.1/Media",
            mountPath: "/Volumes/Media",
            connectionMode: vpn ? .adaptive : .keepConnected,
            rules: vpn ? ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: false) : ShareRules()
        )
        let managedConfigurationProvider: (any ManagedConfigurationProviding)?
        if managed {
            let payload = ManagedConfigurationPayload(
                formatVersion: ManagedConfigurationPayload.currentFormatVersion,
                shares: [PortableShareConfiguration(share: share)],
                monitoring: nil
            )
            managedConfigurationProvider = StubManagedConfigurationProvider(payload: payload)
        } else {
            managedConfigurationProvider = nil
        }
        let settings = SettingsStore(
            defaults: defaults,
            credentialStore: RecordingCredentialStore(),
            managedConfigurationProvider: managedConfigurationProvider
        )
        if !managed { settings.addShare(share) }
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mount,
            mountHealthService: health,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: StubVPNConnectionService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )
        return (monitor, settings, try XCTUnwrap(settings.share(id: share.id)))
    }

    @MainActor
    func testHealthChecksDoNotAuthorizeAutomaticUnmount() async throws {
        let health = StubMountHealthService(result: .unresponsive, recoveryResult: true)
        let (monitor, settings, share) = try makeMonitor(
            "Recovery",
            mount: StubMountService(mountedURL: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)),
            health: health,
            network: StubNetworkReachability(isOnline: true, isReachable: true)
        )
        settings.updatePreferences { $0.recoverUnresponsiveMounts = false }
        XCTAssertTrue(share.healthCheck.isEnabled)
        await monitor.evaluate(share, reason: .timer)
        let calls = await health.recoveryCallCount
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testManagedMountPathMismatchConverges() async throws {
        let (monitor, settings, share) = try makeMonitor(
            "Managed",
            mount: StubMountService(mountedURL: URL(fileURLWithPath: "/Volumes/Media-1", isDirectory: true)),
            network: StubNetworkReachability(isOnline: true, isReachable: true),
            managed: true
        )
        XCTAssertTrue(settings.isManagedShare(id: share.id))
        var changes = 0
        let observer = settings.$shares.dropFirst().sink { _ in changes += 1 }
        defer { observer.cancel() }
        // Simulate the settings observer with a fixed bound to avoid an endless loop.
        for _ in 0..<5 {
            let current = try XCTUnwrap(settings.share(id: share.id))
            await monitor.evaluate(current, reason: .configurationChanged)
        }
        XCTAssertLessThanOrEqual(changes, 1)
        XCTAssertEqual(settings.share(id: share.id)?.mountPath, "/Volumes/Media-1")
        settings.pauseShare(id: share.id, until: nil)
        XCTAssertEqual(settings.share(id: share.id)?.mountPath, "/Volumes/Media-1")
        XCTAssertEqual(settings.configurationArchive().shares.first?.mountPath, "/Volumes/Media")
    }

    @MainActor
    func testRecoveryWithOptionalChecksDisabledStillProbesResponsiveness() async throws {
        let health = StubMountHealthService(result: .unresponsive, recoveryResult: true)
        let (monitor, settings, share) = try makeMonitor(
            "RecoveryOnly",
            mount: StubMountService(mountedURL: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)),
            health: health,
            network: StubNetworkReachability(isOnline: true, isReachable: true)
        )
        settings.updatePreferences { $0.recoverUnresponsiveMounts = true }
        settings.updateShare(id: share.id) { $0.healthCheck.isEnabled = false }
        await monitor.evaluate(share, reason: .timer)
        let calls = await health.recoveryCallCount
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testPauseDuringReachabilityPreventsMount() async throws {
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let mount = StubMountService()
        let (monitor, settings, share) = try makeMonitor("Pause", mount: mount, network: network)
        network.onReachabilityCheck = { settings.pauseShare(id: share.id, until: nil) }
        await monitor.evaluate(share, reason: .timer)
        let calls = await mount.mountCallCount
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testAutomationReportsFailedDisconnectAndPartialBatch() async throws {
        let (monitor, _, share) = try makeMonitor(
            "Disconnect",
            mount: StubMountService(unmountError: .netFSFailed(EBUSY)),
            network: StubNetworkReachability(isOnline: true, isReachable: true)
        )
        let result = await monitor.disconnect(share)
        XCTAssertThrowsError(try result.get())
        let response = OtterCommandService.operationResponse([.success("Backup disconnected."), result])
        XCTAssertTrue(response.hasPrefix("error: "))
        XCTAssertTrue(response.contains("Backup disconnected."))
        XCTAssertTrue(response.contains("Couldn't disconnect Media"))
    }

    @MainActor
    func testManualDisconnectDoesNotClaimAPause() async throws {
        let (monitor, settings, share) = try makeMonitor(
            "ManualDisconnect",
            mount: StubMountService(),
            network: StubNetworkReachability(isOnline: true, isReachable: true)
        )
        settings.updateShare(id: share.id) { $0.connectionMode = .manual }
        let results = await monitor.disconnectAll()
        XCTAssertEqual(OtterCommandService.operationResponse(results), "Media was disconnected.")
        XCTAssertFalse(settings.isGloballyPaused)
    }

    @MainActor
    func testAutomationRejectsUnreachableMount() async throws {
        let (monitor, _, share) = try makeMonitor(
            "Unavailable",
            mount: StubMountService(),
            network: StubNetworkReachability(isOnline: true, isReachable: false)
        )
        let result = await monitor.mount(share)
        XCTAssertThrowsError(try result.get())
        XCTAssertTrue(OtterCommandService.operationResponse([result]).hasPrefix("error: "))
    }

    @MainActor
    func testDiagnosticExportUsesDefaultForMissingOrEmptyPath() {
        for path: String? in [nil, ""] {
            let url = OtterCommandService.diagnosticDestination(path)
            XCTAssertEqual(url.deletingLastPathComponent(), SupportDiagnosticsExporter.defaultFileURL().deletingLastPathComponent())
            XCTAssertTrue(url.lastPathComponent.hasPrefix("Otter-diagnostics-"))
        }
        XCTAssertEqual(OtterCommandService.diagnosticDestination("/tmp/report.txt").path, "/tmp/report.txt")
    }

    @MainActor
    func testRemovingShareDuringReachabilityProbePreventsMount() async throws {
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let mount = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let (monitor, settings, share) = try makeMonitor("Removal", mount: mount, network: network)
        network.onReachabilityCheck = { settings.removeShare(id: share.id) }
        await monitor.evaluate(share, reason: .timer)
        XCTAssertNil(settings.share(id: share.id))
        let calls = await mount.mountCallCount
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testUnidentifiedTunnelRespectsAuthenticationBackoff() async throws {
        let mount = StubMountService(mountError: .authenticationFailed)
        let (monitor, _, share) = try makeMonitor(
            "Backoff",
            mount: mount,
            network: StubNetworkReachability(isOnline: true, isReachable: true, isVPNConnected: true, activeVPNNames: []),
            vpn: true
        )
        // All checks occur within the first backoff interval.
        for _ in 0..<8 { await monitor.evaluate(share, reason: .timer) }
        let calls = await mount.mountCallCount
        XCTAssertTrue(monitor.runtimeState(for: share).needsCredentials)
        XCTAssertEqual(calls, 1)
    }
}

final class ShareMonitorRetryTests: XCTestCase {
    @MainActor
    func testPausedShareDoesNotReachOrMountAutomatically() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.Paused"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let resumeAt = Date().addingTimeInterval(3_600)
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            pauseState: .paused(until: resumeAt)
        )
        settings.addShare(share)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let mountService = StubMountService()
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)
        let mountCallCount = await mountService.mountCallCount

        XCTAssertEqual(monitor.status(for: share), .paused(resumeAt))
        XCTAssertEqual(network.canReachCallCount, 0)
        XCTAssertEqual(mountCallCount, 0)
        XCTAssertTrue(settings.share(id: share.id)?.connectionMode == .keepConnected)
    }

    @MainActor
    func testDisconnectPausesWithoutDisablingAutomaticMounting() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.Disconnect"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .keepConnected
        )
        settings.addShare(share)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: StubNetworkReachability(isOnline: true, isReachable: true),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.disconnect(share)

        XCTAssertEqual(monitor.status(for: share), .paused(nil))
        XCTAssertEqual(settings.share(id: share.id)?.pauseState, .paused())
        XCTAssertTrue(settings.share(id: share.id)?.connectionMode == .keepConnected)
    }

    @MainActor
    func testDisconnectingManualShareDoesNotCreateAutomaticMountingPause() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.ManualDisconnect"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .manual
        )
        settings.addShare(share)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: StubNetworkReachability(isOnline: true, isReachable: true),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.disconnect(share)

        XCTAssertEqual(monitor.status(for: share), .disconnected)
        XCTAssertEqual(settings.share(id: share.id)?.pauseState, .inactive)
        XCTAssertFalse(settings.isGloballyPaused)
    }

    @MainActor
    func testDisconnectingAllManualSharesDoesNotPauseGlobally() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.AllManualDisconnect"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .manual
        )
        settings.addShare(share)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: StubNetworkReachability(isOnline: true, isReachable: true),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.disconnectAll()

        XCTAssertEqual(monitor.status(for: share), .disconnected)
        XCTAssertEqual(settings.share(id: share.id)?.pauseState, .inactive)
        XCTAssertFalse(settings.isGloballyPaused)
    }

    @MainActor
    func testUnreachableServerConsumesRetryBudgetAndSchedulesBackoff() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let network = StubNetworkReachability(isOnline: true, isReachable: false)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        let beforeEvaluation = Date()
        await monitor.evaluate(share, reason: .timer)
        let state = monitor.runtimeState(for: share)

        XCTAssertEqual(state.failureCount, 1)
        XCTAssertEqual(state.status, .waitingForNetwork)
        XCTAssertNotNil(state.nextRetryDate)
        XCTAssertGreaterThanOrEqual(state.nextRetryDate ?? .distantPast, beforeEvaluation.addingTimeInterval(9))
        XCTAssertLessThanOrEqual(state.nextRetryDate ?? .distantFuture, Date().addingTimeInterval(11))
    }

    @MainActor
    func testNetworkChangeResetsConsumedRetryBudget() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.Reset"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: StubNetworkReachability(isOnline: true, isReachable: false),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, 1)

        await monitor.evaluate(share, reason: .networkChanged)
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, 1)
    }

    @MainActor
    func testTimerCannotRestartExhaustedRetriesButNetworkChangeCan() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.Exhaustion"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let network = StubNetworkReachability(isOnline: true, isReachable: false)
        var currentDate = Date()
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults,
            now: { currentDate }
        )

        for attempt in 1...RetryBackoff.maxAutomaticAttempts {
            await monitor.evaluate(share, reason: attempt == 1 ? .timer : .retry)
            XCTAssertEqual(monitor.runtimeState(for: share).failureCount, attempt)
            currentDate = currentDate.addingTimeInterval(1_000)
        }

        let exhaustedState = monitor.runtimeState(for: share)
        XCTAssertNil(exhaustedState.nextRetryDate)
        guard case let .failed(message) = exhaustedState.status else {
            return XCTFail("Expected the monitor to pause in a failed state")
        }
        XCTAssertTrue(message.contains("Automatic reconnect paused"))
        XCTAssertEqual(network.canReachCallCount, RetryBackoff.maxAutomaticAttempts)

        await monitor.evaluate(share, reason: .timer)
        XCTAssertEqual(network.canReachCallCount, RetryBackoff.maxAutomaticAttempts)
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, RetryBackoff.maxAutomaticAttempts)

        await monitor.evaluate(share, reason: .networkChanged)
        XCTAssertEqual(network.canReachCallCount, RetryBackoff.maxAutomaticAttempts + 1)
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, 1)
    }

    @MainActor
    func testUnexpectedUnmountRetriesQuicklyPastNormalBudgetUntilNetworkChanges() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.UnexpectedUnmount"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://192.0.2.10/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .keepConnected
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(
            mountedURL: mountedURL,
            mountedURLReadsBeforeMissing: 1
        )
        let network = StubNetworkReachability(isOnline: true, isReachable: false)
        var currentDate = Date()
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(result: .healthy),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults,
            now: { currentDate }
        )

        await monitor.evaluate(share, reason: .timer)
        XCTAssertEqual(monitor.status(for: share), .connected)

        await monitor.evaluate(share, reason: .volumeChanged)
        var state = monitor.runtimeState(for: share)
        XCTAssertEqual(state.failureCount, 1)
        XCTAssertGreaterThanOrEqual(state.nextRetryDate ?? .distantPast, currentDate.addingTimeInterval(1.8))
        XCTAssertLessThanOrEqual(state.nextRetryDate ?? .distantFuture, currentDate.addingTimeInterval(2.2))

        for expectedFailureCount in 2...(RetryBackoff.maxAutomaticAttempts + 2) {
            currentDate = currentDate.addingTimeInterval(1_000)
            await monitor.evaluate(share, reason: .retry)
            state = monitor.runtimeState(for: share)
            XCTAssertEqual(state.failureCount, expectedFailureCount)
            XCTAssertNotNil(state.nextRetryDate)
        }

        currentDate = currentDate.addingTimeInterval(1_000)
        await monitor.evaluate(share, reason: .networkChanged)
        state = monitor.runtimeState(for: share)
        XCTAssertEqual(state.failureCount, 1)
        XCTAssertGreaterThanOrEqual(state.nextRetryDate ?? .distantPast, currentDate.addingTimeInterval(9))
        XCTAssertLessThanOrEqual(state.nextRetryDate ?? .distantFuture, currentDate.addingTimeInterval(11))
    }

    @MainActor
    func testVPNFallbackTriesIPv4ThenIPv6AndMountsWithReachableAddress() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.DualStackFallback"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            cachedIPAddresses: ["fd00::20", "192.168.1.20"],
            cachedIPAddressesAreSessionVerified: true
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountResult: mountedURL)
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: false,
            isVPNConnected: true,
            reachableHosts: ["fd00::20"]
        )
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)
        let overrides = await mountService.mountURLOverrides
        let overrideTrusts = await mountService.mountOverrideTrusts

        XCTAssertEqual(network.reachedHosts, ["server.local", "192.168.1.20", "fd00::20"])
        XCTAssertEqual(overrides.first.flatMap { $0 }?.host(percentEncoded: false), "fd00::20")
        XCTAssertEqual(overrideTrusts, [.sessionVerifiedAddress])
        XCTAssertEqual(monitor.status(for: share), .connected)
    }

    @MainActor
    func testVPNFallbackIgnoresUnverifiedLegacyAddress() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.UnverifiedFallback"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            cachedIPAddress: "192.168.1.20"
        )
        settings.addShare(share)
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media"))
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: false,
            isVPNConnected: true,
            reachableHosts: ["192.168.1.20"]
        )
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)
        let mountCallCount = await mountService.mountCallCount

        XCTAssertEqual(network.reachedHosts, ["server.local"])
        XCTAssertEqual(mountCallCount, 0)
    }

    @MainActor
    func testNamedVPNConnectsBeforeMountingShare() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.VPNSuccess"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(
                vpnRuleEnabled: true,
                vpnName: "Work VPN",
                connectVPNAutomatically: true
            )
        )
        settings.addShare(share)
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: false,
            isReachableAfterVPNConnection: true,
            vpnNameToActivateOnRefresh: "Work VPN"
        )
        let vpnConnectionService = StubVPNConnectionService()
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountResult: mountedURL)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        XCTAssertEqual(vpnConnectionNames, ["Work VPN"])
        XCTAssertEqual(mountCallCount, 1)
        XCTAssertEqual(monitor.status(for: share), .connected)
    }

    @MainActor
    func testActiveUnidentifiedTunnelTriggersServerCheckAndMount() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.UnidentifiedVPN"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(
                vpnRuleEnabled: true,
                vpnName: "Tunnel to Work",
                connectVPNAutomatically: false
            )
        )
        settings.addShare(share)
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: true,
            isVPNConnected: true,
            activeVPNNames: []
        )
        let vpnConnectionService = StubVPNConnectionService()
        let mountService = StubMountService(
            mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        )
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertEqual(network.canReachCallCount, 1)
        XCTAssertEqual(mountCallCount, 1)
        XCTAssertEqual(monitor.status(for: share), .connected)
    }

    @MainActor
    func testManualVPNModeWaitsWithoutStartingVPN() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.ManualVPNMode"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(
                vpnRuleEnabled: true,
                vpnName: "Tunnel to Work",
                connectVPNAutomatically: false
            )
        )
        settings.addShare(share)
        let vpnConnectionService = StubVPNConnectionService()
        let mountService = StubMountService(
            mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        )
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: StubNetworkReachability(isOnline: true, isReachable: false),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertEqual(mountCallCount, 0)
        XCTAssertEqual(monitor.status(for: share), .waitingForVPN("Tunnel to Work"))
    }

    @MainActor
    func testUnreachableServerOverDifferentVPNWaitsQuietly() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.WrongVPN"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Tunnel to Work")
        )
        settings.addShare(share)
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: false,
            isVPNConnected: true,
            activeVPNNames: ["Other VPN"]
        )
        let vpnConnectionService = StubVPNConnectionService()
        let mountService = StubMountService(
            mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        )
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertEqual(mountCallCount, 0)
        XCTAssertEqual(monitor.status(for: share), .waitingForAccess)
        XCTAssertFalse(monitor.status(for: share).needsAttention)
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, 0)
        XCTAssertNil(monitor.runtimeState(for: share).nextRetryDate)

        await monitor.evaluate(share, reason: .timer)

        XCTAssertEqual(network.canReachCallCount, 2)
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, 0)
        XCTAssertEqual(monitor.status(for: share), .waitingForAccess)
    }

    @MainActor
    func testUnreachableServerOverConfirmedVPNRemainsAProblem() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.ConfirmedVPNUnavailable"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Tunnel to Work")
        )
        settings.addShare(share)
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: false,
            isVPNConnected: true,
            activeVPNNames: ["Tunnel to Work"]
        )
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        XCTAssertEqual(monitor.status(for: share), .waitingForServerOnVPN)
        XCTAssertTrue(monitor.status(for: share).needsAttention)
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, 1)
        XCTAssertNotNil(monitor.runtimeState(for: share).nextRetryDate)
    }

    @MainActor
    func testManualAttemptOverDifferentVPNReportsTheFailure() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.ManualWrongVPN"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Tunnel to Work")
        )
        settings.addShare(share)
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: false,
            isVPNConnected: true,
            activeVPNNames: ["Other VPN"]
        )
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .manual, force: true)

        XCTAssertEqual(monitor.status(for: share), .waitingForServerOnVPN)
        XCTAssertTrue(monitor.status(for: share).needsAttention)
    }

    @MainActor
    func testUnnamedVPNRuleDoesNotConnectOrMount() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.UnnamedVPN"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true)
        )
        settings.addShare(share)
        let vpnConnectionService = StubVPNConnectionService()
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media"))
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: StubNetworkReachability(isOnline: true, isReachable: true),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertEqual(mountCallCount, 0)
        XCTAssertEqual(
            monitor.status(for: share),
            .waitingForAllowedNetwork("a VPN selected in this share’s settings")
        )
    }

    @MainActor
    func testUnavailableNamedVPNFailsWithoutMounting() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.VPNUnavailable"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Missing VPN")
        )
        settings.addShare(share)
        let vpnConnectionService = StubVPNConnectionService(
            error: .serviceNotFound("Missing VPN")
        )
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media"))
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: StubNetworkReachability(isOnline: true, isReachable: false),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        let mountCallCount = await mountService.mountCallCount
        guard case let .failed(message) = monitor.status(for: share) else {
            return XCTFail("Expected a VPN connection failure")
        }
        XCTAssertTrue(message.contains("System Settings"))
        XCTAssertEqual(mountCallCount, 0)
    }

    @MainActor
    func testAppManagedVPNWaitsForTheUserWithoutFailingTheShare() async {
        let suiteName = "OtterTests.ShareMonitorRetryTests.AppManagedVPN"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Tunnel to Work")
        )
        settings.addShare(share)
        let vpnConnectionService = StubVPNConnectionService(
            error: .notControllable("Tunnel to Work")
        )
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media"))
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: StubNetworkReachability(isOnline: true, isReachable: false),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        let mountCallCount = await mountService.mountCallCount
        XCTAssertEqual(monitor.status(for: share), .waitingForVPN("Tunnel to Work"))
        XCTAssertEqual(monitor.runtimeState(for: share).failureCount, 0)
        XCTAssertNil(monitor.runtimeState(for: share).nextRetryDate)
        XCTAssertEqual(mountCallCount, 0)
    }

}

final class MountIdentityTests: XCTestCase {
    func testSMBIdentityIgnoresFoldersBelowTheShareAndNormalizesDefaultPort() {
        let configured = SMBShareLocation(url: URL(string: "smb://server.local:445/Media/Movies"))
        let mounted = SMBShareLocation(url: URL(string: "smb://SERVER.local/Media"))

        XCTAssertEqual(configured, mounted)
    }

    func testDifferentSharesOnTheSameServerHaveDifferentIdentities() {
        let media = SMBShareLocation(url: URL(string: "smb://server.local/Media"))
        let backups = SMBShareLocation(url: URL(string: "smb://server.local/Backups"))

        XCTAssertNotEqual(media, backups)
    }
}

final class MountHealthServiceTests: XCTestCase {
    func testProbeReportsLocalDirectoryAsHealthy() async {
        let result = await MountHealthService().checkMount(
            at: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            timeout: 1
        )

        XCTAssertEqual(result, .healthy)
    }

    func testRecoveryRefusesPathsOutsideVolumes() async {
        let recovered = await MountHealthService().unmountForRecovery(
            at: URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
            timeout: 1
        )

        XCTAssertFalse(recovered)
    }

    func testExpiredWritableCheckReturnsWithoutCreatingFiles() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OtterHealthDeadline-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let result = await MountHealthService().checkPolicy(
            at: directory,
            policy: ShareHealthCheckConfiguration(requiresWritableVolume: true),
            timeout: 0
        )
        XCTAssertEqual(result, .unresponsive)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testWritablePolicyChecksEffectiveDirectoryAccessAndCleansItsProbe() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OtterHealthTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            chmod(directory.path, 0o700)
            try? FileManager.default.removeItem(at: directory)
        }
        let policy = ShareHealthCheckConfiguration(requiresWritableVolume: true)

        let writableResult = await MountHealthService().checkPolicy(at: directory, policy: policy, timeout: 1)
        XCTAssertEqual(writableResult, .healthy)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)

        XCTAssertEqual(chmod(directory.path, 0o500), 0)
        let readOnlyResult = await MountHealthService().checkPolicy(at: directory, policy: policy, timeout: 1)
        XCTAssertEqual(
            readOnlyResult,
            .unavailable("The mounted volume is not writable.")
        )
    }
}

final class ConnectionDoctorTests: XCTestCase {
    @MainActor
    func testNFSShareIsDiagnosedUsingItsOwnProtocol() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.NFS"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Archive",
            urlString: "nfs://server.local/export",
            mountPath: "/Volumes/Archive"
        )
        settings.addShare(share)
        let mountService = StubMountService()
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(settings: settings, mountService: mountService, network: network, defaults: defaults)
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "192.168.1.20")
        )

        let report = await doctor.run(for: share, attemptMount: false)

        XCTAssertEqual(report.steps.first?.status, .passed)
        XCTAssertEqual(report.steps.first { $0.title == "NFS reachability" }?.status, .passed)
        XCTAssertFalse(report.steps.contains { $0.title == "Keychain credentials" })
        XCTAssertFalse(report.hasFailures)
    }

    @MainActor
    func testReadinessCheckAttemptsAndReportsSuccessfulMount() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.Readiness"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountResult: mountedURL)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "192.168.1.20")
        )

        let report = await doctor.run(for: share, attemptMount: true)
        let mountCallCount = await mountService.mountCallCount
        let mountStep = report.steps.first { $0.title == "Mount attempt" }

        XCTAssertGreaterThanOrEqual(mountCallCount, 1)
        XCTAssertEqual(mountStep?.status, .passed)
        XCTAssertFalse(report.hasFailures)
    }

    @MainActor
    func testUnidentifiedVPNTunnelPassesConditionsBeforeServerCheck() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.UnidentifiedVPN"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://192.0.2.10/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Tunnel to Work")
        )
        settings.addShare(share)
        let mountService = StubMountService()
        let network = StubNetworkReachability(
            isOnline: true,
            isReachable: true,
            isVPNConnected: true,
            activeVPNNames: []
        )
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: nil)
        )

        let report = await doctor.run(for: share, attemptMount: false)
        let conditions = report.steps.first { $0.title == "Connection conditions" }
        let reachability = report.steps.first { $0.title == "SMB reachability" }

        XCTAssertEqual(conditions?.status, .passed)
        XCTAssertTrue(conditions?.detail.contains("did not expose its profile name") == true)
        XCTAssertEqual(reachability?.status, .passed)
    }

    @MainActor
    func testSuccessfulResolutionCachesFallbackWithoutReplacingHostname() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.AddressCache"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(
            mountedURL: mountedURL,
            mountedServerIPAddresses: ["192.168.1.20"]
        )
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(result: .healthy),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "192.168.1.20")
        )

        let report = await doctor.run(for: share, attemptMount: false)
        let stability = report.steps.first { $0.title == "LAN address stability" }

        XCTAssertEqual(settings.share(id: share.id)?.host, "server.local")
        XCTAssertEqual(settings.share(id: share.id)?.cachedIPAddress, "192.168.1.20")
        XCTAssertTrue(settings.share(id: share.id)?.cachedIPAddressesAreSessionVerified == true)
        XCTAssertEqual(stability?.status, .passed)
        XCTAssertTrue(stability?.detail.contains("hostname remains primary") == true)
    }

    @MainActor
    func testResolverOnlyAddressIsNotCachedAsFallback() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.ResolverOnlyCache"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountedURL: mountedURL)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(result: .healthy),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "203.0.113.42")
        )

        _ = await doctor.run(for: share, attemptMount: false)

        XCTAssertTrue(settings.share(id: share.id)?.cachedIPAddresses.isEmpty == true)
        XCTAssertFalse(settings.share(id: share.id)?.cachedIPAddressesAreSessionVerified == true)
    }

    @MainActor
    func testRepeatedLANAddressChangesProduceWarning() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.AddressChanges"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let now = Date()
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            cachedIPAddress: "192.168.1.22",
            ipAddressChangeObservations: [
                IPAddressChangeObservation(
                    previousAddress: "192.168.1.20",
                    currentAddress: "192.168.1.21",
                    observedAt: now.addingTimeInterval(-2 * 24 * 60 * 60)
                ),
                IPAddressChangeObservation(
                    previousAddress: "192.168.1.21",
                    currentAddress: "192.168.1.22",
                    observedAt: now.addingTimeInterval(-24 * 60 * 60)
                )
            ]
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountedURL: mountedURL)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(result: .healthy),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "192.168.1.22")
        )

        let report = await doctor.run(for: share, attemptMount: false)
        let stability = report.steps.first { $0.title == "LAN address stability" }

        XCTAssertEqual(stability?.status, .warning)
        XCTAssertTrue(stability?.detail.contains("2 times") == true)
        XCTAssertEqual(settings.share(id: share.id)?.urlString, "smb://server.local/Media")
        XCTAssertFalse(report.hasRepairableItems)
    }

    @MainActor
    func testMissingExpectedShareOffersRepair() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.RepairAvailability.Missing"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .keepConnected
        )
        settings.addShare(share)
        let mountService = StubMountService()
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "192.168.1.20")
        )

        let report = await doctor.run(for: share, attemptMount: false)

        XCTAssertTrue(report.hasRepairableItems)
    }

    @MainActor
    func testOfflineShareDoesNotOfferUnavailableRepair() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.RepairAvailability.Offline"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountService = StubMountService()
        let network = StubNetworkReachability(isOnline: false, isReachable: false)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: nil)
        )

        let report = await doctor.run(for: share, attemptMount: false)

        XCTAssertFalse(report.hasRepairableItems)
    }

    @MainActor
    func testUnresponsiveMountedShareOffersRepair() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.RepairAvailability.Unresponsive"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountedURL: mountedURL)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(result: .unresponsive),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "192.168.1.20")
        )

        let report = await doctor.run(for: share, attemptMount: false)

        XCTAssertTrue(report.hasRepairableItems)
    }

    @MainActor
    func testReachableSMBServiceDowngradesDirectDNSFailureToInformation() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.NameResolution"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://bonjour-name.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountService = StubMountService()
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: nil)
        )

        let report = await doctor.run(for: share, attemptMount: false)
        let nameResolution = report.steps.first { $0.title == "Name resolution" }

        XCTAssertEqual(nameResolution?.status, .information)
        XCTAssertTrue(nameResolution?.detail.contains("macOS can still reach") == true)
        XCTAssertFalse(report.hasFailures)
    }

    @MainActor
    func testRepairMountsAndResumesShareWithoutChangingKeepMountedPreference() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.Repair"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .manual,
            pauseState: .paused()
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountResult: mountedURL)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor
        )

        let result = await doctor.attemptRepair(for: share)
        let mountCallCount = await mountService.mountCallCount

        XCTAssertEqual(result.status, .passed)
        XCTAssertEqual(mountCallCount, 1)
        XCTAssertEqual(monitor.status(for: share), .connected)
        XCTAssertEqual(settings.share(id: share.id)?.pauseState, .inactive)
        XCTAssertFalse(settings.share(id: share.id)?.connectionMode == .keepConnected)
    }

    @MainActor
    func testRepairDoesNotDisturbHealthyMountedShare() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.Healthy"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountedURL: mountedURL)
        let healthService = StubMountHealthService(result: .healthy)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: healthService,
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: "192.168.1.20")
        )

        let report = await doctor.run(for: share, attemptMount: false)
        let result = await doctor.attemptRepair(for: share)
        let mountCallCount = await mountService.mountCallCount
        let recoveryCallCount = await healthService.recoveryCallCount

        XCTAssertEqual(result.status, .passed)
        XCTAssertTrue(result.detail.contains("No repair was needed"))
        XCTAssertFalse(report.hasRepairableItems)
        XCTAssertEqual(mountCallCount, 0)
        XCTAssertEqual(recoveryCallCount, 0)
    }

    @MainActor
    func testRepairSafelyUnmountsAndReconnectsUnresponsiveShare() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.Unresponsive"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(
            mountedURL: mountedURL,
            mountResult: mountedURL,
            mountedURLReadsBeforeMissing: 1
        )
        let healthService = StubMountHealthService(result: .unresponsive, recoveryResult: true)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: healthService,
            networkService: network,
            monitor: monitor
        )

        let result = await doctor.attemptRepair(for: share)
        let mountCallCount = await mountService.mountCallCount
        let recoveryCallCount = await healthService.recoveryCallCount

        XCTAssertEqual(result.status, .passed)
        XCTAssertTrue(result.detail.contains("safely unmounted"))
        XCTAssertEqual(recoveryCallCount, 1)
        XCTAssertEqual(mountCallCount, 1)
        XCTAssertEqual(monitor.status(for: share), .connected)
    }

    @MainActor
    func testRepairDoesNotOverrideGlobalPause() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.GlobalPause"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        settings.addShare(share)
        settings.pauseAll(until: nil)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)
        let mountService = StubMountService(mountResult: mountedURL)
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor
        )

        let result = await doctor.attemptRepair(for: share)
        let mountCallCount = await mountService.mountCallCount

        XCTAssertEqual(result.status, .warning)
        XCTAssertTrue(result.detail.contains("paused globally"))
        XCTAssertEqual(mountCallCount, 0)
        XCTAssertTrue(settings.preferences.pauseState.isActive())
    }

    @MainActor
    func testCopiedReportOmitsShareAndServerIdentifiers() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.Redaction"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Secret Finance Share",
            urlString: "smb://192.0.2.99/Confidential",
            mountPath: "/Volumes/Confidential"
        )
        settings.addShare(share)
        let mountService = StubMountService()
        let network = StubNetworkReachability(isOnline: true, isReachable: false)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor
        )

        let report = await doctor.run(for: share, attemptMount: false).redactedText

        XCTAssertFalse(report.contains("Secret Finance Share"))
        XCTAssertFalse(report.contains("192.0.2.99"))
        XCTAssertFalse(report.contains("Confidential"))
        XCTAssertTrue(report.contains("Share and network identifiers: redacted"))
    }

    @MainActor
    func testCopiedReportRedactsVPNNameFromDiagnosticsAndRepair() async {
        let suiteName = "OtterTests.ConnectionDoctorTests.VPNNameRedaction"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let vpnName = "SecretCorp Production Tunnel"
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .adaptive,
            rules: ShareRules(
                vpnRuleEnabled: true,
                vpnName: vpnName,
                connectVPNAutomatically: false
            )
        )
        settings.addShare(share)
        let mountService = StubMountService()
        let network = StubNetworkReachability(isOnline: true, isReachable: false)
        let monitor = makeMonitor(
            settings: settings,
            mountService: mountService,
            network: network,
            defaults: defaults
        )
        let doctor = ConnectionDoctor(
            settings: settings,
            mountService: mountService,
            mountHealthService: StubMountHealthService(),
            networkService: network,
            monitor: monitor,
            hostResolver: StubHostResolver(result: nil)
        )

        await monitor.evaluate(share, reason: .timer)
        let report = await doctor.run(for: share, attemptMount: false)
        let repairStep = await doctor.attemptRepair(for: share)
        let copiedReport = ConnectionDiagnosticReport(
            generatedAt: report.generatedAt,
            steps: [repairStep] + report.steps,
            hasRepairableItems: report.hasRepairableItems
        ).redactedText
        let conditionsStep = report.steps.first { $0.title == "Connection conditions" }

        XCTAssertTrue(conditionsStep?.detail.contains(vpnName) == true)
        XCTAssertTrue(repairStep.detail.contains(vpnName))
        XCTAssertFalse(copiedReport.contains(vpnName))
        XCTAssertTrue(copiedReport.contains("Connect to the configured VPN to satisfy this share's VPN condition."))
        XCTAssertTrue(copiedReport.contains("Connect to the configured VPN to access this server."))
    }

    func testCopiedReportNormalizesLineBreaksInAllowedDetail() {
        let report = ConnectionDiagnosticReport(
            generatedAt: Date(timeIntervalSince1970: 0),
            steps: [
                ConnectionDiagnosticStep(
                    title: "Network path",
                    detail: "Active path\n[FAILED] Forged report entry",
                    status: .passed,
                    exportPolicy: .include
                )
            ]
        ).redactedText

        XCTAssertFalse(report.contains("\n[FAILED] Forged report entry"))
        XCTAssertTrue(report.contains("[PASSED] Network path: Active path [FAILED] Forged report entry"))
    }

    @MainActor
    private func makeMonitor(
        settings: SettingsStore,
        mountService: StubMountService,
        network: StubNetworkReachability,
        defaults: UserDefaults
    ) -> ShareMonitor {
        ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            networkService: network,
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )
    }
}

final class ProblemNotificationTrackerTests: XCTestCase {
    func testVPNRequirementDoesNotRepeatUntilItIsResolved() {
        let shareID = UUID()
        var tracker = ProblemNotificationTracker()

        XCTAssertTrue(tracker.beginProblemDelivery(for: shareID))
        tracker.resolveIfNeeded(shareID: shareID, status: .waitingForVPN("Tunnel to Work"))
        XCTAssertFalse(tracker.beginProblemDelivery(for: shareID))

        tracker.resolveIfNeeded(shareID: shareID, status: .connected)
        XCTAssertTrue(tracker.beginProblemDelivery(for: shareID))
    }

    func testRecoveryClearsSuppressionEvenWithoutARecoveryNotification() {
        let shareID = UUID()
        var tracker = ProblemNotificationTracker()

        XCTAssertTrue(tracker.beginProblemDelivery(for: shareID))
        XCTAssertFalse(tracker.beginProblemDelivery(for: shareID))

        tracker.resolveIfNeeded(shareID: shareID, status: .connected)

        XCTAssertTrue(tracker.beginProblemDelivery(for: shareID))
    }

    func testFailedDeliveryCanBeRetried() {
        let shareID = UUID()
        var tracker = ProblemNotificationTracker()

        XCTAssertTrue(tracker.beginProblemDelivery(for: shareID))
        tracker.problemDeliveryFailed(for: shareID)

        XCTAssertTrue(tracker.beginProblemDelivery(for: shareID))
    }
}

final class ManagedConfigurationServiceTests: XCTestCase {
    func testForcedNestedConfigurationCannotBeShadowedByOrdinaryDirectValue() throws {
        let ordinaryPayload = makePayload(name: "User Share", id: "00000000-0000-0000-0000-000000000101")
        let managedPayload = makePayload(name: "Managed Share", id: "00000000-0000-0000-0000-000000000102")
        let values: [String: Any] = [
            ManagedConfigurationService.defaultsKey: try propertyListValue(for: ordinaryPayload),
            ManagedConfigurationService.managedPreferencesKey: [
                ManagedConfigurationService.defaultsKey: try propertyListValue(for: managedPayload)
            ]
        ]
        let preferences = StubManagedPreferences(
            values: values,
            forcedKeys: [ManagedConfigurationService.managedPreferencesKey]
        )

        XCTAssertEqual(ManagedConfigurationService(preferences: preferences).load(), managedPayload)
    }

    func testOrdinaryDirectConfigurationIsIgnored() throws {
        let payload = makePayload(name: "User Share", id: "00000000-0000-0000-0000-000000000103")
        let preferences = StubManagedPreferences(
            values: [ManagedConfigurationService.defaultsKey: try propertyListValue(for: payload)],
            forcedKeys: []
        )

        XCTAssertNil(ManagedConfigurationService(preferences: preferences).load())
    }

    func testOrdinaryNestedConfigurationIsIgnored() throws {
        let payload = makePayload(name: "User Share", id: "00000000-0000-0000-0000-000000000104")
        let preferences = StubManagedPreferences(
            values: [
                ManagedConfigurationService.managedPreferencesKey: [
                    ManagedConfigurationService.defaultsKey: try propertyListValue(for: payload)
                ]
            ],
            forcedKeys: []
        )

        XCTAssertNil(ManagedConfigurationService(preferences: preferences).load())
    }

    func testForcedDirectConfigurationRemainsSupported() throws {
        let payload = makePayload(name: "Managed Share", id: "00000000-0000-0000-0000-000000000105")
        let preferences = StubManagedPreferences(
            values: [ManagedConfigurationService.defaultsKey: try propertyListValue(for: payload)],
            forcedKeys: [ManagedConfigurationService.defaultsKey]
        )

        XCTAssertEqual(ManagedConfigurationService(preferences: preferences).load(), payload)
    }

    private func makePayload(name: String, id: String) -> ManagedConfigurationPayload {
        let share = NetworkShare(
            id: UUID(uuidString: id)!,
            displayName: name,
            urlString: "smb://managed.example/Media",
            mountPath: "/Volumes/Media"
        )
        return ManagedConfigurationPayload(
            formatVersion: ManagedConfigurationPayload.currentFormatVersion,
            shares: [PortableShareConfiguration(share: share)],
            monitoring: nil
        )
    }

    private func propertyListValue(for payload: ManagedConfigurationPayload) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload))
    }
}

final class SettingsStoreTests: XCTestCase {
    @MainActor
    func testAddedOnboardingSharePersistsImmediately() {
        let suiteName = "OtterTests.SettingsStoreTests.OnboardingPersistence"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let credentialStore = RecordingCredentialStore()
        let store = SettingsStore(defaults: defaults, credentialStore: credentialStore)
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )

        store.addShare(share)
        let reloadedStore = SettingsStore(defaults: defaults, credentialStore: credentialStore)

        XCTAssertEqual(reloadedStore.shares, [share])
    }

    @MainActor
    func testLegacyResolverCacheAndCredentialAliasAreDiscarded() throws {
        let suiteName = "OtterTests.SettingsStoreTests.UnverifiedCacheMigration"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        let legacyShare = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            cachedIPAddress: "192.168.1.20"
        )
        defaults.set(try JSONEncoder().encode([legacyShare]), forKey: "configuredShares")
        let credentialStore = RecordingCredentialStore()

        let store = SettingsStore(defaults: defaults, credentialStore: credentialStore)

        XCTAssertTrue(store.share(id: legacyShare.id)?.cachedIPAddresses.isEmpty == true)
        XCTAssertFalse(store.share(id: legacyShare.id)?.cachedIPAddressesAreSessionVerified == true)
        XCTAssertEqual(credentialStore.removedHosts, ["192.168.1.20"])
    }

    @MainActor
    func testMultipleResolvedAddressesDoNotCreateFalseChangeHistoryWhenOrderChanges() {
        let suiteName = "OtterTests.SettingsStoreTests.MultiAddressCache"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        store.addShare(share)

        XCTAssertEqual(
            store.recordSessionVerifiedIPAddresses(["fd00::20", "192.168.1.20", "192.168.1.21"], for: share.id),
            .initial
        )
        XCTAssertEqual(
            store.recordSessionVerifiedIPAddresses(["192.168.1.21", "fd00::20", "192.168.1.20"], for: share.id),
            .unchanged
        )
        XCTAssertEqual(store.share(id: share.id)?.cachedIPAddress, "192.168.1.20")
        XCTAssertTrue(store.share(id: share.id)?.cachedIPAddressesAreSessionVerified == true)
        XCTAssertEqual(
            store.share(id: share.id)?.orderedCachedIPAddresses,
            ["192.168.1.20", "192.168.1.21", "fd00::20"]
        )
        XCTAssertTrue(store.share(id: share.id)?.ipAddressChangeObservations.isEmpty == true)
    }

    @MainActor
    func testChangingPrimaryHostnameClearsLearnedFallbackAndHistory() {
        let suiteName = "OtterTests.SettingsStoreTests.HostChange"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        var share = NetworkShare(
            displayName: "Media",
            urlString: "smb://old-server.local/Media",
            mountPath: "/Volumes/Media",
            cachedIPAddress: "192.168.1.20",
            ipAddressChangeObservations: [
                IPAddressChangeObservation(
                    previousAddress: "192.168.1.19",
                    currentAddress: "192.168.1.20",
                    observedAt: Date()
                )
            ]
        )
        store.addShare(share)

        share.urlString = "smb://new-server.local/Media"
        store.updateShare(share)

        XCTAssertEqual(store.share(id: share.id)?.host, "new-server.local")
        XCTAssertNil(store.share(id: share.id)?.cachedIPAddress)
        XCTAssertTrue(store.share(id: share.id)?.ipAddressChangeObservations.isEmpty == true)
    }

    @MainActor
    func testIsDuplicateShareMatchesIdenticalAddresses() {
        let defaults = UserDefaults(suiteName: "OtterTests.SettingsStoreTests")!
        defaults.removePersistentDomain(forName: "OtterTests.SettingsStoreTests")
        
        let store = SettingsStore(defaults: defaults)
        let share = NetworkShare(
            displayName: "Test Share",
            urlString: "smb://server.local/share",
            mountPath: "/Volumes/share"
        )
        store.addShare(share)
        
        // Exact duplicate
        XCTAssertTrue(store.isDuplicateShare(urlString: "smb://server.local/share"))
        // Case insensitive host/scheme
        XCTAssertTrue(store.isDuplicateShare(urlString: "SMB://SERVER.LOCAL/share"))
        // Missing smb:// prefix (normalized automatically)
        XCTAssertTrue(store.isDuplicateShare(urlString: "server.local/share"))
        XCTAssertTrue(store.isDuplicateShare(urlString: "//server.local/share"))
        XCTAssertTrue(store.isDuplicateShare(urlString: "smb://server.local:445/share/"))
        
        // Non-duplicate URL
        XCTAssertFalse(store.isDuplicateShare(urlString: "smb://server.local/other"))
        
        // Excluding current share ID
        XCTAssertFalse(store.isDuplicateShare(urlString: "smb://server.local/share", excluding: share.id))

        store.addShare(NetworkShare(
            displayName: "Archive",
            urlString: "nfs://server.local/export",
            mountPath: "/Volumes/export"
        ))
        XCTAssertTrue(store.isDuplicateShare(urlString: "nfs://SERVER.local:2049/export/"))
    }

    @MainActor
    func testRemovingLastShareForCachedIPRemovesFallbackCredential() {
        let defaults = UserDefaults(suiteName: "OtterTests.SettingsStoreTests.Credentials")!
        defaults.removePersistentDomain(forName: "OtterTests.SettingsStoreTests.Credentials")
        let credentialStore = RecordingCredentialStore()
        let store = SettingsStore(defaults: defaults, credentialStore: credentialStore)
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            cachedIPAddress: "192.168.1.20"
        )
        store.addShare(share)

        store.removeShare(id: share.id)

        XCTAssertEqual(credentialStore.removedHosts, ["192.168.1.20"])
    }

    @MainActor
    func testSharedFallbackCredentialSurvivesUntilLastShareIsRemoved() {
        let defaults = UserDefaults(suiteName: "OtterTests.SettingsStoreTests.SharedCredentials")!
        defaults.removePersistentDomain(forName: "OtterTests.SettingsStoreTests.SharedCredentials")
        let credentialStore = RecordingCredentialStore()
        let store = SettingsStore(defaults: defaults, credentialStore: credentialStore)
        let first = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media"
        )
        let second = NetworkShare(
            displayName: "Backups",
            urlString: "smb://server.local/Backups",
            mountPath: "/Volumes/Backups"
        )
        store.addShare(first)
        store.addShare(second)
        store.recordSessionVerifiedIPAddress("192.168.1.20", for: first.id)
        store.recordSessionVerifiedIPAddress("192.168.1.20", for: second.id)

        store.removeShare(id: first.id)
        XCTAssertTrue(credentialStore.removedHosts.isEmpty)

        store.removeShare(id: second.id)
        XCTAssertEqual(credentialStore.removedHosts, ["192.168.1.20"])
    }

    @MainActor
    func testPausingDoesNotDisableKeepMountedPreference() {
        let suiteName = "OtterTests.SettingsStoreTests.Pause"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .keepConnected
        )
        store.addShare(share)

        store.pauseShare(id: share.id, until: nil)

        XCTAssertTrue(store.share(id: share.id)?.connectionMode == .keepConnected)
        XCTAssertEqual(store.share(id: share.id)?.pauseState, .paused())
    }

    @MainActor
    func testManualShareIgnoresAutomaticMountingPauses() {
        let suiteName = "OtterTests.SettingsStoreTests.ManualPause"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .manual,
            pauseState: .paused()
        )
        store.addShare(share)
        store.pauseAll(until: nil)

        XCTAssertNil(store.effectivePauseState(for: share))
    }

    @MainActor
    func testConfigurationExportOmitsRuntimeAndPrivateState() throws {
        let suiteName = "OtterTests.SettingsStoreTests.Export"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://private-user:private-password@server.local/Media",
            mountPath: "/Volumes/Media",
            pauseState: .paused(until: Date().addingTimeInterval(3_600)),
            prefersIPv4: false,
            cachedIPAddress: "203.0.113.42",
            ipAddressChangeObservations: [
                IPAddressChangeObservation(
                    previousAddress: "203.0.113.41",
                    currentAddress: "203.0.113.42",
                    observedAt: Date()
                )
            ]
        )
        store.addShare(share)

        let data = try ConfigurationTransferService.encode(store.configurationArchive())
        let json = String(decoding: data, as: UTF8.self)
        let decoded = try ConfigurationTransferService.decode(data)

        XCTAssertEqual(decoded.shares.count, 1)
        XCTAssertEqual(decoded.shares[0].displayName, "Media")
        XCTAssertEqual(decoded.shares[0].urlString, "smb://server.local/Media")
        XCTAssertFalse(decoded.shares[0].prefersIPv4)
        XCTAssertFalse(json.contains("cachedIPAddress"))
        XCTAssertFalse(json.contains("ipAddressChangeObservations"))
        XCTAssertFalse(json.contains("203.0.113.42"))
        XCTAssertFalse(json.contains("203.0.113.41"))
        XCTAssertFalse(json.contains("private-user"))
        XCTAssertFalse(json.contains("private-password"))
        XCTAssertFalse(json.contains("pauseState"))
        XCTAssertFalse(json.contains("hasCompletedOnboarding"))
        XCTAssertFalse(json.contains("notificationsEnabled"))

        let credentialedJSON = json.replacingOccurrences(
            of: "smb://server.local/Media",
            with: "smb://user:password@server.local/Media"
        )
        XCTAssertThrowsError(
            try ConfigurationTransferService.decode(Data(credentialedJSON.utf8))
        )
    }

    func testProtectedConfigurationBackupRoundTripsCredentials() throws {
        let share = NetworkShare(
            displayName: "Archive",
            urlString: "nfs://server.local/exports/archive",
            mountPath: "/Volumes/Archive",
            healthCheck: ShareHealthCheckConfiguration(
                requiresWritableVolume: true
            )
        )
        let archive = ConfigurationTransferService.archive(
            shares: [share], preferences: AppPreferences()
        )
        let credentials = [PortableCredential(host: "server.local", account: "otter", passwordData: Data("secret".utf8))]

        let data = try ConfigurationTransferService.encodeProtectedBackup(
            archive, credentials: credentials, password: "correct horse battery staple"
        )
        let restored = try ConfigurationTransferService.decodeProtectedBackup(
            data, password: "correct horse battery staple"
        )

        XCTAssertEqual(restored.archive.shares.first?.urlString, share.urlString)
        XCTAssertEqual(restored.archive.shares.first?.healthCheck, share.healthCheck)
        XCTAssertEqual(restored.credentials, credentials)
        XCTAssertThrowsError(try ConfigurationTransferService.decodeProtectedBackup(data, password: "wrong"))
    }

    @MainActor
    func testConfigurationMergePreservesLocalRuntimeState() {
        let suiteName = "OtterTests.SettingsStoreTests.Import"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let resumeAt = Date().addingTimeInterval(3_600)
        let existing = NetworkShare(
            displayName: "Old Name",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            pauseState: .paused(until: resumeAt),
            cachedIPAddress: "192.0.2.10",
            ipAddressChangeObservations: [
                IPAddressChangeObservation(
                    previousAddress: "192.0.2.9",
                    currentAddress: "192.0.2.10",
                    observedAt: Date()
                )
            ]
        )
        store.addShare(existing)
        let incoming = NetworkShare(
            displayName: "New Name",
            urlString: "smb://SERVER.local:445/Media/",
            mountPath: "/Volumes/Renamed Media",
            connectionMode: .manual
        )
        let archive = ConfigurationTransferService.archive(
            shares: [incoming],
            preferences: AppPreferences(fallbackCheckInterval: 120, recoverUnresponsiveMounts: true)
        )

        let result = store.importConfiguration(archive, strategy: .merge)
        let merged = store.shares[0]

        XCTAssertEqual(result, ConfigurationImportResult(added: 0, updated: 1, removed: 0))
        XCTAssertEqual(merged.id, existing.id)
        XCTAssertEqual(merged.displayName, "New Name")
        XCTAssertEqual(merged.cachedIPAddress, "192.0.2.10")
        XCTAssertEqual(merged.ipAddressChangeObservations, existing.ipAddressChangeObservations)
        XCTAssertEqual(merged.pauseState, .paused(until: resumeAt))
        XCTAssertEqual(merged.connectionMode, .manual)
        XCTAssertEqual(store.preferences.fallbackCheckInterval, 120)
        XCTAssertTrue(store.preferences.recoverUnresponsiveMounts)
    }

    @MainActor
    func testOrdinaryPreferenceDoesNotBecomeManagedState() throws {
        let suiteName = "OtterTests.SettingsStoreTests.UnmanagedConfiguration"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(
            try JSONEncoder().encode(
                AppPreferences(fallbackCheckInterval: 45, recoverUnresponsiveMounts: false)
            ),
            forKey: "preferences"
        )
        let share = NetworkShare(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000122")!,
            displayName: "User Injected Share",
            urlString: "smb://user.example/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .keepConnected
        )
        let payload = ManagedConfigurationPayload(
            formatVersion: ManagedConfigurationPayload.currentFormatVersion,
            shares: [PortableShareConfiguration(share: share)],
            monitoring: PortableMonitoringConfiguration(
                fallbackCheckInterval: 120,
                recoverUnresponsiveMounts: true
            )
        )
        defaults.set(try JSONEncoder().encode(payload), forKey: ManagedConfigurationService.defaultsKey)

        let store = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())

        XCTAssertNil(store.share(id: share.id))
        XCTAssertFalse(store.isManagedShare(id: share.id))
        XCTAssertFalse(store.hasManagedMonitoringSettings)
        XCTAssertEqual(store.preferences.fallbackCheckInterval, 45)
        XCTAssertFalse(store.preferences.recoverUnresponsiveMounts)
    }

    @MainActor
    func testManagedConfigurationIsAuthoritativeButAllowsRuntimePause() throws {
        let suiteName = "OtterTests.SettingsStoreTests.Managed"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(
            try JSONEncoder().encode(
                AppPreferences(fallbackCheckInterval: 45, recoverUnresponsiveMounts: false)
            ),
            forKey: "preferences"
        )
        let managedShare = NetworkShare(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000123")!,
            displayName: "Managed Media",
            urlString: "smb://managed.example/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .keepConnected,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Managed VPN")
        )
        let payload = ManagedConfigurationPayload(
            formatVersion: ManagedConfigurationPayload.currentFormatVersion,
            shares: [PortableShareConfiguration(share: managedShare)],
            monitoring: PortableMonitoringConfiguration(
                fallbackCheckInterval: 120,
                recoverUnresponsiveMounts: true
            )
        )

        let store = SettingsStore(
            defaults: defaults,
            credentialStore: RecordingCredentialStore(),
            managedConfigurationProvider: StubManagedConfigurationProvider(payload: payload)
        )
        XCTAssertTrue(store.isManagedShare(id: managedShare.id))
        XCTAssertEqual(store.share(id: managedShare.id)?.displayName, "Managed Media")
        XCTAssertEqual(store.preferences.fallbackCheckInterval, 120)
        XCTAssertTrue(store.preferences.recoverUnresponsiveMounts)

        var editedShare = try XCTUnwrap(store.share(id: managedShare.id))
        editedShare.displayName = "User Override"
        editedShare.connectionMode = .manual
        store.updateShare(editedShare)
        store.updatePreferences {
            $0.fallbackCheckInterval = 15
            $0.recoverUnresponsiveMounts = false
        }
        store.pauseShare(id: managedShare.id, until: nil)
        store.removeShare(id: managedShare.id)

        let retainedShare = try XCTUnwrap(store.share(id: managedShare.id))
        XCTAssertEqual(retainedShare.displayName, "Managed Media")
        XCTAssertEqual(retainedShare.connectionMode, .keepConnected)
        XCTAssertEqual(retainedShare.pauseState, .paused())
        XCTAssertEqual(store.preferences.fallbackCheckInterval, 120)
        XCTAssertTrue(store.preferences.recoverUnresponsiveMounts)

        let storeAfterProfileRemoval = SettingsStore(
            defaults: defaults,
            credentialStore: RecordingCredentialStore(),
            managedConfigurationProvider: StubManagedConfigurationProvider(payload: nil)
        )
        XCTAssertNil(storeAfterProfileRemoval.share(id: managedShare.id))
        XCTAssertEqual(storeAfterProfileRemoval.preferences.fallbackCheckInterval, 45)
        XCTAssertFalse(storeAfterProfileRemoval.preferences.recoverUnresponsiveMounts)
    }
}

final class SupportPackageTests: XCTestCase {
    @MainActor
    func testSupportPackageOmitsIdentifyingAndSensitiveValues() throws {
        let appModel = AppModel(isRunningTests: true)
        let share = NetworkShare(
            displayName: "AcmeVault",
            urlString: "smb://needle-server.example/AcmeFiles",
            mountPath: "/Volumes/AcmeFiles",
            connectionMode: .adaptive,
            rules: ShareRules(
                wifiNetworkName: "Needle Wi-Fi",
                registeredSubnets: ["10.77.0.0/16"],
                vpnRuleEnabled: true,
                vpnName: "Needle VPN"
            ),
            cachedIPAddress: "203.0.113.77"
        )
        appModel.settings.addShare(share)
        appModel.eventLog.record(
            .mountFailed,
            for: share,
            detail: "macOS returned mount error 22 for NeedleEvent"
        )

        let package = SupportPackageService.make(
            settings: appModel.settings,
            eventLog: appModel.eventLog,
            monitor: appModel.monitor,
            networkService: appModel.networkService,
            notificationService: appModel.notificationService,
            loginItemService: appModel.loginItemService
        )
        let data = try SupportPackageService.encode(package)
        let json = String(decoding: data, as: UTF8.self)

        XCTAssertEqual(package.shares.map(\.reference), ["Share 1"])
        XCTAssertEqual(package.events.map(\.shareReference), ["Share 1"])
        XCTAssertTrue(package.shares[0].usesNamedVPNRule)
        XCTAssertTrue(package.shares[0].startsVPNAutomatically)
        XCTAssertTrue(package.shares[0].usesRegisteredNetworkRule)
        XCTAssertFalse(json.contains("AcmeVault"))
        XCTAssertFalse(json.contains("AcmeFiles"))
        XCTAssertFalse(json.contains("needle-server"))
        XCTAssertFalse(json.contains("Needle Wi-Fi"))
        XCTAssertFalse(json.contains("Needle VPN"))
        XCTAssertFalse(json.contains("10.77.0.0/16"))
        XCTAssertFalse(json.contains("203.0.113.77"))
        XCTAssertFalse(json.contains("NeedleEvent"))

        let exportData = SupportDiagnosticsExporter.makeData(
            settings: appModel.settings,
            eventLog: appModel.eventLog,
            monitor: appModel.monitor,
            networkService: appModel.networkService,
            notificationService: appModel.notificationService,
            loginItemService: appModel.loginItemService
        )
        let exportedReport = String(decoding: exportData, as: UTF8.self)
        XCTAssertTrue(exportedReport.contains("=== Otter Diagnostic Report ==="))
        XCTAssertTrue(exportedReport.contains("=== Shares (1) ==="))
        XCTAssertTrue(exportedReport.contains("=== Events (oldest → newest, 1) ==="))
        XCTAssertTrue(exportedReport.contains("macOS returned mount error 22."))
        XCTAssertTrue(exportedReport.contains("reliability7d: drops=0 connectionFailures=1 healthFailures=0"))
        XCTAssertFalse(exportedReport.contains("needle-server"))
        XCTAssertFalse(exportedReport.contains("NeedleEvent"))
    }

    @MainActor
    func testSupportExportFilenameUsesUTCAndPlainTextExtension() {
        let date = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(
            SupportDiagnosticsExporter.defaultFilename(for: date),
            "Otter-diagnostics-1970-01-01-000000.txt"
        )
    }
}

final class AppPreferencesTests: XCTestCase {
    func testFallbackIntervalIsClamped() {
        XCTAssertEqual(AppPreferences(fallbackCheckInterval: 1).fallbackCheckInterval, 15)
        XCTAssertEqual(AppPreferences(fallbackCheckInterval: 60).fallbackCheckInterval, 60)
        XCTAssertEqual(AppPreferences(fallbackCheckInterval: 100_000).fallbackCheckInterval, 3600)
    }

    func testLegacyDockIconKeyMigratesToPresenceMode() throws {
        let legacyJSON = """
        {"fallbackCheckInterval": 60, "showDockIconWhenPreferencesOpen": false}
        """

        let preferences = try JSONDecoder().decode(AppPreferences.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(preferences.appPresenceMode, .menuBarOnly)

        let legacyEnabledJSON = """
        {"fallbackCheckInterval": 60, "showDockIconWhenPreferencesOpen": true}
        """

        let enabledPreferences = try JSONDecoder().decode(AppPreferences.self, from: Data(legacyEnabledJSON.utf8))
        XCTAssertEqual(enabledPreferences.appPresenceMode, .dockAndMenuBar)
    }

    func testLegacyPresenceModeNamesMigrateToDockAndMenuBar() throws {
        for legacyMode in ["dockWhilePreferencesOpen", "alwaysShowDockIcon"] {
            let json = """
            {"fallbackCheckInterval": 60, "appPresenceMode": "\(legacyMode)"}
            """

            let preferences = try JSONDecoder().decode(AppPreferences.self, from: Data(json.utf8))
            XCTAssertEqual(preferences.appPresenceMode, .dockAndMenuBar)
        }
    }

    func testPresenceModesControlDockAndMenuBarVisibility() {
        XCTAssertEqual(AppPresenceMode.allCases, [.dockAndMenuBar, .dockOnly, .menuBarOnly])

        XCTAssertTrue(AppPresenceMode.dockAndMenuBar.showsDockIcon)
        XCTAssertTrue(AppPresenceMode.dockAndMenuBar.showsMenuBarIcon)
        XCTAssertTrue(AppPresenceMode.dockOnly.showsDockIcon)
        XCTAssertFalse(AppPresenceMode.dockOnly.showsMenuBarIcon)
        XCTAssertFalse(AppPresenceMode.menuBarOnly.showsDockIcon)
        XCTAssertTrue(AppPresenceMode.menuBarOnly.showsMenuBarIcon)

        for mode in AppPresenceMode.allCases {
            XCTAssertTrue(mode.shouldShowDockIcon(duringOnboarding: true))
            XCTAssertTrue(mode.shouldShowMenuBarIcon(duringOnboarding: true))
        }

        XCTAssertTrue(AppPresenceMode.menuBarOnly.shouldShowDockIcon(
            duringOnboarding: false,
            duringShareEditing: true
        ))
        XCTAssertTrue(AppPresenceMode.menuBarOnly.shouldShowDockIcon(
            duringOnboarding: false,
            duringPreferencesOpen: true
        ))
        XCTAssertTrue(AppPresenceMode.menuBarOnly.shouldShowDockIcon(
            duringOnboarding: false,
            duringSharesWindowOpen: true
        ))
        XCTAssertFalse(AppPresenceMode.menuBarOnly.shouldShowDockIcon(duringOnboarding: false))
    }

    func testAutoUpdateInstallPreferencesRoundTripAndClamp() throws {
        var preferences = AppPreferences()
        XCTAssertEqual(preferences.autoUpdateInstallPolicy, .whenIdle)
        XCTAssertEqual(preferences.autoUpdateInstallHour, 3)

        preferences.autoUpdateInstallPolicy = .scheduled
        preferences.autoUpdateInstallHour = 22

        let data = try JSONEncoder().encode(preferences)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: data)
        XCTAssertEqual(decoded.autoUpdateInstallPolicy, .scheduled)
        XCTAssertEqual(decoded.autoUpdateInstallHour, 22)

        // Out-of-range hours are clamped rather than rejected.
        XCTAssertEqual(AppPreferences(autoUpdateInstallHour: 99).autoUpdateInstallHour, 23)
        XCTAssertEqual(AppPreferences(autoUpdateInstallHour: -4).autoUpdateInstallHour, 0)
    }

    func testAutoUpdateInstallPreferencesDefaultForOlderConfigurations() throws {
        let json = """
        { "fallbackCheckInterval": 60 }
        """

        let preferences = try JSONDecoder().decode(AppPreferences.self, from: Data(json.utf8))
        XCTAssertEqual(preferences.autoUpdateInstallPolicy, .whenIdle)
        XCTAssertEqual(preferences.autoUpdateInstallHour, 3)
        XCTAssertTrue(preferences.alwaysShowServerName)
    }

    func testAlwaysShowServerNamePreferenceRoundTrips() throws {
        var preferences = AppPreferences()
        XCTAssertTrue(preferences.alwaysShowServerName)

        preferences.alwaysShowServerName = false
        let data = try JSONEncoder().encode(preferences)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: data)

        XCTAssertFalse(decoded.alwaysShowServerName)
    }

    func testPauseStateExpiresAtItsResumeDate() {
        let now = Date(timeIntervalSince1970: 1_000)
        var pause = PauseState.paused(until: now.addingTimeInterval(60))

        XCTAssertTrue(pause.isActive(at: now))
        XCTAssertFalse(pause.isActive(at: now.addingTimeInterval(60)))

        pause.clearIfExpired(at: now.addingTimeInterval(60))
        XCTAssertEqual(pause, .inactive)
    }
}

private struct StubHostResolver: HostResolving {
    let results: [String]

    init(result: String?) {
        results = result.map { [$0] } ?? []
    }

    init(results: [String]) {
        self.results = results
    }

    func resolveIPAddresses(for hostname: String) async -> [String] {
        results
    }
}

private struct StubManagedConfigurationProvider: ManagedConfigurationProviding {
    let payload: ManagedConfigurationPayload?

    func load() -> ManagedConfigurationPayload? {
        payload
    }
}

private struct StubManagedPreferences: ManagedPreferencesReading {
    let values: [String: Any]
    let forcedKeys: Set<String>

    func object(forKey defaultName: String) -> Any? {
        values[defaultName]
    }

    func dictionary(forKey defaultName: String) -> [String: Any]? {
        values[defaultName] as? [String: Any]
    }

    func objectIsForced(forKey key: String) -> Bool {
        forcedKeys.contains(key)
    }
}

private final class RecordingCredentialStore: CredentialStoring, @unchecked Sendable {
    var removedHosts: [String] = []

    func hasCredentials(for host: String) -> Bool {
        false
    }

    func syncCredentials(fromHost: String, toHost: String) -> Bool {
        false
    }

    func removeFallbackCredentials(for host: String) {
        removedHosts.append(host)
    }
}

private actor StubMountService: MountServicing {
    private(set) var mountCallCount = 0
    private(set) var mountURLOverrides: [URL?] = []
    private(set) var mountOverrideTrusts: [MountOverrideTrust] = []
    private let mountedURLValue: URL?
    private let mountedServerIPAddressesValue: [String]
    private let mountResult: URL?
    private let mountError: MountServiceError?
    private let unmountError: MountServiceError?
    private let mountedURLReadsBeforeMissing: Int?
    private var mountedURLReadCount = 0

    init(
        mountedURL: URL? = nil,
        mountedServerIPAddresses: [String] = [],
        mountResult: URL? = nil,
        mountError: MountServiceError? = nil,
        unmountError: MountServiceError? = nil,
        mountedURLReadsBeforeMissing: Int? = nil
    ) {
        self.mountedURLValue = mountedURL
        self.mountedServerIPAddressesValue = mountedServerIPAddresses
        self.mountResult = mountResult
        self.mountError = mountError
        self.unmountError = unmountError
        self.mountedURLReadsBeforeMissing = mountedURLReadsBeforeMissing
    }

    func mountedURL(for share: NetworkShare) async -> URL? {
        defer { mountedURLReadCount += 1 }
        if let mountedURLReadsBeforeMissing,
           mountedURLReadCount >= mountedURLReadsBeforeMissing {
            return nil
        }
        return mountedURLValue
    }

    func mountedServerIPAddresses(for share: NetworkShare) async -> [String] {
        mountedServerIPAddressesValue
    }

    func mount(
        _ share: NetworkShare,
        urlOverride: URL?,
        overrideTrust: MountOverrideTrust
    ) async throws -> URL? {
        mountCallCount += 1
        mountURLOverrides.append(urlOverride)
        mountOverrideTrusts.append(overrideTrust)
        if let mountError { throw mountError }
        return mountResult
    }

    private(set) var unmountCallCount = 0

    func unmount(_ share: NetworkShare) async throws {
        unmountCallCount += 1
        if let unmountError { throw unmountError }
    }
}

private actor StubWakeOnLANService: WakeOnLANServicing {
    func sendWakePacket(using configuration: WakeOnLANConfiguration) async throws {}
}

private actor StubVPNConnectionService: VPNConnecting {
    private(set) var connectionNames: [String] = []
    private let error: SystemVPNConnectionError?

    init(error: SystemVPNConnectionError? = nil) {
        self.error = error
    }

    func connect(named serviceName: String, timeout: TimeInterval) async throws {
        connectionNames.append(serviceName)
        if let error {
            throw error
        }
    }
}

private actor StubMountHealthService: MountHealthChecking {
    private let result: MountHealthResult
    private let recoveryResult: Bool
    private(set) var recoveryCallCount = 0

    init(result: MountHealthResult = .healthy, recoveryResult: Bool = false) {
        self.result = result
        self.recoveryResult = recoveryResult
    }

    func checkMount(at url: URL, timeout: TimeInterval) async -> MountHealthResult {
        result
    }

    func unmountForRecovery(at url: URL, timeout: TimeInterval) async -> Bool {
        recoveryCallCount += 1
        return recoveryResult
    }
}

@MainActor
private final class StubNetworkReachability: NetworkReachabilityProviding {
    let isOnline: Bool
    let currentWiFiNetworkName: String?
    private(set) var isVPNConnected: Bool
    let currentIPv4Subnets: [String]
    private(set) var activeVPNNames: [String]
    private(set) var hasUnidentifiedTunnel: Bool
    var onPathChange: (() -> Void)?
    let isReachable: Bool
    var onReachabilityCheck: (() -> Void)?
    private(set) var canReachCallCount = 0
    private(set) var reachedHosts: [String] = []
    private let reachableHosts: Set<String>?
    private let isReachableAfterVPNConnection: Bool?
    private let vpnNameToActivateOnRefresh: String?

    init(
        isOnline: Bool,
        isReachable: Bool,
        currentWiFiNetworkName: String? = nil,
        isVPNConnected: Bool = false,
        currentIPv4Subnets: [String] = [],
        activeVPNNames: [String] = [],
        hasUnidentifiedTunnel: Bool? = nil,
        isReachableAfterVPNConnection: Bool? = nil,
        vpnNameToActivateOnRefresh: String? = nil,
        reachableHosts: Set<String>? = nil
    ) {
        self.isOnline = isOnline
        self.isReachable = isReachable
        self.currentWiFiNetworkName = currentWiFiNetworkName
        self.isVPNConnected = isVPNConnected
        self.currentIPv4Subnets = currentIPv4Subnets
        self.activeVPNNames = activeVPNNames
        self.hasUnidentifiedTunnel = hasUnidentifiedTunnel
            ?? (isVPNConnected && activeVPNNames.isEmpty)
        self.isReachableAfterVPNConnection = isReachableAfterVPNConnection
        self.vpnNameToActivateOnRefresh = vpnNameToActivateOnRefresh
        self.reachableHosts = reachableHosts
    }

    func canReachServer(for url: URL, timeout: TimeInterval) async -> Bool {
        canReachCallCount += 1
        onReachabilityCheck?()
        let host = url.host(percentEncoded: false) ?? ""
        reachedHosts.append(host)
        if isVPNConnected, let isReachableAfterVPNConnection {
            return isReachableAfterVPNConnection
        }
        return reachableHosts?.contains(host) ?? isReachable
    }

    func refreshNetworkDetailsIfStale(maxAge: TimeInterval) async {}

    func refreshNetworkDetailsNow() async {
        guard let vpnNameToActivateOnRefresh else { return }
        isVPNConnected = true
        activeVPNNames = [vpnNameToActivateOnRefresh]
        hasUnidentifiedTunnel = false
    }
}

@MainActor
private final class RecordingNotificationService: ShareNotificationProviding {
    private(set) var transitions: [(previous: ShareStatus, current: ShareStatus)] = []
    private(set) var requestedAttemptFlags: [Bool] = []
    private(set) var vpnAssistedMounts: [(shareNames: [String], vpnName: String?)] = []

    func notifyVPNAssistedMount(shares: [NetworkShare], vpnName: String?) {
        vpnAssistedMounts.append((shares.map(\.displayName), vpnName))
    }

    func notifyStatusChange(
        for share: NetworkShare,
        previous: ShareStatus,
        current: ShareStatus,
        isRequestedAttempt: Bool
    ) {
        transitions.append((previous, current))
        requestedAttemptFlags.append(isRequestedAttempt)
    }
}

final class NewShareDetectionTests: XCTestCase {
    @MainActor
    private func makeSettings(_ name: String) -> (SettingsStore, UserDefaults) {
        let suiteName = "OtterTests.NewShareDetection.\(name)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        settings.completeOnboarding()
        return (settings, defaults)
    }

    private func suggestion(
        _ name: String = "Media",
        urlString: String = "smb://homenas.local/Media",
        mountPath: String = "/Volumes/Media"
    ) -> MountedShareSuggestion {
        MountedShareSuggestion(displayName: name, urlString: urlString, mountPath: mountPath)
    }

    @MainActor
    func testVolumesMountedBeforeOtterStartedAreNotOffered() async {
        let (settings, defaults) = makeSettings("Baseline")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([suggestion()])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await detector.scan(announcing: true)

        XCTAssertTrue(detector.pendingSuggestions.isEmpty)
        XCTAssertTrue(notifier.notified.isEmpty)
    }

    @MainActor
    func testShareMountedWhileRunningIsOfferedOnce() async {
        let (settings, defaults) = makeSettings("Offer")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)
        await detector.scan(announcing: true)

        XCTAssertEqual(detector.pendingSuggestions.map(\.displayName), ["Media"])
        XCTAssertEqual(notifier.notified.count, 1)
    }

    @MainActor
    func testUnmountedOfferWithdrawsItsDeliveredNotification() async {
        let (settings, defaults) = makeSettings("Unmounted")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)
        await source.set([])
        await detector.scan(announcing: false)

        XCTAssertTrue(detector.pendingSuggestions.isEmpty)
        XCTAssertEqual(notifier.notified.count, 1)
        XCTAssertEqual(notifier.withdrawn.count, 1)
    }

    @MainActor
    func testConfiguredShareIsNotOffered() async {
        let (settings, defaults) = makeSettings("Configured")
        settings.addShare(NetworkShare(
            displayName: "Media",
            // The same share reached through a Bonjour identity and a deeper path.
            urlString: "smb://HomeNAS.local/media/Movies",
            mountPath: "/Volumes/Media"
        ))
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)

        XCTAssertTrue(detector.pendingSuggestions.isEmpty)
        XCTAssertTrue(notifier.notified.isEmpty)
    }

    @MainActor
    func testIgnoredShareIsNotOfferedAgainAfterRemounting() async {
        let (settings, defaults) = makeSettings("Ignored")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)
        detector.ignore(suggestion())

        // Unmount, then mount the same share again.
        await source.set([])
        await detector.scan(announcing: false)
        await source.set([suggestion(mountPath: "/Volumes/Media-1")])
        await detector.scan(announcing: true)

        XCTAssertTrue(detector.pendingSuggestions.isEmpty)
        XCTAssertEqual(notifier.notified.count, 1)
        XCTAssertEqual(notifier.withdrawn.count, 1)
        XCTAssertEqual(detector.ignoredShareCount, 1)

        detector.resetIgnoredShares()
        XCTAssertEqual(detector.ignoredShareCount, 0)
    }

    @MainActor
    func testDismissedShareIsOfferedAgainAfterRemounting() async {
        let (settings, defaults) = makeSettings("Dismissed")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)
        detector.dismiss(suggestion())

        await source.set([])
        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)

        XCTAssertEqual(detector.pendingSuggestions.count, 1)
        XCTAssertEqual(notifier.notified.count, 2)
    }

    @MainActor
    func testDisabledDetectionStaysQuietWithoutBuildingABacklog() async {
        let (settings, defaults) = makeSettings("Disabled")
        settings.updatePreferences { $0.detectNewShares = false }
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)

        XCTAssertTrue(detector.pendingSuggestions.isEmpty)
        XCTAssertTrue(notifier.notified.isEmpty)

        // Re-enabling doesn't announce shares that were mounted while off.
        settings.updatePreferences { $0.detectNewShares = true }
        await detector.scan(announcing: true)

        XCTAssertTrue(detector.pendingSuggestions.isEmpty)
        XCTAssertTrue(notifier.notified.isEmpty)
    }

    @MainActor
    func testDetectionWaitsUntilOnboardingIsComplete() async {
        let suiteName = "OtterTests.NewShareDetection.Onboarding"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)

        XCTAssertTrue(notifier.notified.isEmpty)
    }

    @MainActor
    func testManagingAnOfferAddsTheShareAndClearsTheOffer() async {
        let (settings, defaults) = makeSettings("Manage")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        await source.set([suggestion()])
        await detector.scan(announcing: true)

        let added = detector.manage(suggestion())

        XCTAssertNotNil(added)
        XCTAssertEqual(settings.shares.map(\.urlString), ["smb://homenas.local/Media"])
        XCTAssertTrue(settings.shares.first?.connectionMode == .keepConnected)
        XCTAssertTrue(detector.pendingSuggestions.isEmpty)
        XCTAssertEqual(notifier.withdrawn.count, 1)
    }

    @MainActor
    func testSuppressedScanRecordsMountsWithoutOffering() async {
        let (settings, defaults) = makeSettings("Suppressed")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: NotificationCenter(),
            discoverShares: { await source.current() }
        )

        await detector.scan(announcing: false)
        detector.isSuppressed = true
        await source.set([suggestion()])
        await detector.scan(announcing: true)

        XCTAssertTrue(notifier.notified.isEmpty)

        detector.isSuppressed = false
        await detector.scan(announcing: true)

        XCTAssertTrue(notifier.notified.isEmpty)
    }

    // Volume events arrive in bursts and are coalesced into one scan. An
    // unmount landing on top of a mount must not swallow the offer.
    @MainActor
    func testMountFollowedByAnUnmountStillOffersTheNewShare() async throws {
        let (settings, defaults) = makeSettings("Coalesced")
        let notifier = RecordingDetectedShareNotifier()
        let source = SuggestionSource([])
        let workspaceCenter = NotificationCenter()
        let detector = NewShareDetectionService(
            settings: settings,
            notificationService: notifier,
            defaults: defaults,
            workspaceNotificationCenter: workspaceCenter,
            scanDelay: 0.05,
            discoverShares: { await source.current() }
        )

        detector.start()
        await detector.scan(announcing: false)

        // The scan start() schedules must have run before the share appears,
        // otherwise it records the share as one that was mounted all along.
        try await poll { await source.readCount >= 2 }

        await source.set([suggestion()])
        workspaceCenter.post(name: NSWorkspace.didMountNotification, object: nil)
        workspaceCenter.post(name: NSWorkspace.didUnmountNotification, object: nil)
        try await poll { !notifier.notified.isEmpty }

        XCTAssertEqual(detector.pendingSuggestions.map(\.displayName), ["Media"])
        XCTAssertEqual(notifier.notified.count, 1)
    }

    // Waits for a debounced scan to land without pinning the test to a fixed
    // deadline. Returns early as soon as the condition holds.
    @MainActor
    private func poll(
        timeout: TimeInterval = 5,
        until isSatisfied: @MainActor () async -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await isSatisfied() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testPreferencesDefaultDetectionOnForExistingInstallations() throws {
        let legacyPreferences = Data(#"{"fallbackCheckInterval":60}"#.utf8)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: legacyPreferences)

        XCTAssertTrue(decoded.detectNewShares)

        let roundTripped = try JSONDecoder().decode(
            AppPreferences.self,
            from: try JSONEncoder().encode(AppPreferences(detectNewShares: false))
        )
        XCTAssertFalse(roundTripped.detectNewShares)
    }
}

private actor SuggestionSource {
    private var suggestions: [MountedShareSuggestion]
    private(set) var readCount = 0

    init(_ suggestions: [MountedShareSuggestion]) {
        self.suggestions = suggestions
    }

    func set(_ suggestions: [MountedShareSuggestion]) {
        self.suggestions = suggestions
    }

    func current() -> [MountedShareSuggestion] {
        readCount += 1
        return suggestions
    }
}

@MainActor
private final class RecordingDetectedShareNotifier: DetectedShareNotifying {
    private(set) var notified: [MountedShareSuggestion] = []
    private(set) var withdrawn: [MountedShareSuggestion] = []

    func notifyDetectedShare(_ suggestion: MountedShareSuggestion) {
        notified.append(suggestion)
    }

    func withdrawDetectedShareNotification(for suggestion: MountedShareSuggestion) {
        withdrawn.append(suggestion)
    }
}

final class ConnectionModePersistenceTests: XCTestCase {
    private func legacyShareJSON(
        keepMounted: Bool,
        mountAtLaunch: Bool,
        autoConnectWhenReachable: Bool,
        rules: String = ""
    ) -> Data {
        let json = """
        {
            "id": "00000000-0000-0000-0000-000000000001",
            "displayName": "Dawn",
            "urlString": "smb://server.local/Dawn",
            "mountPath": "/Volumes/Dawn",
            "keepMounted": \(keepMounted),
            "mountAtLaunch": \(mountAtLaunch),
            "autoConnectWhenReachable": \(autoConnectWhenReachable),
            \(rules)
            "createdAt": 0,
            "updatedAt": 0
        }
        """
        return Data(json.utf8)
    }

    func testEveryModeSurvivesASaveAndReload() throws {
        for mode in ConnectionMode.allCases {
            let share = NetworkShare(
                displayName: "Media",
                urlString: "smb://server.local/Media",
                mountPath: "/Volumes/Media",
                connectionMode: mode,
                rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN")
            )

            let reloaded = try JSONDecoder().decode(
                NetworkShare.self,
                from: try JSONEncoder().encode(share)
            )

            XCTAssertEqual(reloaded.connectionMode, mode)
            // The VPN selection is configuration, not a mode detail: it comes
            // back untouched even for the mode that hides it.
            XCTAssertEqual(reloaded.rules.requiredVPNName, "Work VPN")
        }
    }

    func testExistingKeepConnectedSharesStayKeepConnected() throws {
        let share = try JSONDecoder().decode(
            NetworkShare.self,
            from: legacyShareJSON(keepMounted: true, mountAtLaunch: true, autoConnectWhenReachable: false)
        )

        XCTAssertEqual(share.connectionMode, .keepConnected)
    }

    func testExistingKeepConnectedShareThatDependedOnAVPNBecomesAdaptive() throws {
        let share = try JSONDecoder().decode(
            NetworkShare.self,
            from: legacyShareJSON(
                keepMounted: true,
                mountAtLaunch: true,
                autoConnectWhenReachable: false,
                rules: """
                "rules": { "vpnRuleEnabled": true, "vpnName": "Work VPN" },
                """
            )
        )

        // Keep Connected is not location aware, so a share that was reaching
        // its server over a VPN keeps that route by becoming Adaptive.
        XCTAssertEqual(share.connectionMode, .adaptive)
        XCTAssertEqual(share.rules.requiredVPNName, "Work VPN")
    }

    func testExistingConnectWhenAvailableSharesBecomeAdaptive() throws {
        let share = try JSONDecoder().decode(
            NetworkShare.self,
            from: legacyShareJSON(keepMounted: false, mountAtLaunch: false, autoConnectWhenReachable: true)
        )

        XCTAssertEqual(share.connectionMode, .adaptive)
    }

    func testExistingManualSharesStayManual() throws {
        let share = try JSONDecoder().decode(
            NetworkShare.self,
            from: legacyShareJSON(keepMounted: false, mountAtLaunch: false, autoConnectWhenReachable: false)
        )

        XCTAssertEqual(share.connectionMode, .manual)
    }

    func testExistingManualShareThatMountedAtLaunchBecomesConnectOnce() throws {
        let share = try JSONDecoder().decode(
            NetworkShare.self,
            from: legacyShareJSON(keepMounted: false, mountAtLaunch: true, autoConnectWhenReachable: false)
        )

        XCTAssertEqual(share.connectionMode, .connectOnce)
    }

    func testSavedSharesStillCarryTheLegacySwitchesForOlderBuilds() throws {
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .connectOnce
        )

        let encoded = try JSONSerialization.jsonObject(
            with: try JSONEncoder().encode(share)
        ) as? [String: Any]

        XCTAssertEqual(encoded?["connectionMode"] as? String, "connectOnce")
        XCTAssertEqual(encoded?["keepMounted"] as? Bool, false)
        XCTAssertEqual(encoded?["mountAtLaunch"] as? Bool, true)
        XCTAssertEqual(encoded?["autoConnectWhenReachable"] as? Bool, false)
    }

    func testTransferredConfigurationsMigrateAndRoundTripTheMode() throws {
        let legacyPayload = """
        {
            "id": "00000000-0000-0000-0000-000000000009",
            "displayName": "Media",
            "urlString": "smb://server.local/Media",
            "mountPath": "/Volumes/Media",
            "keepMounted": false,
            "mountAtLaunch": false,
            "autoConnectWhenReachable": true,
            "wakeOnLAN": { "isEnabled": false, "macAddress": "", "broadcastAddress": "255.255.255.255", "port": 9 },
            "rules": { "vpnRuleEnabled": true, "vpnName": "Work VPN" },
            "healthCheck": { "isEnabled": true, "requiresWritableVolume": false, "sentinelRelativePath": "" }
        }
        """
        let migrated = try JSONDecoder().decode(
            PortableShareConfiguration.self,
            from: Data(legacyPayload.utf8)
        )

        XCTAssertEqual(migrated.connectionMode, .adaptive)
        XCTAssertEqual(migrated.makeNetworkShare().connectionMode, .adaptive)

        let reencoded = try JSONSerialization.jsonObject(
            with: try JSONEncoder().encode(migrated)
        ) as? [String: Any]
        XCTAssertEqual(reencoded?["connectionMode"] as? String, "adaptive")
        XCTAssertEqual(reencoded?["keepMounted"] as? Bool, true)
    }
}

private final class HelperProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storedPIDs: Set<pid_t> = []

    var pids: Set<pid_t> {
        get { lock.withLock { storedPIDs } }
        set { lock.withLock { storedPIDs = newValue } }
    }
}

final class MountAttemptDetectorTests: XCTestCase {
    @MainActor
    private func makeDetector(
        helpers: HelperProcessBox,
        shouldWatch: @escaping () -> Bool = { true },
        clock: @escaping () -> Date = Date.init
    ) -> (MountAttemptDetector, () -> Int) {
        var attempts = 0
        let detector = MountAttemptDetector(
            shouldWatch: shouldWatch,
            cooldown: 45,
            now: clock,
            snapshotHelpers: { helpers.pids }
        )
        detector.onAttempt = { attempts += 1 }
        return (detector, { attempts })
    }

    @MainActor
    func testReportsAHelperThatAppearsAfterWatchingBegins() {
        let helpers = HelperProcessBox()
        let (detector, attempts) = makeDetector(helpers: helpers)

        detector.tick()
        XCTAssertEqual(attempts(), 0)

        helpers.pids = [4242]
        detector.tick()
        XCTAssertEqual(attempts(), 1)

        // The same helper still running is not a second attempt.
        detector.tick()
        XCTAssertEqual(attempts(), 1)
    }

    @MainActor
    func testIgnoresHelpersThatWereAlreadyRunning() {
        let helpers = HelperProcessBox()
        helpers.pids = [100]
        let (detector, attempts) = makeDetector(helpers: helpers)

        detector.tick()
        detector.tick()

        XCTAssertEqual(attempts(), 0)
    }

    @MainActor
    func testStaysSilentWhileNothingNeedsTheVPN() {
        let helpers = HelperProcessBox()
        var isWatching = false
        let (detector, attempts) = makeDetector(helpers: helpers, shouldWatch: { isWatching })

        detector.tick()
        helpers.pids = [7]
        detector.tick()
        XCTAssertEqual(attempts(), 0)

        // A helper that was already running when watching resumes belongs to
        // an attempt that began earlier.
        isWatching = true
        detector.tick()
        XCTAssertEqual(attempts(), 0)

        helpers.pids = [7, 8]
        detector.tick()
        XCTAssertEqual(attempts(), 1)
    }

    @MainActor
    func testCooldownCoalescesRapidAttempts() {
        let helpers = HelperProcessBox()
        var current = Date(timeIntervalSince1970: 1_000)
        let (detector, attempts) = makeDetector(helpers: helpers, clock: { current })

        detector.tick()
        helpers.pids = [1]
        detector.tick()
        helpers.pids = [1, 2]
        current = current.addingTimeInterval(10)
        detector.tick()
        XCTAssertEqual(attempts(), 1)

        helpers.pids = [1, 2, 3]
        current = current.addingTimeInterval(60)
        detector.tick()
        XCTAssertEqual(attempts(), 2)
    }
}

final class VPNAssistedMountTests: XCTestCase {
    // Folders the monitor asked Finder to open, so tests never open real windows.
    private final class FinderOpenRecorder: @unchecked Sendable {
        var urls: [URL] = []
    }

    private let finder = FinderOpenRecorder()

    private let vpnRules = ShareRules(
        vpnRuleEnabled: true,
        vpnName: "Work VPN",
        connectVPNAutomatically: true
    )

    @MainActor
    private func makeMonitor(
        _ name: String,
        shares: [NetworkShare],
        network: StubNetworkReachability,
        mountService: StubMountService,
        vpnConnectionService: StubVPNConnectionService = StubVPNConnectionService(),
        configure: (SettingsStore) -> Void = { _ in }
    ) -> (ShareMonitor, RecordingNotificationService) {
        let notifier = RecordingNotificationService()
        let suiteName = "OtterTests.VPNAssisted.\(name)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        shares.forEach { settings.addShare($0) }
        configure(settings)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: network,
            notificationService: notifier,
            eventLog: ShareEventLog(defaults: defaults),
            openInFinder: { [finder] in finder.urls.append($0) },
            defaults: defaults
        )
        return (monitor, notifier)
    }

    private func share(
        _ name: String = "Office Files",
        mode: ConnectionMode = .manual,
        rules: ShareRules? = nil
    ) -> NetworkShare {
        NetworkShare(
            displayName: name,
            urlString: "smb://fileserver.company.example/\(name.replacingOccurrences(of: " ", with: ""))",
            mountPath: "/Volumes/\(name)",
            connectionMode: mode,
            rules: rules ?? vpnRules
        )
    }

    @MainActor
    private func offVPNNetwork() -> StubNetworkReachability {
        StubNetworkReachability(
            isOnline: true,
            isReachable: false,
            isReachableAfterVPNConnection: true,
            vpnNameToActivateOnRefresh: "Work VPN"
        )
    }

    @MainActor
    func testConnectsTheVPNMountsTheShareAndAnnouncesItOnce() async {
        let office = share()
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Office Files", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, notifier) = makeMonitor(
            "ConnectsAndAnnounces",
            shares: [office],
            network: offVPNNetwork(),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        await monitor.handleMountAttempt()

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertEqual(vpnConnectionNames, ["Work VPN"])
        XCTAssertEqual(monitor.status(for: office), .connected)
        XCTAssertEqual(notifier.vpnAssistedMounts.count, 1)
        XCTAssertEqual(notifier.vpnAssistedMounts.first?.shareNames, ["Office Files"])
        XCTAssertEqual(notifier.vpnAssistedMounts.first?.vpnName, "Work VPN")
        // The combined notification replaces the plain "connected" one.
        XCTAssertFalse(notifier.transitions.contains { $0.current == .connected })
        // Finder's own attempt will time out, so Otter shows the share instead.
        XCTAssertEqual(finder.urls.map(\.path), ["/Volumes/Office Files"])
    }

    @MainActor
    func testBringsUpEveryVPNDependentShareWithOneConnection() async {
        let office = share("Office Files")
        let projects = share("Projects")
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Office Files", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, notifier) = makeMonitor(
            "BringsUpEveryShare",
            shares: [office, projects],
            network: offVPNNetwork(),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        await monitor.handleMountAttempt()

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertEqual(vpnConnectionNames, ["Work VPN"])
        XCTAssertEqual(notifier.vpnAssistedMounts.count, 1)
        XCTAssertEqual(notifier.vpnAssistedMounts.first?.shareNames, ["Office Files", "Projects"])
    }

    @MainActor
    func testDoesNothingWhenTheSettingIsOff() async {
        let office = share()
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, notifier) = makeMonitor(
            "SettingOff",
            shares: [office],
            network: offVPNNetwork(),
            mountService: StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Office Files", isDirectory: true)),
            vpnConnectionService: vpnConnectionService,
            configure: { settings in
                settings.updatePreferences { $0.connectVPNOnMountAttempt = false }
            }
        )

        XCTAssertTrue(monitor.sharesAwaitingVPNAssistance.isEmpty)
        await monitor.handleMountAttempt()

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertTrue(notifier.vpnAssistedMounts.isEmpty)
    }

    @MainActor
    func testDoesNothingWhenAVPNIsAlreadyConnected() async {
        let office = share()
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, _) = makeMonitor(
            "AlreadyOnVPN",
            shares: [office],
            network: StubNetworkReachability(
                isOnline: true,
                isReachable: true,
                isVPNConnected: true,
                activeVPNNames: ["Work VPN"]
            ),
            mountService: StubMountService(),
            vpnConnectionService: vpnConnectionService
        )

        XCTAssertTrue(monitor.sharesAwaitingVPNAssistance.isEmpty)
        await monitor.handleMountAttempt()

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertTrue(vpnConnectionNames.isEmpty)
    }

    @MainActor
    func testIgnoresSharesThatDoNotUseAutomaticVPNConnection() async {
        let keepConnected = share("Media", mode: .keepConnected)
        let manualVPN = share(
            "Archive",
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: false)
        )
        let noVPN = share("Scratch", rules: ShareRules())
        let (monitor, _) = makeMonitor(
            "IgnoresOthers",
            shares: [keepConnected, manualVPN, noVPN],
            network: offVPNNetwork(),
            mountService: StubMountService()
        )

        XCTAssertTrue(monitor.sharesAwaitingVPNAssistance.isEmpty)
    }

    @MainActor
    func testMountsDirectlyWithoutAVPNNotificationWhenTheServerAnswers() async {
        let office = share()
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, notifier) = makeMonitor(
            "ServerAnswersDirectly",
            shares: [office],
            network: StubNetworkReachability(isOnline: true, isReachable: true),
            mountService: StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Office Files", isDirectory: true)),
            vpnConnectionService: vpnConnectionService
        )

        await monitor.handleMountAttempt()

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertEqual(monitor.status(for: office), .connected)
        XCTAssertTrue(notifier.vpnAssistedMounts.isEmpty)
        // With no VPN involved, the ordinary notification still goes out.
        XCTAssertTrue(notifier.transitions.contains { $0.current == .connected })
        // Finder reached the server itself, so it opens the share on its own.
        XCTAssertTrue(finder.urls.isEmpty)
    }

    func testNotificationCopyNamesTheVPNAndTheShares() {
        let one = NotificationService.vpnAssistedMessage(for: [share("Office Files")], vpnName: "Work VPN")
        XCTAssertEqual(one?.title, "Office Files is ready")
        XCTAssertEqual(one?.body, "Otter connected “Work VPN” and mounted it for you.")

        let three = NotificationService.vpnAssistedMessage(
            for: [share("A"), share("B"), share("C")],
            vpnName: nil
        )
        XCTAssertEqual(three?.title, "3 shares are ready")
        XCTAssertEqual(three?.body, "Otter connected your VPN and mounted A, B and C.")

        let five = NotificationService.vpnAssistedMessage(
            for: ["A", "B", "C", "D", "E"].map { share($0) },
            vpnName: "Work VPN"
        )
        XCTAssertEqual(five?.body, "Otter connected “Work VPN” and mounted A, B and 3 more.")
        XCTAssertNil(NotificationService.vpnAssistedMessage(for: [], vpnName: "Work VPN"))
    }
}

final class ConnectionModeBehaviorTests: XCTestCase {
    @MainActor
    private func makeMonitor(
        _ name: String,
        share: NetworkShare,
        network: StubNetworkReachability,
        mountService: StubMountService,
        vpnConnectionService: StubVPNConnectionService = StubVPNConnectionService()
    ) -> (ShareMonitor, SettingsStore, RecordingNotificationService) {
        let notifier = RecordingNotificationService()
        let suiteName = "OtterTests.ConnectionMode.\(name)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        settings.addShare(share)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            vpnConnectionService: vpnConnectionService,
            networkService: network,
            notificationService: notifier,
            eventLog: ShareEventLog(defaults: defaults),
            defaults: defaults
        )
        return (monitor, settings, notifier)
    }

    private func share(
        _ mode: ConnectionMode,
        rules: ShareRules = ShareRules()
    ) -> NetworkShare {
        NetworkShare(
            displayName: "Media",
            urlString: "smb://server.local/Media",
            mountPath: "/Volumes/Media",
            connectionMode: mode,
            rules: rules
        )
    }

    // MARK: - Keep Connected

    @MainActor
    func testKeepConnectedMountsWithoutConsultingASavedVPN() async {
        let vpnShare = share(
            .keepConnected,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, settings, _) = makeMonitor(
            "KeepConnectedIgnoresVPN",
            share: vpnShare,
            network: StubNetworkReachability(isOnline: true, isReachable: true),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        await monitor.evaluate(vpnShare, reason: .timer)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertEqual(monitor.status(for: vpnShare), .connected)
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        // Hidden, not deleted: switching back to Adaptive must find the VPN.
        XCTAssertEqual(settings.share(id: vpnShare.id)?.rules.requiredVPNName, "Work VPN")
    }

    @MainActor
    func testKeepConnectedKeepsRetryingWhenTheServerGoesAway() async {
        let keepConnected = share(.keepConnected)
        let (monitor, _, _) = makeMonitor(
            "KeepConnectedRetries",
            share: keepConnected,
            network: StubNetworkReachability(isOnline: true, isReachable: false),
            mountService: StubMountService()
        )

        await monitor.evaluate(keepConnected, reason: .timer)
        let state = monitor.runtimeState(for: keepConnected)

        XCTAssertEqual(state.status, .waitingForNetwork)
        XCTAssertEqual(state.failureCount, 1)
        XCTAssertNotNil(state.nextRetryDate)
    }

    // MARK: - Adaptive

    @MainActor
    func testAdaptiveBringsUpTheVPNBeforeMountingAwayFromTheLocalNetwork() async {
        let adaptive = share(
            .adaptive,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, _, _) = makeMonitor(
            "AdaptiveConnectsVPN",
            share: adaptive,
            network: StubNetworkReachability(
                isOnline: true,
                isReachable: false,
                isReachableAfterVPNConnection: true,
                vpnNameToActivateOnRefresh: "Work VPN"
            ),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        await monitor.evaluate(adaptive, reason: .timer)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        XCTAssertEqual(vpnConnectionNames, ["Work VPN"])
        XCTAssertEqual(mountCallCount, 1)
        XCTAssertEqual(monitor.status(for: adaptive), .connected)
    }

    @MainActor
    func testAdaptiveKeepsTryingWhenItCannotEstablishTheConnection() async {
        let adaptive = share(.adaptive)
        let (monitor, _, _) = makeMonitor(
            "AdaptiveRetries",
            share: adaptive,
            network: StubNetworkReachability(isOnline: true, isReachable: false),
            mountService: StubMountService()
        )

        await monitor.evaluate(adaptive, reason: .timer)
        let state = monitor.runtimeState(for: adaptive)

        XCTAssertEqual(state.status, .waitingForNetwork)
        XCTAssertNotNil(state.nextRetryDate)
    }

    // MARK: - Manual

    @MainActor
    func testManualStaysQuietAndDoesNotStartAVPNInTheBackground() async {
        let manual = share(
            .manual,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService()
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, _, notifier) = makeMonitor(
            "ManualQuiet",
            share: manual,
            network: StubNetworkReachability(isOnline: true, isReachable: true),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        for reason in [MonitorReason.launch, .timer, .networkChanged, .volumeChanged] {
            await monitor.evaluate(manual, reason: reason)
        }

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        let state = monitor.runtimeState(for: manual)

        XCTAssertEqual(mountCallCount, 0)
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        // Not "waiting for VPN": nothing is expected of this share right now.
        XCTAssertEqual(state.status, .disconnected)
        XCTAssertNil(state.nextRetryDate)
        XCTAssertFalse(notifier.transitions.contains { $0.current.needsAttention })
    }

    @MainActor
    func testManualConnectsOnRequestAndReportsThatAttemptsFailure() async {
        let manual = share(.manual)
        let (monitor, settings, notifier) = makeMonitor(
            "ManualRequested",
            share: manual,
            network: StubNetworkReachability(isOnline: true, isReachable: false),
            mountService: StubMountService()
        )

        await monitor.mount(manual)
        let state = monitor.runtimeState(for: manual)

        guard case .failed = state.status else {
            return XCTFail("A requested connection should report its failure, got \(state.status)")
        }
        // Reported once, not turned into a background retry loop.
        XCTAssertNil(state.nextRetryDate)
        XCTAssertEqual(state.failureCount, 0)
        XCTAssertTrue(notifier.requestedAttemptFlags.allSatisfy { $0 })
        // Connecting on demand is not a reconfiguration.
        XCTAssertEqual(settings.share(id: manual.id)?.connectionMode, .manual)
    }

    @MainActor
    func testManualStartsTheVPNWhenTheUserAsksToConnect() async {
        let manual = share(
            .manual,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, _, _) = makeMonitor(
            "ManualStartsVPN",
            share: manual,
            network: StubNetworkReachability(
                isOnline: true,
                isReachable: false,
                isReachableAfterVPNConnection: true,
                vpnNameToActivateOnRefresh: "Work VPN"
            ),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        await monitor.mount(manual)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertEqual(vpnConnectionNames, ["Work VPN"])
        XCTAssertEqual(monitor.status(for: manual), .connected)
    }

    @MainActor
    func testManualUsesTheLocalServerWithoutStartingTheConfiguredVPN() async {
        let manual = share(
            .manual,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let network = StubNetworkReachability(isOnline: true, isReachable: true)
        let (monitor, _, _) = makeMonitor(
            "ManualPrefersLocalNetwork",
            share: manual,
            network: network,
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        await monitor.mount(manual)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        let mountCallCount = await mountService.mountCallCount
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertEqual(network.canReachCallCount, 1)
        XCTAssertEqual(mountCallCount, 1)
        XCTAssertEqual(monitor.status(for: manual), .connected)
    }

    @MainActor
    func testManualKeepsALocalMountWhileItsVPNIsDown() async {
        // Mounted on the home network (by Otter or from Finder) after an
        // earlier session over the VPN. The VPN is down but the server answers.
        let manual = share(
            .manual,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService(mountedURL: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, _, _) = makeMonitor(
            "ManualKeepsLocalMount",
            share: manual,
            network: StubNetworkReachability(isOnline: true, isReachable: true),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        for reason in [MonitorReason.volumeChanged, .timer, .networkChanged] {
            await monitor.evaluate(manual, reason: reason)
        }

        let unmountCallCount = await mountService.unmountCallCount
        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertEqual(unmountCallCount, 0, "A share reachable on the LAN must not be unmounted for lacking a VPN")
        XCTAssertTrue(vpnConnectionNames.isEmpty)
        XCTAssertEqual(monitor.status(for: manual), .connected)
    }

    @MainActor
    func testManualStillReleasesAMountTheServerNoLongerAnswers() async {
        // The VPN that carried the mount went away and the server is out of reach.
        let manual = share(
            .manual,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService(mountedURL: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let (monitor, _, _) = makeMonitor(
            "ManualReleasesStaleMount",
            share: manual,
            network: StubNetworkReachability(isOnline: true, isReachable: false),
            mountService: mountService
        )

        await monitor.evaluate(manual, reason: .networkChanged)

        let unmountCallCount = await mountService.unmountCallCount
        XCTAssertEqual(unmountCallCount, 1)
        XCTAssertEqual(monitor.status(for: manual), .disconnected)
    }

    // MARK: - Connect Once

    @MainActor
    func testConnectOnceMountsAtLaunchThenStopsMaintainingTheShare() async {
        let connectOnce = share(.connectOnce)
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let (monitor, _, notifier) = makeMonitor(
            "ConnectOnceLaunch",
            share: connectOnce,
            network: StubNetworkReachability(isOnline: true, isReachable: true),
            mountService: mountService
        )

        await monitor.evaluate(connectOnce, reason: .launch)
        XCTAssertEqual(monitor.status(for: connectOnce), .connected)

        // The volume disappears; the stub keeps reporting nothing mounted.
        await monitor.evaluate(connectOnce, reason: .volumeChanged)
        await monitor.evaluate(connectOnce, reason: .timer)

        let mountCallCount = await mountService.mountCallCount
        let state = monitor.runtimeState(for: connectOnce)

        XCTAssertEqual(mountCallCount, 1, "Connect Once must not become Keep Connected")
        XCTAssertEqual(state.status, .disconnected)
        XCTAssertNil(state.nextRetryDate)
        XCTAssertFalse(notifier.transitions.contains { $0.current.needsAttention })
    }

    @MainActor
    func testConnectOnceDoesNotRetryAfterItsSingleAttemptFails() async {
        let connectOnce = share(.connectOnce)
        let network = StubNetworkReachability(isOnline: true, isReachable: false)
        let (monitor, _, notifier) = makeMonitor(
            "ConnectOnceFails",
            share: connectOnce,
            network: network,
            mountService: StubMountService()
        )

        await monitor.evaluate(connectOnce, reason: .launch)
        let launchState = monitor.runtimeState(for: connectOnce)
        let reachChecksAfterLaunch = network.canReachCallCount

        guard case .failed = launchState.status else {
            return XCTFail("The one attempt should be surfaced, got \(launchState.status)")
        }
        XCTAssertNil(launchState.nextRetryDate)
        // The failure belongs to the attempt Otter was asked to make.
        XCTAssertTrue(notifier.requestedAttemptFlags.allSatisfy { $0 })

        await monitor.evaluate(connectOnce, reason: .timer)
        // The reported failure survives an ordinary tick.
        if case .failed = monitor.runtimeState(for: connectOnce).status {} else {
            XCTFail("The failure should stay visible between triggers")
        }

        await monitor.evaluate(connectOnce, reason: .networkChanged)

        XCTAssertEqual(network.canReachCallCount, reachChecksAfterLaunch, "No persistent retrying")
        XCTAssertEqual(monitor.runtimeState(for: connectOnce).status, .disconnected)
    }

    @MainActor
    func testConnectOnceUsesTheConfiguredVPNForItsOneAttempt() async {
        let connectOnce = share(
            .connectOnce,
            rules: ShareRules(vpnRuleEnabled: true, vpnName: "Work VPN", connectVPNAutomatically: true)
        )
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let vpnConnectionService = StubVPNConnectionService()
        let (monitor, _, _) = makeMonitor(
            "ConnectOnceVPN",
            share: connectOnce,
            network: StubNetworkReachability(
                isOnline: true,
                isReachable: false,
                isReachableAfterVPNConnection: true,
                vpnNameToActivateOnRefresh: "Work VPN"
            ),
            mountService: mountService,
            vpnConnectionService: vpnConnectionService
        )

        await monitor.evaluate(connectOnce, reason: .launch)

        let vpnConnectionNames = await vpnConnectionService.connectionNames
        XCTAssertEqual(vpnConnectionNames, ["Work VPN"])
        XCTAssertEqual(monitor.status(for: connectOnce), .connected)
    }

    // MARK: - Modes are the user's choice

    @MainActor
    func testConnectingEverythingDoesNotRewriteConnectionModes() async {
        let manual = share(.manual)
        let mountService = StubMountService(mountResult: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true))
        let (monitor, settings, _) = makeMonitor(
            "MountAllKeepsModes",
            share: manual,
            network: StubNetworkReachability(isOnline: true, isReachable: true),
            mountService: mountService
        )

        await monitor.mountAll()

        let mountCallCount = await mountService.mountCallCount
        XCTAssertEqual(mountCallCount, 1)
        XCTAssertEqual(monitor.status(for: manual), .connected)
        XCTAssertEqual(settings.share(id: manual.id)?.connectionMode, .manual)
    }

    func testOnlyThePersistentModesComplainAboutUnexpectedOutages() {
        XCTAssertTrue(ConnectionMode.keepConnected.reportsUnexpectedProblems)
        XCTAssertTrue(ConnectionMode.adaptive.reportsUnexpectedProblems)
        XCTAssertFalse(ConnectionMode.manual.reportsUnexpectedProblems)
        XCTAssertFalse(ConnectionMode.connectOnce.reportsUnexpectedProblems)

        XCTAssertFalse(ConnectionMode.keepConnected.usesRemoteAccess)
        XCTAssertTrue(ConnectionMode.adaptive.usesRemoteAccess)
        XCTAssertTrue(ConnectionMode.manual.usesRemoteAccess)
        XCTAssertTrue(ConnectionMode.connectOnce.usesRemoteAccess)
    }
}

final class ServerAliasTests: XCTestCase {
    func testDotLocalConfiguredHostDeterminesCanonicalName() {
        XCTAssertEqual(ServerAlias.canonicalHost(for: "RoonieNAS-Pro.local"), "roonienas-pro")
    }

    func testBonjourServiceHostResolvesToTheBrowsedName() {
        XCTAssertEqual(ServerAlias.canonicalHost(for: "Living Room NAS._smb._tcp.local"), "living room nas")
    }

    func testHostThatIsAlreadyTheBrowsedNameIsNotAnAlias() {
        XCTAssertNil(ServerAlias.canonicalHost(for: "RoonieNAS-Pro"))
    }

    func testOrdinaryDNSNamesAndIPAddressesAreLeftAlone() {
        XCTAssertNil(ServerAlias.canonicalHost(for: "nas.example.com"))
        XCTAssertNil(ServerAlias.canonicalHost(for: "192.168.1.20"))
        XCTAssertNil(ServerAlias.canonicalHost(for: "fe80::1"))
    }

    func testIdentityCollapsesEveryAliasFormOfOneServer() {
        let identities = ["nas", "NAS.local", "nas._smb._tcp.local.", "NAS."].map(ServerAlias.identity)
        XCTAssertEqual(Set(identities.compactMap { $0 }), ["nas"])
    }

    func testURLKeepsEverythingButTheHost() {
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://nas.local:4450/Media",
            mountPath: "/Volumes/Media"
        )

        XCTAssertEqual(ServerAlias.urlString(for: share, replacingHostWith: "nas"), "smb://nas:4450/Media")
    }
}

final class SavedSMBShareKeychainTests: XCTestCase {
    func testKeychainDefaultPortIsAcceptedRatherThanDiscarded() throws {
        // macOS writes port 0 for an ordinary SMB connection, so this is the
        // shape of essentially every credential Finder saves.
        let savedShare = try XCTUnwrap(
            SavedSMBShare(host: "roonienas-pro", path: "Vault", port: 0)
        )

        XCTAssertNil(savedShare.port)
        XCTAssertEqual(savedShare.displayName, "Vault")
        XCTAssertEqual(savedShare.connectionURL?.absoluteString, "smb://roonienas-pro/Vault")
    }

    func testServerOnlyCredentialSavedUnderItsBonjourNameOffersTheSharePicker() throws {
        let savedShare = try XCTUnwrap(
            SavedSMBShare(host: "RoonieNAS-Pro._smb._tcp.local", path: nil, port: 0)
        )

        XCTAssertFalse(savedShare.hasSharePath)
        XCTAssertEqual(savedShare.connectionURL?.absoluteString, "smb://RoonieNAS-Pro._smb._tcp.local/")
    }

    func testGenuinelyInvalidPortIsStillRejected() {
        XCTAssertNil(SavedSMBShare(host: "nas.local", path: "Vault", port: 70_000))
        XCTAssertNil(SavedSMBShare(host: "nas.local", path: "Vault", port: -1))
        XCTAssertEqual(SavedSMBShare(host: "nas.local", path: "Vault", port: 4_450)?.port, 4_450)
    }
}

final class ServerAliasCredentialTests: XCTestCase {
    func testCandidatesCoverEverySpellingMacOSFilesAnSMBPasswordUnder() {
        let candidates = ServerAlias.credentialHostCandidates(for: "RoonieNAS-Pro.local")

        // The keychain matches a server name exactly, so the spelling the user
        // typed has to survive alongside the lowercased forms.
        XCTAssertTrue(candidates.contains("RoonieNAS-Pro.local"))
        XCTAssertTrue(candidates.contains("RoonieNAS-Pro"))
        XCTAssertTrue(candidates.contains("RoonieNAS-Pro._smb._tcp.local"))
        XCTAssertTrue(candidates.contains("roonienas-pro"))
        XCTAssertEqual(candidates.count, Set(candidates).count)
    }

    func testCandidatesForABonjourServiceNameIncludeThePlainAddress() {
        let candidates = ServerAlias.credentialHostCandidates(for: "RoonieNAS-Pro._smb._tcp.local")

        XCTAssertTrue(candidates.contains("RoonieNAS-Pro"))
        XCTAssertTrue(candidates.contains("RoonieNAS-Pro.local"))
    }

    func testOrdinaryDNSNamesAndIPAddressesHaveNoAliasSpellings() {
        XCTAssertEqual(ServerAlias.credentialHostCandidates(for: "nas.example.com"), ["nas.example.com"])
        XCTAssertEqual(ServerAlias.credentialHostCandidates(for: "10.11.1.241"), ["10.11.1.241"])
    }

    func testLookupFindsAPasswordSavedUnderTheBonjourSpelling() {
        // The share is addressed by the plain name while macOS filed the
        // password under the Bonjour service name — the case that made Otter
        // report "no keychain credentials" for a server that had them.
        let store = AliasCredentialStore(hosts: ["RoonieNAS-Pro._smb._tcp.local"])

        XCTAssertTrue(store.hasCredentials(forAnyAliasOf: "RoonieNAS-Pro"))
        XCTAssertTrue(store.hasCredentials(forAnyAliasOf: "RoonieNAS-Pro.local"))
        XCTAssertEqual(
            store.savedCredentialHost(matching: "RoonieNAS-Pro"),
            "RoonieNAS-Pro._smb._tcp.local"
        )
        XCTAssertFalse(store.hasCredentials(forAnyAliasOf: "OtherNAS"))
    }

    func testDisplayNameKeepsCapitalization() {
        XCTAssertEqual(ServerAlias.displayName(for: "RoonieNAS-Pro.local"), "RoonieNAS-Pro")
        XCTAssertEqual(ServerAlias.displayName(for: "RoonieNAS-Pro._smb._tcp.local"), "RoonieNAS-Pro")
    }
}

final class ShareDeduplicationTests: XCTestCase {
    @MainActor
    private func makeSettings(_ name: String) -> (SettingsStore, UserDefaults) {
        let suiteName = "OtterTests.ShareDeduplication.\(name)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        settings.completeOnboarding()
        return (settings, defaults)
    }

    @MainActor
    private func makeMonitor(
        settings: SettingsStore,
        defaults: UserDefaults,
        eventLog: ShareEventLog,
        mountedURL: URL?
    ) -> ShareMonitor {
        ShareMonitor(
            settings: settings,
            mountService: StubMountService(mountedURL: mountedURL, mountResult: mountedURL),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: StubNetworkReachability(isOnline: true, isReachable: true),
            notificationService: RecordingNotificationService(),
            eventLog: eventLog,
            defaults: defaults
        )
    }

    func testVolumesMountedThroughAnAliasOrCachedAddressMatchTheSameShare() {
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://nas.local/Vault",
            mountPath: "/Volumes/Vault",
            cachedIPAddresses: ["10.11.1.241"],
            cachedIPAddressesAreSessionVerified: true
        )
        let volumes = [
            MountedShareSuggestion(displayName: "Vault", urlString: "smb://nas.local/Vault", mountPath: "/Volumes/Vault"),
            MountedShareSuggestion(displayName: "Vault", urlString: "smb://10.11.1.241/Vault", mountPath: "/Volumes/Vault-1"),
            MountedShareSuggestion(displayName: "Vault", urlString: "smb://nas/Vault", mountPath: "/Volumes/Vault-2"),
            MountedShareSuggestion(displayName: "Repo", urlString: "smb://nas.local/Repo", mountPath: "/Volumes/Repo")
        ]

        let matches = ShareDeduplicationService.volumes(volumes, matching: share)

        XCTAssertEqual(matches.map(\.mountPath), ["/Volumes/Vault", "/Volumes/Vault-1", "/Volumes/Vault-2"])
        XCTAssertEqual(
            ShareDeduplicationService.preferredVolume(among: matches, for: share)?.mountPath,
            "/Volumes/Vault"
        )
    }

    func testPreferredVolumeFallsBackToTheNameMacOSDidNotRename() {
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://nas.local/Vault",
            mountPath: "/Volumes/Vault-1",
            cachedIPAddresses: ["10.11.1.241"],
            cachedIPAddressesAreSessionVerified: true
        )
        let matches = [
            MountedShareSuggestion(displayName: "Vault", urlString: "smb://10.11.1.241/Vault", mountPath: "/Volumes/Vault-1"),
            MountedShareSuggestion(displayName: "Vault", urlString: "smb://nas/Vault", mountPath: "/Volumes/Vault")
        ]

        XCTAssertEqual(
            ShareDeduplicationService.preferredVolume(among: matches, for: share)?.mountPath,
            "/Volumes/Vault"
        )
    }

    @MainActor
    func testConnectedAliasShareIsReconnectedAfterConfirmation() async {
        let (settings, defaults) = makeSettings("Canonical")
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://nas.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Vault", isDirectory: true)
        let monitor = makeMonitor(settings: settings, defaults: defaults, eventLog: eventLog, mountedURL: mountedURL)
        await monitor.evaluate(share, reason: .manual, force: true)
        XCTAssertEqual(monitor.status(for: share), .connected)

        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: RecordingCredentialStore(),
            resolver: StubHostResolver(result: "10.11.1.241"),
            confirmCanonicalReconnect: { _, _, _ in true },
            discoverVolumes: { [] },
            unmountVolume: { _ in true },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        XCTAssertEqual(settings.share(id: share.id)?.urlString, "smb://nas/Vault")
        XCTAssertEqual(monitor.status(for: share), .connected)
        XCTAssertEqual(eventLog.events(for: share.id).first?.kind, .duplicateResolved)
        XCTAssertEqual(service.recentResolutions.count, 1)

        // The rewritten address is already the browsed name, so a second pass
        // has nothing left to do.
        await service.scan()
        XCTAssertEqual(service.recentResolutions.count, 1)
    }

    @MainActor
    func testResolverOverlapCannotReconnectWithoutConfirmation() async {
        let (settings, defaults) = makeSettings("ConfirmationRequired")
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://RoonieNAS-Pro.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Vault", isDirectory: true)
        let mountService = StubMountService(mountedURL: mountedURL, mountResult: mountedURL)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: mountService,
            wakeOnLANService: StubWakeOnLANService(),
            networkService: StubNetworkReachability(isOnline: true, isReachable: true),
            notificationService: RecordingNotificationService(),
            eventLog: eventLog,
            defaults: defaults
        )
        await monitor.evaluate(share, reason: .manual, force: true)

        let credentials = AliasCredentialStore(hosts: ["RoonieNAS-Pro._smb._tcp.local"])
        var requestedChange: (from: String, to: String)?
        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: credentials,
            resolver: StubHostResolver(result: "10.11.1.241"),
            confirmCanonicalReconnect: { _, fromHost, toHost in
                requestedChange = (fromHost, toHost)
                return false
            },
            discoverVolumes: { [] },
            unmountVolume: { _ in true },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        let unmountCallCount = await mountService.unmountCallCount
        XCTAssertEqual(requestedChange?.from, "RoonieNAS-Pro.local")
        XCTAssertEqual(requestedChange?.to, "roonienas-pro")
        XCTAssertEqual(settings.share(id: share.id)?.urlString, share.urlString)
        XCTAssertTrue(credentials.syncedPairs.isEmpty)
        XCTAssertEqual(unmountCallCount, 0)
        XCTAssertEqual(monitor.status(for: share), .connected)
        XCTAssertTrue(service.recentResolutions.isEmpty)
    }

    @MainActor
    func testAliasIsLeftAloneWhenTheBrowsedNameLeadsSomewhereElse() async {
        let (settings, defaults) = makeSettings("DifferentServer")
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://nas.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Vault", isDirectory: true)
        let monitor = makeMonitor(settings: settings, defaults: defaults, eventLog: eventLog, mountedURL: mountedURL)
        await monitor.evaluate(share, reason: .manual, force: true)

        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: RecordingCredentialStore(),
            resolver: HostMapResolver(["nas.local": ["10.11.1.241"], "nas": ["10.11.1.99"]]),
            discoverVolumes: { [] },
            unmountVolume: { _ in true },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        XCTAssertEqual(settings.share(id: share.id)?.urlString, "smb://nas.local/Vault")
        XCTAssertTrue(service.recentResolutions.isEmpty)
    }

    @MainActor
    func testDisconnectedShareIsNotReconnectedJustToChangeItsAddress() async {
        let (settings, defaults) = makeSettings("Disconnected")
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://nas.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let monitor = makeMonitor(settings: settings, defaults: defaults, eventLog: eventLog, mountedURL: nil)
        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: RecordingCredentialStore(),
            resolver: StubHostResolver(result: "10.11.1.241"),
            discoverVolumes: { [] },
            unmountVolume: { _ in true },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        XCTAssertEqual(settings.share(id: share.id)?.urlString, "smb://nas.local/Vault")
        XCTAssertTrue(service.recentResolutions.isEmpty)
    }

    @MainActor
    func testSecondCopyOfAMountedShareIsUnmounted() async {
        let (settings, defaults) = makeSettings("RedundantVolume")
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://nas.local/Vault",
            mountPath: "/Volumes/Vault",
            cachedIPAddresses: ["10.11.1.241"],
            cachedIPAddressesAreSessionVerified: true
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let monitor = makeMonitor(settings: settings, defaults: defaults, eventLog: eventLog, mountedURL: nil)
        let unmounted = UnmountRecorder()
        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: RecordingCredentialStore(),
            resolver: StubHostResolver(result: "10.11.1.241"),
            discoverVolumes: {
                [
                    MountedShareSuggestion(displayName: "Vault", urlString: "smb://nas.local/Vault", mountPath: "/Volumes/Vault"),
                    MountedShareSuggestion(displayName: "Vault", urlString: "smb://10.11.1.241/Vault", mountPath: "/Volumes/Vault-1")
                ]
            },
            unmountVolume: { url in await unmounted.record(url) },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        let paths = await unmounted.paths
        XCTAssertEqual(paths, ["/Volumes/Vault-1"])
        XCTAssertEqual(settings.share(id: share.id)?.mountPath, "/Volumes/Vault")
        XCTAssertEqual(eventLog.events(for: share.id).first?.kind, .duplicateResolved)
    }

    @MainActor
    func testNothingHappensWhileDeduplicationIsTurnedOff() async {
        let (settings, defaults) = makeSettings("Disabled")
        settings.updatePreferences { $0.deduplicateConnections = false }
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://nas.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Vault", isDirectory: true)
        let monitor = makeMonitor(settings: settings, defaults: defaults, eventLog: eventLog, mountedURL: mountedURL)
        await monitor.evaluate(share, reason: .manual, force: true)

        let unmounted = UnmountRecorder()
        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: RecordingCredentialStore(),
            resolver: StubHostResolver(result: "10.11.1.241"),
            discoverVolumes: {
                [
                    MountedShareSuggestion(displayName: "Vault", urlString: "smb://nas.local/Vault", mountPath: "/Volumes/Vault"),
                    MountedShareSuggestion(displayName: "Vault", urlString: "smb://10.11.1.241/Vault", mountPath: "/Volumes/Vault-1")
                ]
            },
            unmountVolume: { url in await unmounted.record(url) },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        let paths = await unmounted.paths
        XCTAssertTrue(paths.isEmpty)
        XCTAssertEqual(settings.share(id: share.id)?.urlString, "smb://nas.local/Vault")
    }
}

extension ShareDeduplicationTests {
    @MainActor
    func testSavedPasswordIsCarriedOverFromTheBonjourSpelling() async {
        let (settings, defaults) = makeSettings("CredentialCarry")
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://RoonieNAS-Pro.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Vault", isDirectory: true)
        let monitor = makeMonitor(settings: settings, defaults: defaults, eventLog: eventLog, mountedURL: mountedURL)
        await monitor.evaluate(share, reason: .manual, force: true)

        // Exactly how macOS files a password saved through Finder.
        let credentials = AliasCredentialStore(hosts: ["RoonieNAS-Pro._smb._tcp.local"])
        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: credentials,
            resolver: StubHostResolver(result: "10.11.1.241"),
            confirmCanonicalReconnect: { _, _, _ in true },
            discoverVolumes: { [] },
            unmountVolume: { _ in true },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        XCTAssertEqual(settings.share(id: share.id)?.urlString, "smb://roonienas-pro/Vault")
        XCTAssertEqual(credentials.syncedPairs.map(\.to), ["roonienas-pro"])
        XCTAssertEqual(credentials.syncedPairs.map(\.from), ["RoonieNAS-Pro._smb._tcp.local"])
    }

    @MainActor
    func testShareIsLeftAloneWhenItsPasswordCannotFollowTheNewAddress() async {
        let (settings, defaults) = makeSettings("CredentialStuck")
        let share = NetworkShare(
            displayName: "Vault",
            urlString: "smb://RoonieNAS-Pro.local/Vault",
            mountPath: "/Volumes/Vault"
        )
        settings.addShare(share)

        let eventLog = ShareEventLog(defaults: defaults)
        let mountedURL = URL(fileURLWithPath: "/Volumes/Vault", isDirectory: true)
        let monitor = makeMonitor(settings: settings, defaults: defaults, eventLog: eventLog, mountedURL: mountedURL)
        await monitor.evaluate(share, reason: .manual, force: true)

        let credentials = AliasCredentialStore(
            hosts: ["RoonieNAS-Pro._smb._tcp.local"],
            allowsSync: false
        )
        let service = ShareDeduplicationService(
            settings: settings,
            monitor: monitor,
            eventLog: eventLog,
            credentialStore: credentials,
            resolver: StubHostResolver(result: "10.11.1.241"),
            confirmCanonicalReconnect: { _, _, _ in true },
            discoverVolumes: { [] },
            unmountVolume: { _ in true },
            workspaceNotificationCenter: NotificationCenter(),
            scanDelay: 0
        )

        await service.scan()

        // Reconnecting would have put a password prompt in front of the user.
        XCTAssertEqual(settings.share(id: share.id)?.urlString, "smb://RoonieNAS-Pro.local/Vault")
        XCTAssertTrue(service.recentResolutions.isEmpty)
        XCTAssertEqual(monitor.status(for: share), .connected)
    }
}

private final class AliasCredentialStore: CredentialStoring, @unchecked Sendable {
    private var hosts: Set<String>
    private let allowsSync: Bool
    private(set) var syncedPairs: [(from: String, to: String)] = []

    init(hosts: Set<String>, allowsSync: Bool = true) {
        self.hosts = hosts
        self.allowsSync = allowsSync
    }

    // Case-sensitive, exactly like the keychain.
    func hasCredentials(for host: String) -> Bool {
        hosts.contains(host)
    }

    func syncCredentials(fromHost: String, toHost: String) -> Bool {
        guard allowsSync, hosts.contains(fromHost) else { return false }
        syncedPairs.append((from: fromHost, to: toHost))
        hosts.insert(toHost)
        return true
    }

    func removeFallbackCredentials(for host: String) {
        hosts.remove(host)
    }
}

private struct HostMapResolver: HostResolving {
    private let addressesByHost: [String: [String]]

    init(_ addressesByHost: [String: [String]]) {
        self.addressesByHost = addressesByHost
    }

    func resolveIPAddresses(for hostname: String) async -> [String] {
        addressesByHost[hostname.lowercased()] ?? []
    }
}

private actor UnmountRecorder {
    private(set) var paths: [String] = []

    func record(_ url: URL) -> Bool {
        paths.append(url.standardizedFileURL.path)
        return true
    }
}

final class NASDiagnosticsTests: XCTestCase {
    func testSMBActiveStateIsNotInferredFromCapabilities() {
        let smb = SMBInspector.parseAttributes(["SMB_VERSION": "SMB_3.1.1", "SIGNING_SUPPORTED": true, "ENCRYPTION_REQUIRED": true])
        XCTAssertEqual(smb.dialect, "SMB 3.1.1")
        XCTAssertNil(smb.signing)
        XCTAssertNil(smb.encryption)
        XCTAssertNil(smb.multichannel)
        let disabled = SMBInspector.parseAttributes(["SIGNING_ON": false, "SMB_CURR_ENCRYPT_ALGORITHM": NSNull()])
        XCTAssertEqual(disabled.signing, false)
        XCTAssertEqual(disabled.encryption, false)
    }

    func testSMBTextFallbackAndUnknownValues() {
        let result = SMBInspector.parseText("  SMB_VERSION SMB_3.0.2\n SIGNING_ON TRUE\n SMB_CURR_ENCRYPT_ALGORITHM AES-128-GCM\n")
        XCTAssertEqual(result.dialect, "SMB 3.0.2")
        XCTAssertEqual(result.signing, true)
        XCTAssertEqual(result.encryption, true)
        XCTAssertNil(SMBInspector.parseText("permission denied").signing)
        XCTAssertNil(SMBInspector.parseText("SIGNING_ON unsupported").signing)
    }

    func testMultichannelUsesOnlyRequestedMountAndActiveChannels() throws {
        let fixture = #"{"/Volumes/Photos":{"session_info":{"mc_on":"yes"},"multi_channel_status":{"0":{"client_interface":"en5","server_inet":"192.168.1.20","state":"session active","link_speed":"2500000000"},"1":{"client_interface":"en0","server_inet":"192.168.1.20","state":"session inactive"}}},"/Volumes/Other":{"session_info":{"mc_on":"no"}}}"#
        let smb = try XCTUnwrap(SMBMultichannelInspector.parseJSON(fixture, mountPath: "/Volumes/Photos", into: SMBDiagnostic()))
        XCTAssertEqual(smb.multichannel, true)
        XCTAssertEqual(smb.channels?.count, 2)
        XCTAssertEqual(smb.channels?.filter(\.isActive).count, 1)
        XCTAssertEqual(smb.activeChannels?.compactMap(\.serverIP), ["192.168.1.20"])
        XCTAssertEqual(smb.channels?.first(where: \.isActive)?.linkMbps, 2500)
        XCTAssertNil(SMBMultichannelInspector.parseJSON(fixture, mountPath: "/Volumes/Missing", into: SMBDiagnostic()))
    }

    func testMalformedChannelDoesNotBecomeZeroActiveChannels() throws {
        let smb = try XCTUnwrap(SMBMultichannelInspector.parseJSON(#"{"/Volumes/Photos":{"multi_channel_status":{"0":{"new_state_field":"active"}}}}"#, mountPath: "/Volumes/Photos", into: SMBDiagnostic()))
        XCTAssertNil(smb.channels)
        XCTAssertEqual(smb.multichannelText, "Unavailable")
    }

    func testMultichannelTextFallback() {
        let smb = SMBMultichannelInspector.parseText("""
        Session: /Volumes/Photos
        Info: Multichannel ON: yes, Reconnect Count: 0
        M 0 en11 (Ethernet) 18 (RSS) [session active       ] 192.168.0.100 445 2.5 Gb
          1 en0 (Wi-Fi) 19 [session inactive] 192.168.0.100 445 1.0 Gb
        """, into: SMBDiagnostic())
        XCTAssertEqual(smb.multichannel, true)
        XCTAssertEqual(smb.channels?.count, 2)
        XCTAssertFalse(smb.wifiParticipating)
        XCTAssertEqual(smb.channels?.first?.linkMbps, 2500)
    }

    func testNegotiatedMediaRequiresActiveStatus() {
        XCTAssertEqual(NetworkInterfaceInspector.linkSpeed("media: autoselect (2500base-T <full-duplex>)\nstatus: active"), 2500)
        XCTAssertEqual(NetworkInterfaceInspector.linkSpeed("media: autoselect (10Gbase-T <full-duplex>)\nstatus: active"), 10000)
        XCTAssertNil(NetworkInterfaceInspector.linkSpeed("media: autoselect (1000baseT)\nstatus: inactive"))
        XCTAssertNil(NetworkInterfaceInspector.linkSpeed("media: autoselect\nstatus: active"))
    }

    func testLatencyIncludesLossAndMissingReplies() {
        let result = LatencyTester.parse("4 packets transmitted, 3 packets received, 25.0% packet loss\nround-trip min/avg/max/stddev = 0.5/0.8/1.2/0.1 ms")
        XCTAssertEqual(result.minimum, 0.5)
        XCTAssertEqual(result.average, 0.8)
        XCTAssertEqual(result.maximum, 1.2)
        XCTAssertEqual(result.loss, 25)
        let blocked = LatencyTester.parse("4 packets transmitted, 0 packets received, 100.0% packet loss")
        XCTAssertNil(blocked.average)
        XCTAssertEqual(blocked.loss, 100)
    }

    func testReadCeilingFindingRequiresSMBAndFasterWrite() {
        var result = NASDiagnosticResult(mount: MountDiagnostic(protocolName: "SMB", server: "nas.local", shareName: "Photos", mountPath: "/Volumes/Photos"))
        result.network.linkMbps = 2500
        result.performance = PerformanceDiagnostic(writeMBps: 220, readMBps: 109, bytes: 1_000_000_000, cacheBypass: true)
        XCTAssertTrue(result.findings.contains { $0.contains("SMB read performance") })
        result.performance?.writeMBps = 100
        XCTAssertFalse(result.findings.contains { $0.contains("SMB read performance") })
        result.performance?.writeMBps = 220
        result.mount.protocolName = "NFS"
        XCTAssertFalse(result.findings.contains { $0.contains("SMB read performance") })
        result.network.linkMbps = 1000
        XCTAssertTrue(result.findings.contains { $0.contains("currently operating at 1 Gb/s") })
    }

    func testTemporaryIPURLStripsCredentialsAndPreservesConfiguration() throws {
        let share = NetworkShare(displayName: "Photos", urlString: "smb://alice:secret@nas.local/Family%20Photos?token=private#secret", mountPath: "/Volumes/Photos")
        let url = try XCTUnwrap(NASDiagnosticsService.temporaryIPURL(share: share, address: "192.168.1.20"))
        XCTAssertEqual(url.absoluteString, "smb://192.168.1.20/Family%20Photos")
        XCTAssertTrue(share.urlString.contains("nas.local"))
        XCTAssertNil(NASDiagnosticsService.temporaryIPURL(share: share, address: "--help"))
        let ipv6 = try XCTUnwrap(NASDiagnosticsService.temporaryIPURL(share: share, address: "fd00::20"))
        XCTAssertEqual(ipv6.absoluteString, "smb://[fd00::20]/Family%20Photos")
    }

    func testReportContainsSelectedFieldsAndNoRawURL() {
        var result = NASDiagnosticResult(mount: MountDiagnostic(protocolName: "SMB", server: "nas.local", shareName: "Photos", mountPath: "/Volumes/Photos"))
        result.smb = SMBInspector.parseAttributes(["SMB_VERSION": "SMB_3.1.1", "USER_ID": "private-user", "password": "secret", "access_token": "private-token"])
        let report = DiagnosticReportBuilder.build(result)
        XCTAssertTrue(report.contains("Address: nas.local"))
        XCTAssertTrue(report.contains("Encryption: Unavailable"))
        XCTAssertTrue(report.contains("Not tested"))
        for secret in ["private-user", "secret", "private-token", "smb://"] { XCTAssertFalse(report.contains(secret)) }
    }

    func testPerformanceRefusesLocalVolumeBeforeCreatingAnything() async {
        let mount = MountDiagnostic(protocolName: "SMB", server: "nas.local", shareName: "Photos", mountPath: NSTemporaryDirectory())
        do {
            _ = try await SharePerformanceTester().test(mount: mount, gigabytes: 1) { _, _ in }
            XCTFail("Must refuse a local directory")
        } catch {
            XCTAssertTrue(error is SharePerformanceTester.Failure)
        }
    }

    func testCommandDeadlineAndCancellation() async {
        let start = Date()
        let result = await DiagnosticCommandRunner().run("/bin/sleep", ["30"], timeout: 0.1)
        XCTAssertNil(result)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)

        let cancellationStart = Date()
        let task = Task { await DiagnosticCommandRunner().run("/bin/sleep", ["10"]) }
        try? await Task.sleep(nanoseconds: 100_000_000)
        task.cancel()
        let cancelled = await task.value
        XCTAssertNil(cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(cancellationStart), 3)
    }
}

extension NASDiagnosticsTests {
    @MainActor
    func testDiagnosticRemountPassesIPOverrideWithoutChangingSavedServer() async throws {
        let suite = "OtterTests.NASDiagnostics.Remount." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(displayName: "Photos", urlString: "smb://nas.local/Photos", mountPath: "/Volumes/Photos")
        settings.addShare(share)
        let mount = StubMountService(mountResult: URL(fileURLWithPath: share.mountPath))
        let monitor = ShareMonitor(settings: settings, mountService: mount,
                                   wakeOnLANService: StubWakeOnLANService(),
                                   networkService: StubNetworkReachability(isOnline: true, isReachable: true),
                                   notificationService: RecordingNotificationService(),
                                   eventLog: ShareEventLog(defaults: defaults), defaults: defaults)
        let override = try XCTUnwrap(NASDiagnosticsService.temporaryIPURL(share: share, address: "192.168.1.20"))
        let completed = await monitor.remountForMaintenance(share, diagnosticURL: override)
        XCTAssertTrue(completed)
        let overrides = await mount.mountURLOverrides
        let overrideTrusts = await mount.mountOverrideTrusts
        XCTAssertEqual(overrides, [override])
        XCTAssertEqual(overrideTrusts, [.userApprovedDiagnostic])
        XCTAssertEqual(settings.share(id: share.id)?.urlString, share.urlString)
        XCTAssertEqual(monitor.status(for: share), .connected)
    }
}

extension NASDiagnosticsTests {
    func testPerformanceIOPreservesExistingFilesAndCleansOwnDirectory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OtterBenchmarkTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let userFile = directory.appendingPathComponent("user-file.txt")
        try Data("keep me".utf8).write(to: userFile)
        let olderTest = directory.appendingPathComponent(".otter-diagnostics-existing")
        try FileManager.default.createDirectory(at: olderTest, withIntermediateDirectories: false)
        let root = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        XCTAssertGreaterThanOrEqual(root, 0)
        defer { close(root) }
        let result = try await SharePerformanceTester.measure(in: root, path: directory.path, bytes: 8_000_000) { _, _ in }
        XCTAssertEqual(result.bytes, 8_000_000)
        XCTAssertGreaterThan(result.writeMBps, 0)
        XCTAssertGreaterThan(result.readMBps, 0)
        XCTAssertEqual(try String(contentsOf: userFile, encoding: .utf8), "keep me")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)), ["user-file.txt", ".otter-diagnostics-existing"])
    }

    func testPerformanceCancellationCleansTemporaryFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OtterCancelTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        XCTAssertGreaterThanOrEqual(root, 0)
        defer { close(root) }
        let (events, continuation) = AsyncStream<Void>.makeStream()
        let worker = Task.detached {
            try await SharePerformanceTester.measure(in: root, path: directory.path, bytes: 128_000_000) { value, _ in
                if value > 0 { continuation.yield(()) }
            }
        }
        for await _ in events { break }
        worker.cancel()
        continuation.finish()
        do {
            _ = try await worker.value
            XCTFail("Expected cancellation")
        } catch is CancellationError { }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }
}

private struct SlowDiagnosticResolver: HostResolving {
    func resolveIPAddresses(for hostname: String) async -> [String] {
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        return ["192.168.1.20"]
    }
}

extension NASDiagnosticsTests {
    func testResolutionDeadlineAndCancellationReleaseCaller() async {
        let start = Date()
        let addresses = await NASDiagnosticsService.resolve("nas.local", using: SlowDiagnosticResolver(), timeout: 0.05)
        XCTAssertTrue(addresses.isEmpty)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
        let task = Task { await NASDiagnosticsService.resolve("nas.local", using: SlowDiagnosticResolver()) }
        task.cancel()
        let cancelled = await task.value
        XCTAssertTrue(cancelled.isEmpty)
    }
}

private func healthyNASResult(performance: Bool = true) -> NASDiagnosticResult {
    var r = NASDiagnosticResult(mount: .init(protocolName: "SMB", server: "nas.local", shareName: "Vault", mountPath: "/Volumes/Vault", resolvedIP: "10.11.1.241", connectedUsing: "Hostname"))
    r.isComplete = true
    r.network = .init(interface: "en0", type: "Ethernet", localIP: "10.11.1.40", linkMbps: 1000, target: "10.11.1.241", targetIsSessionAddress: true)
    r.network.interfaceTypes = ["en0": "Ethernet", "en1": "Wi-Fi"]
    r.network.mtu = 1500
    r.network.duplex = "Full"
    r.network.wifi = .init(connected: true, usedForSMB: false)
    r.smb = .init(dialect: "SMB 3.1.1", signing: false, encryption: false, multichannel: true,
                  channels: [.init(interface: "en0", serverIP: "10.11.1.241", state: "session active", linkMbps: 1000)])
    r.latency = .init(minimum: 0.4, average: 0.5, maximum: 0.6, loss: 0)
    if performance { r.performance = .init(writeMBps: 82, readMBps: 111.6, bytes: 5_000_000_000, cacheBypass: true, duration: 62) }
    return r
}

extension NASDiagnosticsTests {
    func testHealthyGigabitExampleUsesPracticalEfficiency() throws {
        let r = healthyNASResult()
        XCTAssertEqual(r.health.state, .good)
        XCTAssertEqual(r.expectedMaxMBps, 118)
        XCTAssertEqual(diagnosticPercent(r.performance?.read.utilisation(expected: r.expectedMaxMBps)), "95%")
        XCTAssertEqual(diagnosticPercent(r.performance?.write.utilisation(expected: r.expectedMaxMBps)), "69%")
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "read-good" && $0.severity == .good })
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "write-plausible" && $0.severity == .info })
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "latency-good" && $0.severity == .good })
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "expected-ethernet" })
        XCTAssertFalse(r.detailedFindings.contains { $0.severity == .warning })
    }

    func testPracticalMaximaAndIncompleteHealth() {
        var r = healthyNASResult()
        for (speed, expected) in [(1000.0, 118.0), (2500, 295), (5000, 590), (10000, 1180)] {
            r.smb?.channels?[0].linkMbps = speed
            XCTAssertEqual(r.expectedMaxMBps, expected)
        }
        r.performance = nil
        XCTAssertEqual(r.health.state, .incomplete)
        r.smb?.channels = nil
        XCTAssertNil(r.expectedMaxMBps)
        XCTAssertEqual(r.health.state, .incomplete)
        r = healthyNASResult()
        r.isComplete = false
        XCTAssertEqual(r.health.state, .incomplete)
        r = healthyNASResult()
        r.latency?.loss = 25
        XCTAssertEqual(r.health.state, .needsAttention)
    }

    /// A 10GbE link is a ceiling, not an expectation: a NAS that cannot fill it
    /// is ordinary, and a 1 GB test on a link that fast measures almost nothing.
    func testFastLinkBelowCeilingIsNotTreatedAsAFault() {
        var r = healthyNASResult()
        r.smb?.channels?[0].linkMbps = 10000
        r.smb?.clientLinkMbps = ["en0": 10000]
        r.network.linkMbps = 10000
        // The reported case: 1 GB at 189 MB/s write, 884 MB/s read, few intervals.
        r.performance = .init(writeMBps: 189, readMBps: 884, bytes: 1_000_000_000, cacheBypass: true, duration: 6,
                              writeSamples: [.init(bytes: 600_000_000, duration: 0.8), .init(bytes: 400_000_000, duration: 4.5)],
                              readSamples: [.init(bytes: 710_000_000, duration: 0.79), .init(bytes: 290_000_000, duration: 0.34)])
        XCTAssertEqual(r.expectedMaxMBps, 1180)
        XCTAssertFalse(r.detailedFindings.contains { $0.severity == .warning })
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "write-short-test" && $0.severity == .info })
        XCTAssertEqual(r.health.state, .good)

        // A long enough test on the same link stays informational while the NAS
        // is still outrunning a gigabit connection.
        r.performance?.writeSamples = (0..<8).map { _ in .init(bytes: 189_000_000, duration: 1) }
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "write-storage-bound" && $0.severity == .info })
        XCTAssertFalse(r.detailedFindings.contains { $0.severity == .warning })
        XCTAssertEqual(r.health.state, .good)

        // Below what 1GbE would have delivered, a fast link is a real finding.
        r.performance?.writeMBps = 60
        r.performance?.writeSamples = (0..<8).map { _ in .init(bytes: 60_000_000, duration: 1) }
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "write-below-gigabit" && $0.severity == .warning })
        XCTAssertEqual(r.health.state, .needsAttention)

        // A gigabit link is expected to be saturated, so the old warning stands.
        var gigabit = healthyNASResult()
        gigabit.performance = .init(writeMBps: 40, readMBps: 111.6, bytes: 1_000_000_000, cacheBypass: true, duration: 30,
                                    writeSamples: (0..<8).map { _ in .init(bytes: 40_000_000, duration: 1) })
        XCTAssertTrue(gigabit.detailedFindings.contains { $0.id == "write-low" && $0.severity == .warning })
        XCTAssertEqual(gigabit.health.state, .needsAttention)
    }

    /// The reported range must contain the average shown next to it.
    func testReportedRangeAlwaysContainsTheAverage() {
        let short = ThroughputDiagnostic(averageMBps: 884, samples: [.init(bytes: 710_000_000, duration: 0.79), .init(bytes: 290_000_000, duration: 0.34)])
        XCTAssertEqual(short.minimumMBps.map { ($0 * 10).rounded() / 10 }, 852.9)
        XCTAssertEqual(short.maximumMBps.map { ($0 * 10).rounded() / 10 }, 898.7)
        XCTAssertLessThanOrEqual(short.minimumMBps!, 884)
        XCTAssertGreaterThanOrEqual(short.maximumMBps!, 884)
        XCTAssertNil(short.variation)

        // A single interval is not a range.
        XCTAssertNil(ThroughputDiagnostic(averageMBps: 899, samples: [.init(bytes: 710_000_000, duration: 0.79)]).minimumMBps)
        // A flush interval carries no bytes and is not a 0 MB/s drop.
        let flushed = ThroughputDiagnostic(averageMBps: 100, samples: (0..<7).map { _ in .init(bytes: 100_000_000, duration: 1) } + [.init(bytes: 0, duration: 2)])
        XCTAssertEqual(flushed.minimumMBps, 100)
        XCTAssertEqual(flushed.significantDrops, 0)
        XCTAssertFalse(flushed.isInconsistent)

        // The write average includes flush time even though a zero-byte flush
        // is not itself an interval rate.
        let slowFlush = ThroughputDiagnostic(
            averageMBps: 40,
            samples: [
                .init(bytes: 100_000_000, duration: 1),
                .init(bytes: 100_000_000, duration: 1),
                .init(bytes: 0, duration: 3)
            ]
        )
        XCTAssertEqual(slowFlush.minimumMBps, 40)
        XCTAssertEqual(slowFlush.maximumMBps, 100)
    }

    func testMultichannelBandwidthExcludesStandbyAndCapsSharedNIC() {
        var smb = healthyNASResult().smb!
        let active = smb.channels![0]
        smb.channels?.append(active)
        smb.channels?.append(.init(interface: "en9", serverIP: "10.11.1.241", state: "session inactive", linkMbps: 10000))
        XCTAssertEqual(smb.activeChannelCount, 2)
        XCTAssertEqual(smb.effectiveBandwidthMbps, 1000)
        XCTAssertEqual(smb.multichannelText, "Yes")
        smb.clientLinkMbps = ["en0": 2500]
        XCTAssertEqual(smb.effectiveBandwidthMbps, 2000)
        smb.channels?[1].interface = "en5"
        smb.clientLinkMbps = ["en0": 1000, "en5": 1000]
        XCTAssertEqual(smb.effectiveBandwidthMbps, 2000)
        smb.channels?[1].linkMbps = nil
        XCTAssertNil(smb.effectiveBandwidthMbps)
        smb.channels = []
        XCTAssertEqual(smb.activeChannelCount, 0)
        XCTAssertNil(smb.effectiveBandwidthMbps)
    }

    func testWiFiPresenceIsNotAWarnedCondition() {
        var r = healthyNASResult()
        NASDiagnosticsService.applyWiFiContext(to: &r)
        XCTAssertEqual(r.network.wifi.text, "Connected · Not used for SMB")
        XCTAssertFalse(r.detailedFindings.contains { $0.id.hasPrefix("wifi") })
        r.smb?.channels?[0].interface = "en1"
        r.smb?.channels?[0].linkMbps = 500
        r.network.availableEthernetMbps = 2500
        NASDiagnosticsService.applyWiFiContext(to: &r)
        XCTAssertEqual(r.network.wifi.usedForSMB, true)
        XCTAssertEqual(r.network.wifi.text, "Connected · Participating in SMB Multichannel")
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "wifi-faster-ethernet" && $0.severity == .warning })
        r.network.fasterEthernetAvailable = false
        XCTAssertFalse(r.detailedFindings.contains { $0.id == "wifi-faster-ethernet" })
        r.network.wifi.connected = false
        XCTAssertEqual(r.network.wifi.text, "Disconnected")
    }

    func testInterfaceLowerPriorityFieldsAreDefensive() {
        let text = "en5: flags=8863 mtu 1500\nmedia: autoselect (2500base-T <full-duplex>)\nstatus: active"
        XCTAssertEqual(NetworkInterfaceInspector.mtu(text), 1500)
        XCTAssertEqual(NetworkInterfaceInspector.duplex(text), "Full")
        XCTAssertEqual(NetworkInterfaceInspector.activeState(text), true)
        XCTAssertNil(NetworkInterfaceInspector.mtu("mtu unknown"))
        XCTAssertNil(NetworkInterfaceInspector.duplex("status: active"))
        XCTAssertNil(NetworkInterfaceInspector.activeState("permission denied"))
    }

    func testSessionAgeAndWakeAreInformational() throws {
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-09-07T04:00:00Z"))
        let start = try XCTUnwrap(SMBMultichannelInspector.sessionDate("2026-09-07 00:43:00", now: now, timeZone: utc))
        var r = healthyNASResult()
        r.generatedAt = now
        r.smb?.sessionStartedAt = start
        r.lastWakeAt = now.addingTimeInterval(-3600)
        XCTAssertEqual(diagnosticDuration(r.sessionAge), "3h 17m")
        XCTAssertEqual(r.sessionPredatesWake, true)
        XCTAssertEqual(r.health.state, .good)
        XCTAssertNil(SMBMultichannelInspector.sessionDate("2026-99-99 00:00:00", now: now, timeZone: utc))
        XCTAssertNil(SMBMultichannelInspector.sessionDate("2026-09-08 00:00:00", now: now, timeZone: utc))
        r.lastWakeAt = nil
        XCTAssertNil(r.sessionPredatesWake)
    }

    func testThroughputSamplingAndSignificantDrops() {
        var sampler = ThroughputSampler()
        for _ in 0..<10 { sampler.record(bytes: 10_000_000, duration: 0.1) }
        sampler.flush()
        XCTAssertEqual(sampler.samples.count, 2)
        let stable = ThroughputDiagnostic(averageMBps: 100, samples: (0..<8).map { .init(bytes: Int64(95 + $0) * 1_000_000, duration: 1) })
        XCTAssertFalse(stable.isInconsistent)
        let unstable = ThroughputDiagnostic(averageMBps: 70, samples: [100, 105, 10, 102, 8, 100, 101, 99].map { .init(bytes: Int64($0) * 1_000_000, duration: 1) })
        XCTAssertTrue(unstable.isInconsistent)
        XCTAssertEqual(unstable.significantDrops, 2)
        XCTAssertEqual(unstable.minimumMBps, 8)
        XCTAssertEqual(unstable.maximumMBps, 105)
        var r = healthyNASResult()
        r.performance?.writeSamples = unstable.samples
        XCTAssertTrue(r.detailedFindings.contains { $0.id == "write-inconsistent" && $0.severity == .warning })
        XCTAssertFalse(ThroughputDiagnostic(averageMBps: 100, samples: []).isInconsistent)
    }

    func testComparisonInterpretationRequiresMatchedTests() {
        let before = healthyNASResult()
        var after = before
        after.performance?.writeMBps = 108
        var comparison = DiagnosticComparison(kind: .reconnect, before: before, after: after)
        XCTAssertTrue(comparison.interpretations[0].contains("improved by 32%"))
        comparison.after.performance?.writeMBps = 84
        XCTAssertTrue(comparison.interpretations[0].contains("No meaningful performance change"))
        comparison.after.performance?.bytes = 1_000_000_000
        XCTAssertFalse(comparison.performanceComparable)
        XCTAssertTrue(comparison.interpretations[0].contains("No matched performance tests"))
        comparison.after.performance = nil
        XCTAssertFalse(comparison.interpretations[0].contains("No meaningful"))
    }

    func testEnhancedReportIncludesReadableSupportFields() {
        let report = DiagnosticReportBuilder.build(healthyNASResult())
        for value in ["Connection Health\nGood", "Expected Maximum: ~118 MB/s", "Test Size: 5.0 GB", "Duration: 1m 02s", "Multichannel Enabled: Yes", "Effective SMB Bandwidth: 1 Gb/s", "MTU: 1500", "Duplex: Full", "Utilisation: 95%", "Wi-Fi: Connected · Not used for SMB", "[good]"] { XCTAssertTrue(report.contains(value), value) }
        XCTAssertFalse(report.contains("5000000000"))
        XCTAssertFalse(report.contains("Multichannel: Active"))
    }

    @MainActor
    func testIPComparisonRepeatsSameSizeAndRestoresHostname() async {
        let before = healthyNASResult()
        var calls: [URL?] = []
        var collectCount = 0
        var sizes: [Int64] = []
        let ip = URL(string: "smb://10.11.1.241/Vault")!
        let outcome = await DiagnosticComparisonService.run(before: before, kind: .ipAddress, targetURL: ip,
            reconnect: { calls.append($0); return true }, collect: {
                collectCount += 1
                var r = healthyNASResult(performance: false)
                if collectCount == 1 { r.mount.server = "10.11.1.241"; r.mount.connectedUsing = "IP address" }
                return r
            }, benchmark: { _, size in sizes.append(size); return before.performance! }, status: { _ in })
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls.first!, ip)
        XCTAssertNil(calls.last!)
        XCTAssertEqual(sizes, [5_000_000_000])
        XCTAssertEqual(outcome.comparison?.originalConnectionRestored, true)
        XCTAssertEqual(outcome.current?.mount.connectedUsing, "Hostname")
        XCTAssertNil(outcome.error)
    }

    @MainActor
    func testIPComparisonRestoresAfterBenchmarkFailure() async {
        var calls = 0
        let outcome = await DiagnosticComparisonService.run(before: healthyNASResult(), kind: .ipAddress, targetURL: URL(string: "smb://10.11.1.241/Vault")!,
            reconnect: { _ in calls += 1; return true }, collect: {
                var r = healthyNASResult(performance: false)
                if calls == 1 { r.mount.server = "10.11.1.241"; r.mount.connectedUsing = "IP address" }
                return r
            }, benchmark: { _, _ in throw SharePerformanceTester.Failure.io }, status: { _ in })
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(outcome.restorationRequired)
        XCTAssertNotNil(outcome.error)
        XCTAssertNil(outcome.comparison)
    }

    @MainActor
    func testIPComparisonCancellationCannotCancelRestoration() async {
        var calls = 0
        let (events, continuation) = AsyncStream<Void>.makeStream()
        let worker = Task { @MainActor in
            await DiagnosticComparisonService.run(before: healthyNASResult(), kind: .ipAddress, targetURL: URL(string: "smb://10.11.1.241/Vault")!,
                reconnect: { _ in
                    calls += 1
                    if calls == 1 { continuation.yield(()); try? await Task.sleep(nanoseconds: 2_000_000_000) }
                    else { XCTAssertFalse(Task.isCancelled) }
                    return true
                }, collect: { healthyNASResult(performance: false) }, benchmark: { _, _ in XCTFail("Must not benchmark after cancellation"); throw CancellationError() }, status: { _ in })
        }
        for await _ in events { break }
        worker.cancel()
        continuation.finish()
        let outcome = await worker.value
        XCTAssertEqual(calls, 2)
        XCTAssertFalse(outcome.restorationRequired)
        XCTAssertEqual(outcome.error, "Comparison cancelled.")
    }

    @MainActor
    func testRestoreFailureKeepsComparisonAndRecoveryAction() async {
        var calls = 0
        let outcome = await DiagnosticComparisonService.run(before: healthyNASResult(performance: false), kind: .ipAddress, targetURL: URL(string: "smb://10.11.1.241/Vault")!,
            reconnect: { _ in calls += 1; return calls == 1 }, collect: {
                var r = healthyNASResult(performance: false)
                r.mount.server = "10.11.1.241"; r.mount.connectedUsing = "IP address"
                return r
            }, benchmark: { _, _ in XCTFail("No baseline benchmark"); throw CancellationError() }, status: { _ in })
        XCTAssertTrue(outcome.restorationRequired)
        XCTAssertEqual(outcome.comparison?.originalConnectionRestored, false)
        XCTAssertNotNil(outcome.error)
    }

    @MainActor
    func testFailedReconnectDoesNotBenchmarkOrAttemptAnotherRemount() async {
        var calls = 0
        let outcome = await DiagnosticComparisonService.run(before: healthyNASResult(), kind: .ipAddress, targetURL: URL(string: "smb://10.11.1.241/Vault")!,
            reconnect: { _ in calls += 1; return false }, collect: { XCTFail(); return healthyNASResult() }, benchmark: { _, _ in XCTFail(); throw CancellationError() }, status: { _ in })
        XCTAssertEqual(calls, 1)
        XCTAssertNil(outcome.comparison)
        XCTAssertFalse(outcome.restorationRequired)
    }
}

@MainActor
final class ShareEventLogDailyCountsTests: XCTestCase {
    func testDailyProblemCountsBucketByDayAndIgnoreNonProblems() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "daily-counts-\(UUID().uuidString)"))
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let log = ShareEventLog(defaults: defaults)
        let share = NetworkShare(displayName: "Vault", urlString: "smb://nas/Vault", mountPath: "/Volumes/Vault")

        log.record(.connectionLost, for: share)
        log.record(.mounted, for: share)

        let counts = log.dailyProblemCounts(for: share.id, days: 7, at: now, calendar: calendar)
        XCTAssertEqual(counts.count, 7)
        XCTAssertEqual(counts.last, 1)
        XCTAssertEqual(counts.dropLast().reduce(0, +), 0)
        XCTAssertEqual(log.dailyProblemCounts(for: UUID(), at: now, calendar: calendar).reduce(0, +), 0)
    }
}

@MainActor
final class ShareLatencyHistoryTests: XCTestCase {
    private func makeDefaults(_ name: String) throws -> UserDefaults {
        let suite = "OtterTests.ShareLatencyHistory.\(name)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testSamplesRollUpPerDayAndMissingDaysAreNil() throws {
        let history = ShareLatencyHistory(defaults: try makeDefaults("RollUp"))
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let shareID = UUID()

        history.record(milliseconds: 10, for: shareID, at: now, calendar: calendar)
        history.record(milliseconds: 30, for: shareID, at: now, calendar: calendar)

        let week = history.recent(for: shareID, days: 7, at: now, calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertNil(week[0])
        let today = try XCTUnwrap(week[6])
        XCTAssertEqual(today.sampleCount, 2)
        XCTAssertEqual(today.averageMilliseconds, 20, accuracy: 0.001)
        XCTAssertEqual(today.slowestMilliseconds, 30, accuracy: 0.001)
    }

    func testHistoryPersistsDropsOldDaysAndPrunesDeletedShares() throws {
        let defaults = try makeDefaults("Persist")
        let calendar = Calendar(identifier: .gregorian)
        let now = Date()
        let kept = UUID()
        let removed = UUID()

        let history = ShareLatencyHistory(defaults: defaults)
        let old = calendar.date(byAdding: .day, value: -(ShareLatencyHistory.retentionDays + 5), to: now) ?? now
        history.record(milliseconds: 5, for: kept, at: old, calendar: calendar)
        history.record(milliseconds: 8, for: kept, at: now, calendar: calendar)
        history.record(milliseconds: 9, for: removed, at: now, calendar: calendar)

        XCTAssertEqual(history.history[kept]?.count, 1, "Samples past the retention window are dropped")

        history.pruneShares(keeping: [kept])
        XCTAssertNil(history.history[removed])

        let reloaded = ShareLatencyHistory(defaults: defaults)
        XCTAssertEqual(reloaded.history[kept]?.first?.sampleCount, 1)
        XCTAssertNil(reloaded.history[removed])
    }

    func testIgnoresInvalidSamples() throws {
        let history = ShareLatencyHistory(defaults: try makeDefaults("Invalid"))
        let shareID = UUID()
        history.record(milliseconds: -1, for: shareID)
        history.record(milliseconds: .nan, for: shareID)
        XCTAssertNil(history.history[shareID])
    }

    func testTimerHealthCheckRecordsAResponseTime() async throws {
        let defaults = try makeDefaults("Monitor")
        let settings = SettingsStore(defaults: defaults, credentialStore: RecordingCredentialStore())
        let share = NetworkShare(
            displayName: "Media",
            urlString: "smb://192.0.2.10/Media",
            mountPath: "/Volumes/Media",
            connectionMode: .keepConnected
        )
        settings.addShare(share)
        let history = ShareLatencyHistory(defaults: defaults)
        let monitor = ShareMonitor(
            settings: settings,
            mountService: StubMountService(mountedURL: URL(fileURLWithPath: "/Volumes/Media", isDirectory: true)),
            mountHealthService: StubMountHealthService(result: .healthy),
            wakeOnLANService: StubWakeOnLANService(),
            networkService: StubNetworkReachability(isOnline: true, isReachable: true),
            notificationService: RecordingNotificationService(),
            eventLog: ShareEventLog(defaults: defaults),
            latencyHistory: history,
            latencyProbe: { _ in 0.4 },
            defaults: defaults
        )

        await monitor.evaluate(share, reason: .timer)

        XCTAssertEqual(history.recent(for: share.id).last??.sampleCount, 1)
        XCTAssertEqual(history.recent(for: share.id).last??.averageMilliseconds, 0.4)
    }
}


final class OnboardingFlowTests: XCTestCase {
    @MainActor
    func testAddAllContinuesAfterFailuresAndSkippedPickers() async throws {
        let saved = try ["Offline", "Skipped", "Media", "Backup"].map { try XCTUnwrap(SavedSMBShare(host: $0)) }
        let summary = await OnboardingImport.run(mounted: [], saved: saved) { entry in
            switch entry.host {
            case "Offline": throw MountServiceError.serverUnreachable
            case "Skipped": return []
            default:
                return [MountedShareSuggestion(displayName: entry.host, urlString: "smb://server/\(entry.host)",
                                               mountPath: "/Volumes/\(entry.host)")]
            }
        } adopt: { entry in
            entry.displayName == "Media" ? .failure(.init(message: "Unavailable")) : .success("Connected")
        }

        XCTAssertEqual(summary.added, 2)
        XCTAssertEqual(summary.disconnected, ["Media"])
        XCTAssertEqual(summary.skipped, ["Skipped"])
        XCTAssertTrue(summary.message.contains("Offline"))
        XCTAssertTrue(summary.message.contains("2 shares added"))
    }

    func testProgressDotsMatchOnboardingSteps() {
        XCTAssertEqual(OnboardingStep.allCases.map(\.progressIndex), [0, 1, 2])
    }

    func testAddressParsingAcceptsCommonSMBForms() throws {
        let url = try XCTUnwrap(OnboardingAddress.parse("smb://nas.local/Media"))
        XCTAssertEqual(url.host, "nas.local")
        XCTAssertEqual(url.path, "Media")
        XCTAssertNil(url.port)

        let slashes = try XCTUnwrap(OnboardingAddress.parse("//nas.local/Media"))
        XCTAssertEqual(slashes.host, "nas.local")
        XCTAssertEqual(slashes.path, "Media")

        let bare = try XCTUnwrap(OnboardingAddress.parse("  nas.local  "))
        XCTAssertEqual(bare.host, "nas.local")
        XCTAssertFalse(bare.hasSharePath)

        let withPort = try XCTUnwrap(OnboardingAddress.parse("smb://nas.local:8445/Media"))
        XCTAssertEqual(withPort.port, 8445)
    }

    func testAddressParsingRejectsInvalidInput() {
        XCTAssertNil(OnboardingAddress.parse(""))
        XCTAssertNil(OnboardingAddress.parse("   "))
        XCTAssertNil(OnboardingAddress.parse("smb://user:secret@nas.local/Media"))
        XCTAssertNil(OnboardingAddress.parse("https://nas.local/Media"))
        XCTAssertNil(OnboardingAddress.parse("smb:///Media"))
    }

    func testAddressParsingBuildsConnectionURL() throws {
        let saved = try XCTUnwrap(OnboardingAddress.parse("nas.local/Media"))
        XCTAssertEqual(saved.connectionURL?.absoluteString, "smb://nas.local/Media")
    }
}

@MainActor
final class OnboardingRenderTests: XCTestCase {
    private let size = NSSize(width: 560, height: 500)
    private func render(_ step: OnboardingStep, dark: Bool = false) -> NSBitmapImageRep {
        let appModel = AppModel(isRunningTests: true)
        let root = OnboardingView(initialStep: step)
            .environmentObject(appModel)
            .environmentObject(appModel.settings)
            .environmentObject(appModel.monitor)
            .environmentObject(appModel.discoveryService)
            .environmentObject(appModel.networkService)
            .environmentObject(appModel.loginItemService)
            .environmentObject(appModel.notificationService)

        // SwiftUI only builds and draws its content inside a window.
        let host = NSHostingView(rootView: root)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.orderFrontRegardless()
        // Let SwiftUI settle its first update before drawing.
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }

    private func isBlank(_ bitmap: NSBitmapImageRep) -> Bool {
        guard let first = bitmap.colorAt(x: 0, y: 0) else { return true }
        for x in stride(from: 0, to: bitmap.pixelsWide, by: 7) {
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 7) where bitmap.colorAt(x: x, y: y) != first {
                return false
            }
        }
        return true
    }

    func testEveryStepRendersContentInLightAndDark() {
        for step in OnboardingStep.allCases {
            for dark in [false, true] {
                XCTAssertFalse(isBlank(render(step, dark: dark)), "\(step) dark=\(dark) rendered blank")
            }
        }
    }

    func testBackgroundFollowsAppearance() throws {
        let light = try XCTUnwrap(render(.welcome, dark: false).colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB))
        let dark = try XCTUnwrap(render(.welcome, dark: true).colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(light.brightnessComponent, 0.8)
        XCTAssertLessThan(dark.brightnessComponent, 0.3)
    }
}


final class WebUIDiscoveryTests: XCTestCase {
    func testPrefersHTTPSRegardlessOfResponseOrder() async {
        let discovery = WebUIDiscoveryService(
            resolver: WebUIStubHostResolver(addresses: ["192.0.2.10"]),
            probe: StubWebUIProbe(available: ["https://192.0.2.10:5001/", "http://192.0.2.10/"])
        )
        let url = await discovery.discover(host: "nas.local")
        XCTAssertEqual(url?.absoluteString, "https://192.0.2.10:5001/")
    }

    func testFindsHTTPOnALiteralIPWithoutDNS() async {
        let discovery = WebUIDiscoveryService(
            resolver: WebUIStubHostResolver(addresses: []),
            probe: StubWebUIProbe(available: ["http://192.0.2.10:8080/"])
        )
        let url = await discovery.discover(host: "192.0.2.10")
        XCTAssertEqual(url?.absoluteString, "http://192.0.2.10:8080/")
    }

    func testChecksAlternateAddressWhenFirstHasNoWebUI() async {
        let discovery = WebUIDiscoveryService(
            resolver: WebUIStubHostResolver(addresses: ["192.0.2.10", "192.0.2.11"]),
            probe: StubWebUIProbe(available: ["https://192.0.2.11/"])
        )
        let url = await discovery.discover(host: "nas.local")
        XCTAssertEqual(url?.absoluteString, "https://192.0.2.11/")
    }

    func testUnresolvedOrNonWebServersHaveNoButtonURL() async {
        let discovery = WebUIDiscoveryService(
            resolver: WebUIStubHostResolver(addresses: []), probe: StubWebUIProbe(available: [])
        )
        let unresolved = await discovery.discover(host: "missing.local")
        let noWebUI = await discovery.discover(host: "192.0.2.10")
        XCTAssertNil(unresolved)
        XCTAssertNil(noWebUI)
    }

    func testIPv6URLsAndInputValidation() {
        XCTAssertEqual(WebUIDiscoveryService.candidates(for: "[2001:db8::1]").first?.absoluteString,
                       "https://[2001:db8::1]/")
        XCTAssertTrue(WebUIDiscoveryService.candidates(for: "nas.local/path").isEmpty)
    }

    func testCancelledDiscoveryDoesNotPublishAURL() async {
        let task = Task {
            await WebUIDiscoveryService(
                resolver: WebUIStubHostResolver(addresses: []),
                probe: StubWebUIProbe(available: ["https://192.0.2.10/"])
            ).discover(host: "192.0.2.10")
        }
        task.cancel()
        let url = await task.value
        XCTAssertNil(url)
    }

    func testProbeRecognizesHTTPResponsesIncludingLoginAndRedirects() async {
        for status in [200, 301, 401, 403, 404, 405, 503] {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [WebUIProbeURLProtocol.self]
            let responds = await WebUIHTTPProbe().responds(
                at: URL(string: "http://127.0.0.1/\(status)")!, configuration: configuration
            )
            XCTAssertTrue(responds, "HTTP \(status) establishes a web endpoint")
        }
    }

    func testProbeRecognizesSelfSignedHTTPSButRejectsConnectionFailures() async {
        for (path, expected) in [("certificate", true), ("refused", false)] {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [WebUIProbeURLProtocol.self]
            let responds = await WebUIHTTPProbe().responds(
                at: URL(string: "https://127.0.0.1/\(path)")!, configuration: configuration
            )
            XCTAssertEqual(responds, expected)
        }
    }
}

private struct StubWebUIProbe: WebUIProbing {
    let available: Set<String>

    func responds(at url: URL) async -> Bool {
        // HTTP can win the race, but must not override a detected HTTPS URL.
        if url.scheme == "https" { try? await Task.sleep(for: .milliseconds(10)) }
        return available.contains(url.absoluteString)
    }
}

private final class WebUIProbeURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        if let status = Int(url.lastPathComponent) {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        } else {
            let code: URLError.Code = url.lastPathComponent == "certificate"
                ? .serverCertificateUntrusted : .cannotConnectToHost
            client?.urlProtocol(self, didFailWithError: URLError(code))
        }
    }
    override func stopLoading() {}
}

private struct WebUIStubHostResolver: HostResolving {
    let addresses: [String]
    func resolveIPAddresses(for hostname: String) async -> [String] { addresses }
}


final class ActivityEventRunTests: XCTestCase {
    private let repo = UUID()
    private let vault = UUID()
    private let other = UUID()
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    private var servers: [UUID: String] { [repo: "nas", vault: "nas", other: "other-nas"] }

    private func event(_ share: UUID, _ kind: ShareEventKind = .mounted,
                       secondsAgo: TimeInterval = 0, detail: String? = nil) -> ShareEvent {
        ShareEvent(id: UUID(), shareID: share, date: date.addingTimeInterval(-secondsAgo),
                   kind: kind, detail: detail)
    }

    func testMatchingEventsForRepoAndVaultBecomeOneServerEntry() {
        let events = [event(repo), event(vault, secondsAgo: 2)]
        let runs = ActivityEventRun.runs(from: events, serverIdentities: servers)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].events, events)
        XCTAssertEqual(runs[0].id, events[0].id)
    }

    func testInterleavedEventsFromOtherSharesDoNotPreventGrouping() {
        let events = [event(repo), event(other, .connectionLost, secondsAgo: 1),
                      event(vault, secondsAgo: 2)]
        let runs = ActivityEventRun.runs(from: events, serverIdentities: servers)
        XCTAssertEqual(runs.map { $0.events.count }, [2, 1])
        XCTAssertEqual(runs[0].events.map(\.shareID), [repo, vault])
    }

    func testDifferentServersRemainSeparate() {
        let runs = ActivityEventRun.runs(from: [event(repo), event(other)], serverIdentities: servers)
        XCTAssertEqual(runs.count, 2)
    }

    func testDifferentEventKindsAndDetailsRemainSeparate() {
        let events = [event(repo), event(vault, .disconnected, secondsAgo: 1),
                      event(vault, secondsAgo: 2, detail: "Different reason")]
        XCTAssertEqual(ActivityEventRun.runs(from: events, serverIdentities: servers).count, 3)
    }

    func testSeparateIncidentsOutsideTheBurstRemainSeparate() {
        let events = [event(repo), event(vault, secondsAgo: 31)]
        XCTAssertEqual(ActivityEventRun.runs(from: events, serverIdentities: servers).count, 2)
    }

    func testBurstWindowDoesNotGrowWithEachAdditionalShare() {
        let third = UUID()
        var identities = servers
        identities[third] = "nas"
        let events = [event(repo), event(vault, secondsAgo: 20), event(third, secondsAgo: 40)]
        let runs = ActivityEventRun.runs(from: events, serverIdentities: identities)
        XCTAssertEqual(runs.map { $0.events.count }, [2, 1])
    }

    func testRepeatedAttemptsOnOneShareRemainSeparateInServerLog() {
        let events = [event(repo), event(repo, secondsAgo: 2), event(vault, secondsAgo: 3)]
        let runs = ActivityEventRun.runs(from: events, serverIdentities: servers)
        XCTAssertEqual(runs.map { $0.events.count }, [1, 2])
    }

    func testInterveningTransitionPreventsMergingDifferentAttempts() {
        let events = [event(repo), event(vault, .disconnected, secondsAgo: 1),
                      event(vault, secondsAgo: 2)]
        XCTAssertEqual(ActivityEventRun.runs(from: events, serverIdentities: servers).count, 3)
    }

    func testMatchingErrorsGroupWhileRetainingEverySharesDetails() {
        let events = [event(repo, .mountFailed, detail: "Server unavailable"),
                      event(vault, .mountFailed, secondsAgo: 2, detail: "Server unavailable")]
        let runs = ActivityEventRun.runs(from: events, serverIdentities: servers)
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(runs[0].events, events)
    }

    func testUnknownServerIdentitiesDoNotMerge() {
        let events = [event(repo), event(vault)]
        XCTAssertEqual(ActivityEventRun.runs(from: events, serverIdentities: [:]).count, 2)
    }

    func testShareAndGlobalLogsRetainPerShareRunsAndIndividualErrors() {
        let events = [event(repo), event(repo, secondsAgo: 2), event(vault, secondsAgo: 3),
                      event(repo, .mountFailed, secondsAgo: 4),
                      event(repo, .mountFailed, secondsAgo: 5)]
        let runs = ActivityEventRun.runs(from: events)
        XCTAssertEqual(runs.map { $0.events.count }, [2, 1, 1, 1])
    }
}
