import Foundation

/// Live check for the provider integrations. Run with:
///   swiftc -parse-as-library Sources/Models.swift Sources/UsageClient.swift \
///       Sources/Credentials.swift Sources/Providers.swift Sources/ConfigStore.swift \
///       Tools/ProviderCheck.swift -o build/providercheck
///   ./build/providercheck
@main
struct ProviderCheck {
    static func main() async {
        let key = ConfigStore.detectKey() ?? ConfigStore.load().apiKey
        for id in ProviderID.allCases {
            do {
                let snapshot = try await ProviderFetcher.fetch(id, zaiKey: key)
                print("[\(id.rawValue)] \(snapshot.name) plan=\(snapshot.plan ?? "-")")
                for window in snapshot.windows {
                    print(
                        "   \(window.title): used \(Int(window.percent.rounded()))%, \(window.detail), \(window.resetLabel ?? "-")"
                    )
                }
            } catch {
                print("[\(id.rawValue)] unavailable: \(error.localizedDescription)")
            }
        }
    }
}
