import Foundation

/// Small offline check for the response parser. Run with:
///   swiftc -parse-as-library Sources/Models.swift Sources/UsageClient.swift Tools/DecodeCheck.swift -o build/decodecheck
///   ./build/decodecheck
@main
struct DecodeCheck {
    static func main() throws {
        let json = """
        {
          "code": 200,
          "msg": "success",
          "success": true,
          "data": {
            "level": "pro",
            "limits": [
              {
                "type": "TOKENS_LIMIT",
                "unit": 3,
                "number": 5,
                "usage": 800000000,
                "currentValue": 127694464,
                "remaining": 672305536,
                "percentage": 15,
                "nextResetTime": 1893456000000
              },
              {
                "type": "TOKENS_LIMIT",
                "unit": 6,
                "number": 7,
                "usage": 3000000000,
                "currentValue": 2100000000,
                "remaining": 900000000,
                "percentage": 70,
                "nextResetTime": 1893456000000
              },
              {
                "type": "TIME_LIMIT",
                "unit": 5,
                "number": 1,
                "usage": 4000,
                "currentValue": 1828,
                "remaining": 2172,
                "percentage": 45.7,
                "usageDetails": [
                  { "modelCode": "search-prime", "usage": 1433 },
                  { "modelCode": "web-reader", "usage": 462 }
                ]
              }
            ]
          }
        }
        """

        let response = try JSONDecoder().decode(ZaiQuotaResponse.self, from: Data(json.utf8))
        let snapshot = try ZaiUsageAPI.makeSnapshot(from: response)
        print("plan: \(snapshot.planLabel ?? "-")")
        for window in snapshot.windows {
            print("\(window.title): \(Int(window.percent.rounded()))% - \(window.detail) - \(window.resetLabel ?? "-")")
        }
    }
}
