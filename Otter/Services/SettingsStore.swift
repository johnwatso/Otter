import Foundation
import os

@MainActor
final class SettingsStore: ObservableObject {
    @Published var shares: [NetworkShare] {
        didSet { saveShares() }
    }

    @Published var preferences: AppPreferences {
        didSet {
            savePreferences()
        }
    }

    @Published private(set) var managedShareIDs: Set<NetworkShare.ID>
    @Published private(set) var hasManagedMonitoringSettings: Bool

    private enum Keys {
        static let shares = "configuredShares"
        static let preferences = "preferences"
        static let managedShareIDs = "managedShareIDs"
    }

    private let defaults: UserDefaults
    private let credentialStore: any CredentialStoring
    private let managedShareTemplates: [NetworkShare.ID: NetworkShare]
    private let managedMonitoring: PortableMonitoringConfiguration?
    private var unmanagedMonitoring: PortableMonitoringConfiguration
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        defaults: UserDefaults = .standard,
        credentialStore: any CredentialStoring = KeychainCredentialStore(),
        managedConfigurationProvider: (any ManagedConfigurationProviding)? = nil
    ) {
        self.defaults = defaults
        self.credentialStore = credentialStore
        var loadedShares = Self.load([NetworkShare].self, from: defaults, key: Keys.shares) ?? []
        let verifiedFallbackHosts = Set(
            loadedShares
                .filter(\.cachedIPAddressesAreSessionVerified)
                .flatMap(\.cachedIPAddresses)
                .map { $0.lowercased() }
        )
        let unverifiedFallbackHosts = Set(
            loadedShares
                .filter { !$0.cachedIPAddressesAreSessionVerified }
                .flatMap(\.cachedIPAddresses)
        )
        let discardedUnverifiedFallbacks = !unverifiedFallbackHosts.isEmpty
        if discardedUnverifiedFallbacks {
            for index in loadedShares.indices where !loadedShares[index].cachedIPAddressesAreSessionVerified {
                loadedShares[index].cachedIPAddresses = []
                loadedShares[index].ipAddressChangeObservations = []
            }
            for host in unverifiedFallbackHosts where !verifiedFallbackHosts.contains(host.lowercased()) {
                credentialStore.removeFallbackCredentials(for: host)
            }
        }
        let previouslyManagedShareIDs = Set(
            (defaults.stringArray(forKey: Keys.managedShareIDs) ?? []).compactMap(UUID.init(uuidString:))
        )
        let managedConfiguration: ManagedConfigurationPayload?
        if let managedConfigurationProvider {
            managedConfiguration = managedConfigurationProvider.load()
        } else {
            managedConfiguration = ManagedConfigurationService(preferences: defaults).load()
        }
        let configuredManagedShares = managedConfiguration?.shares.map { $0.makeNetworkShare() } ?? []
        let managedTemplates = Dictionary(uniqueKeysWithValues: configuredManagedShares.map { ($0.id, $0) })
        self.managedShareTemplates = managedTemplates
        self.managedShareIDs = Set(managedTemplates.keys)
        self.managedMonitoring = managedConfiguration?.monitoring
        self.hasManagedMonitoringSettings = managedConfiguration?.monitoring != nil

        let managedShares = configuredManagedShares.map { managedShare in
            guard let storedRuntime = loadedShares.first(where: { $0.id == managedShare.id }) else {
                return managedShare
            }
            return Self.enforceManagedConfiguration(managedShare, preservingRuntimeFrom: storedRuntime)
        }
        let managedAddresses = Set(configuredManagedShares.map {
            Self.normalizedShareAddress($0.urlString)
        })
        var combinedShares = loadedShares.filter {
            managedTemplates[$0.id] == nil
                && !previouslyManagedShareIDs.contains($0.id)
                && !managedAddresses.contains(Self.normalizedShareAddress($0.urlString))
        }
        combinedShares.append(contentsOf: managedShares)
        self.shares = combinedShares

        var loadedPreferences = Self.load(AppPreferences.self, from: defaults, key: Keys.preferences) ?? AppPreferences()
        self.unmanagedMonitoring = PortableMonitoringConfiguration(
            fallbackCheckInterval: loadedPreferences.fallbackCheckInterval,
            recoverUnresponsiveMounts: loadedPreferences.recoverUnresponsiveMounts
        )
        if let managedMonitoring = managedConfiguration?.monitoring {
            loadedPreferences.fallbackCheckInterval = managedMonitoring.fallbackCheckInterval
            loadedPreferences.recoverUnresponsiveMounts = managedMonitoring.recoverUnresponsiveMounts
        }
        loadedPreferences.normalize()
        if !combinedShares.isEmpty {
            // Existing installations should not be sent through the first-run
            // assistant when this preference is introduced.
            loadedPreferences.hasCompletedOnboarding = true
        }
        self.preferences = loadedPreferences
        defaults.set(managedShareIDs.map(\.uuidString), forKey: Keys.managedShareIDs)
        if discardedUnverifiedFallbacks {
            saveShares()
        }
    }

    func share(id: NetworkShare.ID) -> NetworkShare? {
        shares.first { $0.id == id }
    }

    func hasCredentials(for host: String) -> Bool {
        credentialStore.hasCredentials(forAnyAliasOf: host)
    }

    func portableCredentials() -> [PortableCredential] {
        shares.compactMap { share in
            guard share.connectionProtocol == .smb,
                  let host = share.host,
                  let savedHost = credentialStore.savedCredentialHost(matching: host)
            else { return nil }
            return credentialStore.exportCredential(for: savedHost)
        }
    }

    @discardableResult
    func importPortableCredentials(_ credentials: [PortableCredential]) -> Int {
        credentials.reduce(into: 0) { imported, credential in
            if credentialStore.importCredential(credential) { imported += 1 }
        }
    }

    func isManagedShare(id: NetworkShare.ID) -> Bool {
        managedShareIDs.contains(id)
    }

    @discardableResult
    func recordSessionVerifiedIPAddress(
        _ address: String,
        for shareID: NetworkShare.ID,
        observedAt date: Date = Date()
    ) -> CachedIPAddressUpdate {
        recordSessionVerifiedIPAddresses([address], for: shareID, observedAt: date)
    }

    @discardableResult
    func recordSessionVerifiedIPAddresses(
        _ addresses: [String],
        for shareID: NetworkShare.ID,
        observedAt date: Date = Date()
    ) -> CachedIPAddressUpdate {
        guard let index = shares.firstIndex(where: { $0.id == shareID }) else {
            return .ignored
        }

        let validAddresses = addresses.filter(NetworkShare.isIPAddress)
        guard !validAddresses.isEmpty else { return .ignored }

        let previousCachedIPAddresses = Set(shares[index].cachedIPAddresses)
        var updatedShare = shares[index]
        let result = updatedShare.recordSessionVerifiedIPAddresses(validAddresses, observedAt: date)

        if result != .ignored,
           (updatedShare.cachedIPAddresses != shares[index].cachedIPAddresses
            || updatedShare.cachedIPAddressesAreSessionVerified
                != shares[index].cachedIPAddressesAreSessionVerified) {
            // Session endpoints are runtime observations, not user edits, so
            // do not change the configuration's updatedAt timestamp.
            shares[index] = updatedShare
            removeFallbackCredentialsIfUnused(
                previousCachedIPAddresses,
                replacingWith: Set(updatedShare.cachedIPAddresses)
            )
        }
        return result
    }

    // An observed path can differ from the profile's initial path when
    // another volume already occupies it. Keep the managed template intact.
    func recordMountPath(_ path: String, for id: NetworkShare.ID) {
        guard let index = shares.firstIndex(where: { $0.id == id }),
              shares[index].mountPath != path else { return }
        shares[index].mountPath = path
    }

    func addShare(_ share: NetworkShare) {
        guard !isManagedShare(id: share.id) else { return }
        shares.append(share)
    }

    func updateShare(_ share: NetworkShare) {
        guard !isManagedShare(id: share.id) else { return }
        guard let index = shares.firstIndex(where: { $0.id == share.id }) else {
            addShare(share)
            return
        }

        let previousCachedIPAddresses = Set(shares[index].cachedIPAddresses)
        var updated = share
        if !Self.hostsMatch(shares[index].host, updated.host) {
            updated.cachedIPAddresses = []
            updated.cachedIPAddressesAreSessionVerified = false
            updated.ipAddressChangeObservations = []
        } else {
            updated.cachedIPAddressesAreSessionVerified = shares[index].cachedIPAddressesAreSessionVerified
                && Set(updated.cachedIPAddresses) == Set(shares[index].cachedIPAddresses)
        }
        updated.updatedAt = Date()
        shares[index] = updated
        removeFallbackCredentialsIfUnused(previousCachedIPAddresses, replacingWith: Set(updated.cachedIPAddresses))
    }

    func updateShare(id: NetworkShare.ID, _ update: (inout NetworkShare) -> Void) {
        guard let index = shares.firstIndex(where: { $0.id == id }) else { return }
        var share = shares[index]
        let previousCachedIPAddresses = Set(share.cachedIPAddresses)
        let previousHost = share.host
        update(&share)
        if !Self.hostsMatch(previousHost, share.host) {
            share.cachedIPAddresses = []
            share.cachedIPAddressesAreSessionVerified = false
            share.ipAddressChangeObservations = []
        }
        share.updatedAt = Date()
        if let managedTemplate = managedShareTemplates[id] {
            share = Self.enforceManagedConfiguration(managedTemplate, preservingRuntimeFrom: share)
            share.mountPath = shares[index].mountPath
        }
        shares[index] = share
        removeFallbackCredentialsIfUnused(previousCachedIPAddresses, replacingWith: Set(share.cachedIPAddresses))
    }

    func removeShare(id: NetworkShare.ID) {
        guard !isManagedShare(id: id) else { return }
        let cachedIPAddresses = Set(shares.first(where: { $0.id == id })?.cachedIPAddresses ?? [])
        shares.removeAll { $0.id == id }
        removeFallbackCredentialsIfUnused(cachedIPAddresses, replacingWith: [])
    }

    func isDuplicateShare(urlString: String, excluding shareID: NetworkShare.ID? = nil) -> Bool {
        var value = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("//") {
            value = "smb:\(value)"
        } else if !value.contains("://") {
            value = "smb://\(value)"
        }

        guard var components = URLComponents(string: value),
              NetworkShareProtocol(urlScheme: components.scheme) != nil,
              let host = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty
        else {
            return false
        }

        components.host = host
        guard let candidateURL = components.string else { return false }
        let normalizedURL = Self.normalizedShareAddress(candidateURL)

        return shares.contains { share in
            share.id != shareID
                && Self.normalizedShareAddress(share.urlString) == normalizedURL
        }
    }

    var isGloballyPaused: Bool {
        preferences.pauseState.isActive()
    }

    func effectivePauseState(for share: NetworkShare, at date: Date = Date()) -> PauseState? {
        // Pauses control unattended mounting. A Manual share can still be
        // mounted or disconnected on demand and must not present as paused.
        guard share.connectsAutomatically else { return nil }

        if preferences.pauseState.isActive(at: date) {
            return preferences.pauseState
        }
        if share.pauseState.isActive(at: date) {
            return share.pauseState
        }
        return nil
    }

    func pauseAll(until resumeAt: Date?) {
        updatePreferences { preferences in
            preferences.pauseState = .paused(until: resumeAt)
        }
    }

    func resumeAll(clearSharePauses: Bool = false) {
        updatePreferences { preferences in
            preferences.pauseState = .inactive
        }

        guard clearSharePauses else { return }
        shares = shares.map { share in
            var updated = share
            updated.pauseState = .inactive
            updated.updatedAt = Date()
            return updated
        }
    }

    func pauseShare(id: NetworkShare.ID, until resumeAt: Date?) {
        updateShare(id: id) { share in
            share.pauseState = .paused(until: resumeAt)
        }
    }

    func resumeShare(id: NetworkShare.ID) {
        updateShare(id: id) { share in
            share.pauseState = .inactive
        }
    }

    @discardableResult
    func clearExpiredPauses(at date: Date = Date()) -> Bool {
        var changed = false

        if preferences.pauseState.isPaused && !preferences.pauseState.isActive(at: date) {
            var updatedPreferences = preferences
            updatedPreferences.pauseState = .inactive
            preferences = updatedPreferences
            changed = true
        }

        let updatedShares = shares.map { share in
            guard share.pauseState.isPaused, !share.pauseState.isActive(at: date) else { return share }
            var updated = share
            updated.pauseState = .inactive
            updated.updatedAt = date
            changed = true
            return updated
        }
        if changed && updatedShares != shares {
            shares = updatedShares
        }

        return changed
    }

    func nextPauseResumeDate(after date: Date = Date()) -> Date? {
        let pauseStates = [preferences.pauseState] + shares.map(\.pauseState)
        return pauseStates.compactMap { pauseState in
            pauseState.isActive(at: date) ? pauseState.resumeAt : nil
        }.min()
    }

    func completeOnboarding() {
        updatePreferences { preferences in
            preferences.hasCompletedOnboarding = true
        }
    }

    func configurationArchive() -> OtterConfigurationArchive {
        let configured = shares.map { managedShareTemplates[$0.id] ?? $0 }
        return ConfigurationTransferService.archive(shares: configured, preferences: preferences)
    }

    @discardableResult
    func importConfiguration(
        _ archive: OtterConfigurationArchive,
        strategy: ConfigurationImportStrategy
    ) -> ConfigurationImportResult {
        let incoming = archive.shares

        let result: ConfigurationImportResult
        switch strategy {
        case .replace:
            let retainedManagedShares = shares.filter { isManagedShare(id: $0.id) }
            let userShares = shares.filter { !isManagedShare(id: $0.id) }
            let previousCount = userShares.count
            let previousFallbackHosts = Set(userShares.flatMap(\.cachedIPAddresses))
            for host in previousFallbackHosts {
                credentialStore.removeFallbackCredentials(for: host)
            }

            var usedIDs = Set<UUID>()
            let importedShares = incoming.compactMap { configuration -> NetworkShare? in
                let matchesManagedAddress = retainedManagedShares.contains {
                    Self.normalizedShareAddress($0.urlString) == Self.normalizedShareAddress(configuration.urlString)
                }
                guard !matchesManagedAddress else { return nil }

                let requestedID = managedShareIDs.contains(configuration.id) ? UUID() : configuration.id
                let id = usedIDs.insert(requestedID).inserted ? requestedID : UUID()
                return configuration.makeNetworkShare(id: id)
            }
            shares = retainedManagedShares + importedShares
            result = ConfigurationImportResult(
                added: importedShares.count,
                updated: 0,
                removed: previousCount
            )

        case .merge:
            var mergedShares = shares
            var added = 0
            var updated = 0

            for configuration in incoming {
                if let existingIndex = mergedShares.firstIndex(where: {
                    Self.normalizedShareAddress($0.urlString) == Self.normalizedShareAddress(configuration.urlString)
                }) {
                    let existing = mergedShares[existingIndex]
                    guard !isManagedShare(id: existing.id) else { continue }
                    var replacement = configuration.makeNetworkShare(id: existing.id)
                    replacement.cachedIPAddresses = existing.cachedIPAddresses
                    replacement.cachedIPAddressesAreSessionVerified = existing.cachedIPAddressesAreSessionVerified
                    replacement.ipAddressChangeObservations = existing.ipAddressChangeObservations
                    replacement.pauseState = existing.pauseState
                    replacement.createdAt = existing.createdAt
                    replacement.updatedAt = Date()
                    mergedShares[existingIndex] = replacement
                    updated += 1
                } else {
                    let id = mergedShares.contains(where: { $0.id == configuration.id })
                        || managedShareIDs.contains(configuration.id)
                        ? UUID()
                        : configuration.id
                    mergedShares.append(configuration.makeNetworkShare(id: id))
                    added += 1
                }
            }

            shares = mergedShares
            result = ConfigurationImportResult(added: added, updated: updated, removed: 0)
        }

        updatePreferences { preferences in
            preferences.fallbackCheckInterval = archive.monitoring.fallbackCheckInterval
            preferences.recoverUnresponsiveMounts = archive.monitoring.recoverUnresponsiveMounts
        }
        return result
    }

    /// The name the user gave this share's server, if any.
    func customServerName(for share: NetworkShare) -> String? {
        share.serverIdentity.flatMap { preferences.serverNames[$0] }
    }

    /// Names every share on this share's server. A nil or blank name removes it.
    func setCustomServerName(_ name: String?, for share: NetworkShare) {
        guard let identity = share.serverIdentity else { return }
        updatePreferences { preferences in
            preferences.serverNames[identity] = name
        }
    }

    /// The SF Symbol the user chose for this share's server, if any.
    func serverIcon(for share: NetworkShare) -> String? {
        share.serverIdentity.flatMap { preferences.serverIcons[$0] }
    }

    /// Sets the icon for every share on this share's server. Nil restores the default.
    func setServerIcon(_ symbol: String?, for share: NetworkShare) {
        guard let identity = share.serverIdentity else { return }
        updatePreferences { preferences in
            preferences.serverIcons[identity] = symbol
        }
    }

    /// The SF Symbol the user chose for this share, if any.
    func shareIcon(for share: NetworkShare) -> String? {
        preferences.shareIcons[share.id.uuidString]
    }

    /// Nil restores the default share icon.
    func setShareIcon(_ symbol: String?, for share: NetworkShare) {
        updatePreferences { preferences in
            preferences.shareIcons[share.id.uuidString] = symbol
        }
    }

    func updatePreferences(_ update: (inout AppPreferences) -> Void) {
        var updated = preferences
        update(&updated)
        if let managedMonitoring {
            updated.fallbackCheckInterval = managedMonitoring.fallbackCheckInterval
            updated.recoverUnresponsiveMounts = managedMonitoring.recoverUnresponsiveMounts
        } else {
            unmanagedMonitoring = PortableMonitoringConfiguration(
                fallbackCheckInterval: updated.fallbackCheckInterval,
                recoverUnresponsiveMounts: updated.recoverUnresponsiveMounts
            )
        }
        updated.normalize()
        preferences = updated
    }

    private static func enforceManagedConfiguration(
        _ managed: NetworkShare,
        preservingRuntimeFrom runtime: NetworkShare
    ) -> NetworkShare {
        var result = managed
        result.pauseState = runtime.pauseState
        result.cachedIPAddresses = runtime.cachedIPAddresses
        result.cachedIPAddressesAreSessionVerified = runtime.cachedIPAddressesAreSessionVerified
        result.ipAddressChangeObservations = runtime.ipAddressChangeObservations
        result.createdAt = runtime.createdAt
        result.updatedAt = runtime.updatedAt
        return result
    }

    private func saveShares() {
        save(shares, key: Keys.shares)
        defaults.set(managedShareIDs.map(\.uuidString), forKey: Keys.managedShareIDs)
    }

    private static func normalizedShareAddress(_ value: String) -> String {
        guard var components = URLComponents(string: value) else {
            return value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        components.scheme = components.scheme?.lowercased()
        components.host = components.host?.lowercased()
        let defaultPort: Int?
        switch components.scheme?.lowercased() {
        case "smb": defaultPort = 445
        case "nfs": defaultPort = 2049
        case "https", "webdavs": defaultPort = 443
        case "http", "webdav": defaultPort = 80
        default: defaultPort = nil
        }
        if components.port == defaultPort {
            components.port = nil
        }
        components.path = "/" + components.path
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return components.string?.lowercased() ?? value.lowercased()
    }

    private static func hostsMatch(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.localizedCaseInsensitiveCompare(rhs) == .orderedSame
    }

    private func savePreferences() {
        var persistedPreferences = preferences
        if managedMonitoring != nil {
            persistedPreferences.fallbackCheckInterval = unmanagedMonitoring.fallbackCheckInterval
            persistedPreferences.recoverUnresponsiveMounts = unmanagedMonitoring.recoverUnresponsiveMounts
        }
        save(persistedPreferences, key: Keys.preferences)
    }

    private func removeFallbackCredentialsIfUnused(
        _ previousHosts: Set<String>,
        replacingWith newHosts: Set<String>
    ) {
        for previousHost in previousHosts where !newHosts.contains(previousHost) {
            guard !shares.contains(where: { share in
                share.orderedSessionVerifiedIPAddresses.contains {
                    $0.localizedCaseInsensitiveCompare(previousHost) == .orderedSame
                }
            }) else { continue }
            credentialStore.removeFallbackCredentials(for: previousHost)
        }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        do {
            defaults.set(try encoder.encode(value), forKey: key)
        } catch {
            assertionFailure("Unable to save \(key): \(error.localizedDescription)")
        }
    }

    private static let logger = Logger(subsystem: "io.github.johnwatso.Otter", category: "SettingsStore")

    private static func load<T: Decodable>(_ type: T.Type, from defaults: UserDefaults, key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }

        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            // Keep the unreadable payload so it isn't destroyed by the next save.
            logger.error("Couldn't decode \(key, privacy: .public): \(error.localizedDescription, privacy: .public)")
            defaults.set(data, forKey: "\(key).corrupted")
            return nil
        }
    }
}
