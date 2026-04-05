import SwiftUI
import Combine
import Darwin

@main
struct FreqtradeBarApp: App {
    @StateObject private var manager = BotManager()

    var body: some Scene {
        MenuBarExtra {
            ContentView()
                .environmentObject(manager)
        } label: {
            Image(systemName: "chart.line.uptrend.xyaxis.circle.fill")
        }
        .menuBarExtraStyle(.window)

        Window("Settings", id: "settings") {
            SettingsView()
                .environmentObject(manager)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
    }
}

// MARK: - Models

struct BotCredentials {
    let username: String
    let password: String
}

struct BotConfig: Identifiable, Codable {
    var id: UUID
    var name: String
    var host: String            // default "127.0.0.1" — supports remote/Docker instances
    var port: Int
    var projectPath: String
    var customBinaryPath: String // empty = use .venv/bin/freqtrade relative to projectPath
    var strategy: String
    var extraConfigPath: String  // optional second --config flag; empty = unused
    var stakeCurrency: String    // default "USDT" — used for profit display

    // CodingKeys with defaults for backward compat with existing saved configs
    enum CodingKeys: String, CodingKey {
        case id, name, host, port, projectPath, customBinaryPath, strategy, extraConfigPath, stakeCurrency
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id               = try c.decode(UUID.self,   forKey: .id)
        name             = try c.decode(String.self, forKey: .name)
        host             = try c.decodeIfPresent(String.self, forKey: .host)             ?? "127.0.0.1"
        port             = try c.decode(Int.self,    forKey: .port)
        projectPath      = try c.decode(String.self, forKey: .projectPath)
        customBinaryPath = try c.decodeIfPresent(String.self, forKey: .customBinaryPath) ?? ""
        strategy         = try c.decode(String.self, forKey: .strategy)
        extraConfigPath  = try c.decodeIfPresent(String.self, forKey: .extraConfigPath)  ?? ""
        stakeCurrency    = try c.decodeIfPresent(String.self, forKey: .stakeCurrency)    ?? "USDT"
    }

    init(id: UUID, name: String, host: String = "127.0.0.1", port: Int,
         projectPath: String, customBinaryPath: String = "", strategy: String,
         extraConfigPath: String = "", stakeCurrency: String = "USDT") {
        self.id               = id
        self.name             = name
        self.host             = host
        self.port             = port
        self.projectPath      = projectPath
        self.customBinaryPath = customBinaryPath
        self.strategy         = strategy
        self.extraConfigPath  = extraConfigPath
        self.stakeCurrency    = stakeCurrency
    }

    // Derived paths
    var resolvedBinaryPath: String {
        customBinaryPath.isEmpty ? projectPath + "/.venv/bin/freqtrade" : customBinaryPath
    }
    var configPath: String { projectPath + "/user_data/config.json" }

    var credentials: BotCredentials {
        BotCredentials(
            username: Keychain.load(account: "\(id).username") ?? "",
            password: Keychain.load(account: "\(id).password") ?? ""
        )
    }

    func saveCredentials(username: String, password: String) {
        Keychain.save(username, account: "\(id).username")
        Keychain.save(password, account: "\(id).password")
    }

    func deleteCredentials() {
        Keychain.delete(account: "\(id).username")
        Keychain.delete(account: "\(id).password")
    }
}

struct BotStatus {
    var isRunning: Bool = false
    var profitUSDT: Double? = nil
    var openTrades: Int = 0
    var startTime: Date? = nil
}

// MARK: - BotManager

@MainActor
class BotManager: ObservableObject {
    @Published var configs: [BotConfig] = [] {
        didSet { persistConfigs() }
    }
    @Published var statuses: [UUID: BotStatus] = [:]
    @Published var isRefreshing = false

    private var timer: Timer?
    private let configsKey = "botConfigs"
    private let pidsKey    = "botPIDs"
    private var pids: [UUID: Int32] = [:]
    private var credentialsCache: [UUID: BotCredentials] = [:]

    init() {
        pids = loadPIDs()
        configs = loadConfigs()
        for config in configs {
            statuses[config.id] = BotStatus()
            credentialsCache[config.id] = config.credentials  // read Keychain once per bot at startup
        }
        Task { await refresh() }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
    }

    var anyRunning: Bool { statuses.values.contains { $0.isRunning } }

    // MARK: - Refresh

    func refresh() async {
        guard !configs.isEmpty else { return }
        isRefreshing = true
        await withTaskGroup(of: (UUID, Bool, Double?, Int).self) { group in
            for config in configs {
                let creds = credentialsCache[config.id] ?? BotCredentials(username: "", password: "")
                group.addTask {
                    let api = FreqtradeAPI(config: config, credentials: creds)
                    let isRunning = await api.ping()
                    let profit    = isRunning ? await api.totalProfit() : nil
                    let trades    = isRunning ? await api.openTradesCount() : 0
                    return (config.id, isRunning, profit, trades)
                }
            }
            for await (id, isRunning, profit, trades) in group {
                let start = isRunning ? processStartTime(pid: pids[id]) : nil
                statuses[id] = BotStatus(isRunning: isRunning, profitUSDT: profit,
                                         openTrades: trades, startTime: start)
            }
        }
        isRefreshing = false
    }

    // MARK: - Start / Stop

    func start(_ config: BotConfig) {
        // Don't start if process is already running
        if let pid = pids[config.id], kill(pid, 0) == 0 { return }
        let binary = config.resolvedBinaryPath
        guard FileManager.default.fileExists(atPath: binary) else {
            print("FreqtradeBar: binary not found at \(binary)")
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.currentDirectoryURL = URL(fileURLWithPath: config.projectPath)
        p.environment = loadEnv(from: config.projectPath + "/.env")
        var args = ["trade", "--config", config.configPath]
        if !config.extraConfigPath.isEmpty { args += ["--config", config.extraConfigPath] }
        args += ["--strategy", config.strategy]
        p.arguments = args
        try? p.run()
        pids[config.id] = p.processIdentifier
        persistPIDs()
        Task { try? await Task.sleep(for: .seconds(3)); await refresh() }
    }

    func stop(_ config: BotConfig) {
        if let pid = pids[config.id] { kill(pid, SIGTERM) }
        pids.removeValue(forKey: config.id)
        persistPIDs()
        Task { try? await Task.sleep(for: .seconds(2)); await refresh() }
    }

    // MARK: - Config Management

    func addConfig(_ config: BotConfig, username: String, password: String) {
        config.saveCredentials(username: username, password: password)
        credentialsCache[config.id] = BotCredentials(username: username, password: password)
        configs.append(config)
        statuses[config.id] = BotStatus()
    }

    func updateCredentials(for id: UUID, username: String, password: String) {
        credentialsCache[id] = BotCredentials(username: username, password: password)
        if let config = configs.first(where: { $0.id == id }) {
            config.saveCredentials(username: username, password: password)
        }
    }

    func removeConfig(_ config: BotConfig) {
        if let pid = pids[config.id] { kill(pid, SIGTERM) }
        pids.removeValue(forKey: config.id)
        persistPIDs()
        config.deleteCredentials()
        credentialsCache.removeValue(forKey: config.id)
        configs.removeAll { $0.id == config.id }
        statuses.removeValue(forKey: config.id)
    }

    // MARK: - Persistence

    private func loadConfigs() -> [BotConfig] {
        guard let data = UserDefaults.standard.data(forKey: configsKey),
              let decoded = try? JSONDecoder().decode([BotConfig].self, from: data)
        else { return [] }
        return decoded
    }

    private func persistConfigs() {
        guard let data = try? JSONEncoder().encode(configs) else { return }
        UserDefaults.standard.set(data, forKey: configsKey)
    }

    // Parses a .env file and merges with the current process environment
    private func loadEnv(from path: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else { return env }
        for line in contents.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
                  let eq = trimmed.firstIndex(of: "=") else { continue }
            let key   = String(trimmed[trimmed.startIndex..<eq])
            let value = String(trimmed[trimmed.index(after: eq)...])
            env[key] = value
        }
        return env
    }

    private func loadPIDs() -> [UUID: Int32] {
        guard let raw = UserDefaults.standard.dictionary(forKey: pidsKey) as? [String: Int32]
        else { return [:] }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in
            guard let uuid = UUID(uuidString: k) else { return nil }
            return (uuid, v)
        })
    }

    private func persistPIDs() {
        let raw = Dictionary(uniqueKeysWithValues: pids.map { ($0.key.uuidString, $0.value) })
        UserDefaults.standard.set(raw, forKey: pidsKey)
    }
}

// MARK: - Process start time via sysctl

private func processStartTime(pid: Int32?) -> Date? {
    guard let pid, pid > 0 else { return nil }
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    let result = sysctl(&mib, 4, &info, &size, nil, 0)
    guard result == 0, size > 0 else { return nil }
    let tv = info.kp_proc.p_starttime
    return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1_000_000)
}
