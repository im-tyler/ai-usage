import Foundation

/// Live check for the provider integrations. Run with:
///   swiftc -parse-as-library Sources/Models.swift Sources/UsageClient.swift \
///       Sources/Credentials.swift Sources/Providers.swift Sources/ConfigStore.swift \
///       Tools/ProviderCheck.swift -o build/providercheck
///   ./build/providercheck
@main
struct ProviderCheck {
    static func main() async {
        let config = ConfigStore.load()
        var keys: [ProviderID: String] = [:]

        if let zai = config.apiKey ?? ConfigStore.detectKey(), ConfigStore.isPlausibleKey(zai) {
            keys[.zai] = ConfigStore.cleanKey(zai)
        }
        for id in ProviderID.keyedProviders where id != .zai {
            if let stored = config.apiKeys?[id.rawValue], ConfigStore.isPlausibleKey(stored) {
                keys[id] = ConfigStore.cleanKey(stored)
            }
        }

        for id in ProviderID.allCases {
            do {
                let snapshot = try await ProviderFetcher.fetch(id, keys: keys)
                print("[\(id.rawValue)] \(snapshot.name) plan=\(snapshot.plan ?? "-")")
                for window in snapshot.windows {
                    if window.isBalance {
                        print("   \(window.title): \(window.detail)")
                    } else {
                        print(
                            "   \(window.title): used \(Int(window.percent.rounded()))%, \(window.detail), \(window.resetLabel ?? "-")"
                        )
                    }
                }
            } catch {
                print("[\(id.rawValue)] unavailable: \(error.localizedDescription)")
            }
        }
    }
}
