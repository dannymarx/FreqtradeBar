import SwiftUI
import Combine
import Darwin
import UserNotifications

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

struct BotConfig: Identifiable, Codable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var projectPath: String
    var customBinaryPath: String
    var strategy: String
    var extraConfigPath: String
    var stakeCurrency: String
    var username: String
    var password: String

    enum CodingKeys: String, CodingKey {
        case id, name, host, port, projectPath, customBinaryPath, strategy, extraConfigPath, stakeCurrency, username, password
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
        username         = try c.decodeIfPresent(String.self, forKey: .username)         ?? ""
        password         = try c.decodeIfPresent(String.self, forKey: .password)         ?? ""
    }

    init(id: UUID, name: String, host: String = "127.0.0.1", port: Int,
         projectPath: String, customBinaryPath: String = "", strategy: String,
         extraConfigPath: String = "", stakeCurrency: String = "USDT",
         username: String = "", password: String = "") {
        self.id               = id
        self.name             = name
        self.host             = host
        self.port             = port
        self.projectPath      = projectPath
        self.customBinaryPath = customBinaryPath
        self.strategy         = strategy
        self.extraConfigPath  = extraConfigPath
        self.stakeCurrency    = stakeCurrency
        self.username         = username
        self.password         = password
    }

    var resolvedBinaryPath: String {
        customBinaryPath.isEmpty ? projectPath + "/.venv/bin/freqtrade" : customBinaryPath
    }
    var configPath: String { projectPath + "/user_data/config.json" }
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
    private let autoStartKey = "autoStartBots"
    @Published var autoStartBots: Bool = false {
        didSet { UserDefaults.standard.set(autoStartBots, forKey: autoStartKey) }
    }
    private let notificationsKey = "notificationsEnabled"
    @Published var notificationsEnabled: Bool = false {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: notificationsKey)
            if notificationsEnabled { requestNotificationPermission() }
        }
    }
    private var previousTradeInfo: [UUID: [Int: String]] = [:]

    init() {
        pids = loadPIDs()
        configs = loadConfigs()
        autoStartBots = UserDefaults.standard.bool(forKey: autoStartKey)
        notificationsEnabled = UserDefaults.standard.bool(forKey: notificationsKey)
        for config in configs { statuses[config.id] = BotStatus() }
        if autoStartBots {
            for config in configs { start(config) }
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
        await withTaskGroup(of: (UUID, String, Bool, Double?, [(id: Int, pair: String)]).self) { group in
            for config in configs {
                group.addTask {
                    let api = FreqtradeAPI(config: config)
                    let isRunning = await api.ping()
                    let profit    = isRunning ? await api.totalProfit() : nil
                    let trades    = isRunning ? await api.openTrades() : []
                    return (config.id, config.name, isRunning, profit, trades)
                }
            }
            for await (id, name, isRunning, profit, trades) in group {
                let start = isRunning ? processStartTime(pid: pids[id]) : nil
                let currentMap = Dictionary(uniqueKeysWithValues: trades.map { ($0.id, $0.pair) })
                if notificationsEnabled, let previous = previousTradeInfo[id] {
                    for tradeID in Set(currentMap.keys).subtracting(previous.keys) {
                        sendNotification(title: "\(name): Trade Opened",
                                         body: currentMap[tradeID] ?? "")
                    }
                    for tradeID in Set(previous.keys).subtracting(currentMap.keys) {
                        sendNotification(title: "\(name): Trade Closed",
                                         body: previous[tradeID] ?? "")
                    }
                }
                previousTradeInfo[id] = currentMap
                statuses[id] = BotStatus(isRunning: isRunning, profitUSDT: profit,
                                         openTrades: trades.count, startTime: start)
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

    // MARK: - Notifications

    private func requestNotificationPermission() {
        Task {
            try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
        }
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - Config Management

    func addConfig(_ config: BotConfig) {
        configs.append(config)
        statuses[config.id] = BotStatus()
    }

    func removeConfig(_ config: BotConfig) {
        if let pid = pids[config.id] { kill(pid, SIGTERM) }
        pids.removeValue(forKey: config.id)
        persistPIDs()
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
