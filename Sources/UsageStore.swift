import Foundation
import ServiceManagement

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

struct ProviderState: Identifiable {
    let id: ProviderID
    var snapshot: ProviderSnapshot?
    var error: String?
    var isLoading: Bool
    var isAvailable: Bool
    var isEnabled: Bool
}

@MainActor
final class ProviderStore: ObservableObject {
    @Published private(set) var states: [ProviderState]
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var refreshMinutes: Int
    @Published private(set) var launchAtLogin: Bool
    @Published private(set) var menuBarPreview: ProviderID? = nil

    private var config: AppConfig
    private var apiKeys: [ProviderID: String] = [:]
    private var timerTask: Task<Void, Never>?

    init() {
        var config = ConfigStore.load()
        self.config = config
        self.refreshMinutes = min(120, max(1, config.refreshMinutes ?? 5))
        self.launchAtLogin = LoginItem.isEnabled

        // Z.ai key: stored config first, then common local sources.
        if let stored = config.apiKey, ConfigStore.isPlausibleKey(stored) {
            apiKeys[.zai] = ConfigStore.cleanKey(stored)
        } else if let detected = ConfigStore.detectKey() {
            apiKeys[.zai] = detected
            config.apiKey = detected
        }

        for id in ProviderID.keyedProviders where id != .zai {
            if let stored = config.apiKeys?[id.rawValue], ConfigStore.isPlausibleKey(stored) {
                apiKeys[id] = ConfigStore.cleanKey(stored)
            }
        }

        var availability: [ProviderID: Bool] = [:]
        for id in ProviderID.allCases {
            availability[id] = id.usesAPIKey
                ? (apiKeys[id] != nil)
                : ProviderAvailability.hasCredentials(id)
        }

        var enabled = config.providerEnabled ?? [:]
        for id in ProviderID.allCases where enabled[id.rawValue] == nil {
            enabled[id.rawValue] = availability[id] ?? false
        }
        config.providerEnabled = enabled

        var preview = config.menuBarProvider.flatMap(ProviderID.init(rawValue:))
        if let id = preview, enabled[id.rawValue] != true {
            preview = nil
            config.menuBarProvider = nil
        }

        self.states = ProviderID.allCases.map { id in
            ProviderState(
                id: id,
                snapshot: nil,
                error: nil,
                isLoading: false,
                isAvailable: availability[id] ?? false,
                isEnabled: enabled[id.rawValue] ?? false
            )
        }
        self.menuBarPreview = preview
        ConfigStore.save(config)
        self.config = config

        if states.contains(where: \.isEnabled) {
            Task { await refresh() }
        }
        scheduleTimer()
    }

    deinit {
        timerTask?.cancel()
    }

    // MARK: - Computed

    var visibleStates: [ProviderState] {
        states
            .filter { $0.isEnabled && ($0.isAvailable || $0.snapshot != nil || $0.error != nil) }
            .sorted { lhs, rhs in
                // Z.ai is the original provider and stays pinned to the top.
                if lhs.id == .zai || rhs.id == .zai {
                    if lhs.id == rhs.id { return false }
                    return lhs.id == .zai
                }
                let left = lhs.snapshot?.maxPercent ?? -1
                let right = rhs.snapshot?.maxPercent ?? -1
                if left == right { return lhs.id.order < rhs.id.order }
                return left > right
            }
    }

    var previewChoices: [ProviderState] {
        states
            .filter(\.isEnabled)
            .sorted { lhs, rhs in
                if lhs.id == .zai || rhs.id == .zai {
                    if lhs.id == rhs.id { return false }
                    return lhs.id == .zai
                }
                return lhs.id.order < rhs.id.order
            }
    }

    var worst: (provider: ProviderState, window: UsageWindow)? {
        var result: (ProviderState, UsageWindow)?
        for state in states where state.isEnabled {
            guard let snapshot = state.snapshot,
                  let window = snapshot.windows
                    .filter({ $0.countsTowardHeadline })
                    .max(by: { $0.percent < $1.percent }) else { continue }
            if let current = result, current.1.percent >= window.percent { continue }
            result = (state, window)
        }
        return result
    }

    /// What the menu bar should show: the chosen provider when it has data,
    /// otherwise the provider closest to its limit.
    var menuBarUsage: (provider: ProviderState, window: UsageWindow)? {
        if let id = menuBarPreview,
           let state = states.first(where: { $0.id == id }),
           state.isEnabled,
           let snapshot = state.snapshot,
           let window = snapshot.windows
            .filter({ $0.countsTowardHeadline })
            .max(by: { $0.percent < $1.percent }) {
            return (state, window)
        }
        return worst
    }

    var isLoadingAny: Bool {
        states.contains { $0.isLoading }
    }

    var hasZaiKey: Bool {
        hasKey(for: .zai)
    }

    func hasKey(for id: ProviderID) -> Bool {
        apiKeys[id] != nil
    }

    var enabledProviderCount: Int {
        states.filter { $0.isEnabled && ($0.isAvailable || $0.snapshot != nil) }.count
    }

    func state(for id: ProviderID) -> ProviderState? {
        states.first { $0.id == id }
    }

    // MARK: - Refresh

    func refreshIfStale() async {
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 30 { return }
        await refresh()
    }

    func refresh() async {
        let ids = states.filter(\.isEnabled).map(\.id)
        guard !ids.isEmpty, !isLoadingAny else { return }

        for index in states.indices where ids.contains(states[index].id) {
            states[index].isLoading = true
        }

        let keys = apiKeys
        await withTaskGroup(of: (ProviderID, Result<ProviderSnapshot, Error>).self) { group in
            for id in ids {
                group.addTask {
                    do {
                        let snapshot = try await ProviderFetcher.fetch(id, keys: keys)
                        return (id, .success(snapshot))
                    } catch {
                        return (id, .failure(error))
                    }
                }
            }

            for await (id, result) in group {
                guard let index = states.firstIndex(where: { $0.id == id }) else { continue }
                states[index].isLoading = false
                switch result {
                case .success(let snapshot):
                    states[index].snapshot = snapshot
                    states[index].error = nil
                    states[index].isAvailable = true
                case .failure(let error):
                    states[index].error = error.localizedDescription
                    if let providerError = error as? ProviderError,
                       case .notConfigured = providerError {
                        states[index].isAvailable = false
                    }
                }
            }
        }

        lastUpdated = states.compactMap { $0.snapshot?.fetchedAt }.max()
    }

    func refresh(provider id: ProviderID) async {
        guard let index = states.firstIndex(where: { $0.id == id }),
              states[index].isEnabled,
              !states[index].isLoading else { return }

        states[index].isLoading = true
        let keys = apiKeys
        do {
            let snapshot = try await ProviderFetcher.fetch(id, keys: keys)
            if let index = states.firstIndex(where: { $0.id == id }) {
                states[index].snapshot = snapshot
                states[index].error = nil
                states[index].isAvailable = true
                states[index].isLoading = false
            }
            lastUpdated = states.compactMap { $0.snapshot?.fetchedAt }.max()
        } catch {
            if let index = states.firstIndex(where: { $0.id == id }) {
                states[index].error = error.localizedDescription
                states[index].isLoading = false
            }
        }
    }

    // MARK: - API keys

    func saveKey(_ raw: String, for id: ProviderID) async -> String? {
        guard id.usesAPIKey else {
            return "\(id.displayName) doesn't use an API key."
        }

        let key = ConfigStore.cleanKey(raw)
        guard ConfigStore.isPlausibleKey(key) else {
            return "That doesn't look like a valid API key."
        }

        let snapshot: ProviderSnapshot
        do {
            snapshot = try await ProviderFetcher.fetch(id, keys: [id: key])
        } catch {
            return error.localizedDescription
        }

        apiKeys[id] = key
        if id == .zai {
            config.apiKey = key
        } else {
            var stored = config.apiKeys ?? [:]
            stored[id.rawValue] = key
            config.apiKeys = stored
        }

        var enabled = config.providerEnabled ?? [:]
        enabled[id.rawValue] = true
        config.providerEnabled = enabled
        ConfigStore.save(config)

        if let index = states.firstIndex(where: { $0.id == id }) {
            states[index].snapshot = snapshot
            states[index].error = nil
            states[index].isAvailable = true
            states[index].isEnabled = true
            states[index].isLoading = false
        }
        lastUpdated = states.compactMap { $0.snapshot?.fetchedAt }.max()
        return nil
    }

    func removeKey(for id: ProviderID) {
        apiKeys[id] = nil
        if id == .zai {
            config.apiKey = nil
        } else {
            var stored = config.apiKeys ?? [:]
            stored[id.rawValue] = nil
            config.apiKeys = stored
        }

        var enabled = config.providerEnabled ?? [:]
        enabled[id.rawValue] = false
        config.providerEnabled = enabled

        if menuBarPreview == id {
            menuBarPreview = nil
            config.menuBarProvider = nil
        }
        ConfigStore.save(config)

        if let index = states.firstIndex(where: { $0.id == id }) {
            states[index].snapshot = nil
            states[index].error = nil
            states[index].isAvailable = false
            states[index].isEnabled = false
        }
        lastUpdated = states.compactMap { $0.snapshot?.fetchedAt }.max()
    }

    func saveZaiKey(_ raw: String) async -> String? {
        await saveKey(raw, for: .zai)
    }

    func removeZaiKey() {
        removeKey(for: .zai)
    }

    // MARK: - Preferences

    func setProviderEnabled(_ id: ProviderID, _ enabled: Bool) {
        guard let index = states.firstIndex(where: { $0.id == id }) else { return }
        states[index].isEnabled = enabled
        var providerEnabled = config.providerEnabled ?? [:]
        providerEnabled[id.rawValue] = enabled
        config.providerEnabled = providerEnabled

        if !enabled, menuBarPreview == id {
            menuBarPreview = nil
            config.menuBarProvider = nil
        }
        ConfigStore.save(config)

        if enabled {
            Task { await refresh(provider: id) }
        }
    }

    func setMenuBarPreview(_ id: ProviderID?) {
        if let id, states.first(where: { $0.id == id })?.isEnabled != true {
            return
        }
        menuBarPreview = id
        config.menuBarProvider = id?.rawValue
        ConfigStore.save(config)
    }

    func setRefreshMinutes(_ minutes: Int) {
        let clamped = min(120, max(1, minutes))
        guard clamped != refreshMinutes else { return }
        refreshMinutes = clamped
        config.refreshMinutes = clamped
        ConfigStore.save(config)
        scheduleTimer()
    }

    func setLaunchAtLogin(_ enabled: Bool) -> String? {
        do {
            try LoginItem.set(enabled)
            launchAtLogin = LoginItem.isEnabled
            if enabled, SMAppService.mainApp.status == .requiresApproval {
                return "Approve AI Usage in System Settings > General > Login Items."
            }
            return nil
        } catch {
            launchAtLogin = LoginItem.isEnabled
            return "Couldn't update the login item: \(error.localizedDescription)"
        }
    }

    private func scheduleTimer() {
        timerTask?.cancel()
        let interval = UInt64(refreshMinutes) * 60 * 1_000_000_000
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: interval)
                } catch {
                    return
                }
                guard let self else { return }
                await self.refreshIfStale()
            }
        }
    }
}
