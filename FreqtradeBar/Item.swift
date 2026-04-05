import Foundation
import Security

// MARK: - Keychain

struct Keychain {
    private static let service = Bundle.main.bundleIdentifier ?? "FreqtradeBar"

    static func save(_ value: String, account: String) {
        guard let data = value.data(using: .utf8) else { return }
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        let update: [CFString: Any] = [kSecValueData: data]
        if SecItemUpdate(query as CFDictionary, update as CFDictionary) == errSecItemNotFound {
            var add = query
            add[kSecValueData] = data
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func load(account: String) -> String? {
        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      service,
            kSecAttrAccount:      account,
            kSecReturnData:       true,
            kSecMatchLimit:       kSecMatchLimitOne
        ]
        var ref: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &ref) == errSecSuccess,
              let data = ref as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(account: String) {
        let query: [CFString: Any] = [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - FreqtradeAPI

struct FreqtradeAPI {
    let config: BotConfig
    let credentials: BotCredentials

    private var baseURL: String { "http://\(config.host):\(config.port)/api/v1" }

    private func fetch(_ path: String) async -> Data? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5)
        let token = "\(credentials.username):\(credentials.password)"
        if let data = token.data(using: .utf8) {
            req.setValue("Basic \(data.base64EncodedString())", forHTTPHeaderField: "Authorization")
        }
        return try? await URLSession.shared.data(for: req).0
    }

    func ping() async -> Bool {
        guard let data = await fetch("/ping"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["status"] as? String == "pong"
        else { return false }
        return true
    }

    func totalProfit() async -> Double? {
        guard let data = await fetch("/profit"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["profit_all_coin"] as? Double
    }

    func openTradesCount() async -> Int {
        guard let data = await fetch("/status"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return 0 }
        return json.count
    }
}
