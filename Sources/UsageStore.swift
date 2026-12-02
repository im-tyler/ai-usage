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

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var snapshot: UsageSnapshot?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false
    @Published private(set) var hasKey = false
    @Published private(set) var lastUpdated: Date?
    @Published private(set) var refreshMinutes: Int
    @Published private(set) var launchAtLogin: Bool

    private var apiKey: String?
    private var config: AppConfig
    private var timerTask: Task<Void, Never>?

    init() {
        var config = ConfigStore.load()
        self.config = config
        self.refreshMinutes = min(120, max(1, config.refreshMinutes ?? 5))
        self.launchAtLogin = LoginItem.isEnabled

        if let stored = config.apiKey, ConfigStore.isPlausibleKey(stored) {
            self.apiKey = ConfigStore.cleanKey(stored)
            self.hasKey = true
        } else if let detected = ConfigStore.detectKey() {
            self.apiKey = detected
            self.hasKey = true
            config.apiKey = detected
            ConfigStore.save(config)
            self.config = config
        }

        if hasKey {
            Task { await refresh() }
        }
        scheduleTimer()
    }

    deinit {
        timerTask?.cancel()
    }

    func refreshIfStale() async {
        guard hasKey else { return }
        if let lastUpdated, Date().timeIntervalSince(lastUpdated) < 30 { return }
        await refresh()
    }

    func refresh() async {
        guard let apiKey, !apiKey.isEmpty else {
            hasKey = false
            return
        }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        do {
            let response = try await UsageClient.fetch(apiKey: apiKey)
            let snapshot = try UsageClient.makeSnapshot(from: response)
            self.snapshot = snapshot
            self.lastUpdated = snapshot.fetchedAt
            self.errorMessage = nil
        } catch is CancellationError {
            // The window closed or the app is quitting; nothing to report.
        } catch let error as UsageError {
            self.errorMessage = error.errorDescription
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    /// Validates the key against Z.ai before saving it. Returns an error
    /// message on failure, or nil on success.
    func saveKey(_ raw: String) async -> String? {
        let key = ConfigStore.cleanKey(raw)
        guard ConfigStore.isPlausibleKey(key) else {
            return "That doesn't look like a valid API key."
        }

        let response: QuotaResponse
        do {
            response = try await UsageClient.fetch(apiKey: key)
        } catch let error as UsageError {
            return error.errorDescription
        } catch {
            return error.localizedDescription
        }

        do {
            let snapshot = try UsageClient.makeSnapshot(from: response)
            apiKey = key
            hasKey = true
            config.apiKey = key
            ConfigStore.save(config)
            self.snapshot = snapshot
            lastUpdated = snapshot.fetchedAt
            errorMessage = nil
            return nil
        } catch let error as UsageError {
            return error.errorDescription
        } catch {
            return error.localizedDescription
        }
    }

    func removeKey() {
        apiKey = nil
        hasKey = false
        snapshot = nil
        lastUpdated = nil
        errorMessage = nil
        config.apiKey = nil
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
                return "Approve Z.ai Usage in System Settings > General > Login Items."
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
