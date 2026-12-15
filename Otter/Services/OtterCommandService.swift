import Foundation

/// Local automation bridge used by the bundled `otterctl` command. It uses
/// macOS distributed notifications rather than a network listener, so Otter
/// never opens a port merely to support shell automation.
@MainActor
final class OtterCommandService {
    static let requestNotification = Notification.Name("io.github.johnwatso.Otter.command")
    static let responsePrefix = "io.github.johnwatso.Otter.command-response."

    private let appModel: AppModel
    private var observer: NSObjectProtocol?
    private var completedResponses: [String: String] = [:]
    private var inFlightRequestIDs = Set<String>()

    private enum ShareSelection {
        case matches([NetworkShare])
        case error(String)
    }

    init(appModel: AppModel) {
        self.appModel = appModel
    }

    func start() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Self.requestNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            // Pull out plain strings here: a Notification is not Sendable.
            let info = notification.userInfo
            let requestID = info?["requestID"] as? String
            let command = info?["command"] as? String
            let shareName = info?["share"] as? String
            let outputPath = info?["outputPath"] as? String
            Task { @MainActor in
                self?.handle(requestID: requestID, command: command, shareName: shareName, outputPath: outputPath)
            }
        }
    }

    // The service lives for the whole run, so there is no teardown to do: a
    // main-actor property cannot be read from a nonisolated deinit.

    private func handle(requestID: String?, command: String?, shareName: String?, outputPath: String?) {
        guard let requestID, let command, !requestID.isEmpty else { return }

        if let response = completedResponses[requestID] {
            respond(to: requestID, message: response)
            return
        }

        guard inFlightRequestIDs.insert(requestID).inserted else { return }

        Task { @MainActor in
            let response = await execute(command: command, shareName: shareName, outputPath: outputPath)
            inFlightRequestIDs.remove(requestID)
            completedResponses[requestID] = response
            if completedResponses.count > 100 {
                completedResponses.removeAll(keepingCapacity: true)
            }
            respond(to: requestID, message: response)
        }
    }

    private func execute(command: String, shareName: String?, outputPath: String?) async -> String {
        let shares: [NetworkShare]
        let shareName = shareName?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch matchingShares(named: shareName) {
        case let .matches(matches):
            shares = matches
        case let .error(message):
            return "error: \(message)"
        }

        switch command {
        case "status":
            return statusText(for: shares)
        case "mount", "disconnect":
            let results: [ShareOperationResult]
            if let shareName, !shareName.isEmpty, let share = shares.first {
                let result = command == "mount"
                    ? await appModel.monitor.mount(share)
                    : await appModel.monitor.disconnect(share)
                results = [result]
            } else {
                results = command == "mount"
                    ? await appModel.monitor.mountAll()
                    : await appModel.monitor.disconnectAll()
            }
            return Self.operationResponse(results)
        case "pause":
            if shareName == nil || shareName?.isEmpty == true {
                await appModel.monitor.pauseAll(until: nil)
                return "Paused automatic mounting for all shares."
            }
            for share in shares {
                await appModel.monitor.pause(share, until: nil)
            }
            return "Paused automatic mounting for \(shares.map(\.displayName).joined(separator: ", "))."
        case "resume":
            if shareName == nil || shareName?.isEmpty == true {
                await appModel.monitor.resumeAll()
                return "Resumed automatic mounting for all shares."
            }
            for share in shares {
                await appModel.monitor.resume(share)
            }
            return "Resumed automatic mounting for \(shares.map(\.displayName).joined(separator: ", "))."
        case "export-diagnostics":
            return exportDiagnostics(to: outputPath)
        default:
            return "error: Unsupported command “\(command)”."
        }
    }

    static func operationResponse(_ results: [ShareOperationResult]) -> String {
        guard !results.isEmpty else { return "error: No shares configured." }
        var failed = false
        let lines = results.map { result in
            switch result {
            case let .success(message): return message
            case let .failure(error):
                failed = true
                return error.message
            }
        }
        return (failed ? "error: " : "") + lines.joined(separator: "\n")
    }

    private func matchingShares(named name: String?) -> ShareSelection {
        guard let name, !name.isEmpty else {
            return .matches(appModel.settings.shares)
        }

        let matches = appModel.settings.shares.filter { share in
            share.displayName.localizedCaseInsensitiveCompare(name) == .orderedSame
                || share.id.uuidString.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        guard !matches.isEmpty else {
            return .error("No share named “\(name)” is configured.")
        }
        guard matches.count == 1 else {
            return .error("More than one share is named “\(name)”; use its UUID from `otterctl status`.")
        }
        return .matches(matches)
    }

    private func statusText(for shares: [NetworkShare]) -> String {
        if shares.isEmpty {
            return "No shares configured."
        }

        return shares.map { share in
            "\(share.displayName)\t\(appModel.monitor.status(for: share).label)\t\(share.id.uuidString)"
        }
        .joined(separator: "\n")
    }

    static func diagnosticDestination(_ path: String?) -> URL {
        guard let path, !path.isEmpty else { return SupportDiagnosticsExporter.defaultFileURL() }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    private func exportDiagnostics(to outputPath: String?) -> String {
        let url = Self.diagnosticDestination(outputPath)

        do {
            let data = SupportDiagnosticsExporter.makeData(
                settings: appModel.settings,
                eventLog: appModel.eventLog,
                monitor: appModel.monitor,
                networkService: appModel.networkService,
                notificationService: appModel.notificationService,
                loginItemService: appModel.loginItemService
            )
            try data.write(to: url, options: .atomic)
            return "Exported redacted diagnostics to \(url.path)."
        } catch {
            return "error: Couldn't export diagnostics: \(error.localizedDescription)"
        }
    }

    private func respond(to requestID: String, message: String) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(Self.responsePrefix + requestID),
            object: requestID,
            userInfo: ["message": message],
            options: [.deliverImmediately]
        )
    }
}
