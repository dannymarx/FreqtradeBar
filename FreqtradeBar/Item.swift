import Foundation

// MARK: - FreqtradeAPI

struct FreqtradeAPI {
    let config: BotConfig

    private var baseURL: String { "http://\(config.host):\(config.port)/api/v1" }

    private func fetch(_ path: String) async -> Data? {
        guard let url = URL(string: "\(baseURL)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5)
        let token = "\(config.username):\(config.password)"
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

    func openTrades() async -> [(id: Int, pair: String)] {
        guard let data = await fetch("/status"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return json.compactMap { trade in
            guard let id = trade["trade_id"] as? Int,
                  let pair = trade["pair"] as? String
            else { return nil }
            return (id: id, pair: pair)
        }
    }
}
