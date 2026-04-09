import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement

// MARK: - Menu Popup

struct ContentView: View {
    @EnvironmentObject var manager: BotManager
    @Environment(\.openWindow) var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if manager.configs.isEmpty {
                emptyState
            } else {
                ForEach(manager.configs) { config in
                    BotRow(config: config).environmentObject(manager)
                    Divider()
                }
            }
            footer
        }
        .frame(width: 300)
    }

    private var header: some View {
        HStack {
            Text("FreqtradeBar")
                .font(.headline)
            Spacer()
            Button {
                Task { await manager.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.plain)
            .disabled(manager.isRefreshing)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
    }

    private var emptyState: some View {
        Text("No bots configured")
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding()
    }

    private var footer: some View {
        HStack {
            Button("Settings") {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "settings")
            }
            .buttonStyle(.plain)
            .foregroundColor(.secondary)
            .font(.callout)

            Button("Quit") { NSApplication.shared.terminate(nil) }
                .buttonStyle(.plain)
                .foregroundColor(.secondary)
                .font(.callout)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }
}

// MARK: - Bot Row

struct BotRow: View {
    let config: BotConfig
    @EnvironmentObject var manager: BotManager

    var status: BotStatus { manager.statuses[config.id] ?? BotStatus() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(status.isRunning ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(config.name)
                    .font(.system(.body, design: .monospaced))
                    .fontWeight(.medium)
            }

            if status.isRunning {
                HStack {
                    Label("\(status.openTrades) open", systemImage: "arrow.left.arrow.right")
                    Spacer()
                    if let profit = status.profitUSDT {
                        Text((profit >= 0 ? "+" : "") + String(format: "%.2f \(config.stakeCurrency)", profit))
                            .foregroundColor(profit >= 0 ? .green : .red)
                    }
                }
                .font(.caption)
                .foregroundColor(.secondary)
            }

            HStack {
                Button(status.isRunning ? "Stop" : "Start") {
                    status.isRunning ? manager.stop(config) : manager.start(config)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(status.isRunning ? .red : .green)

                Button("FreqUI") {
                    if let url = URL(string: "http://\(config.host):\(config.port)") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.plain)
                .foregroundColor(.accentColor)
                .font(.caption)

                Spacer()

                if let start = status.startTime {
                    Text(start, style: .relative)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var manager: BotManager
    @State private var showAddBot = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List {
                ForEach(manager.configs) { config in
                    BotSettingsRow(config: config)
                        .environmentObject(manager)
                }
                .onDelete { offsets in
                    offsets.map { manager.configs[$0] }.forEach { manager.removeConfig($0) }
                }
            }
            .listStyle(.inset)
            .frame(minHeight: 100)

            Divider()

            Toggle("Launch at Login", isOn: Binding(
                get: { SMAppService.mainApp.status == .enabled },
                set: { enabled in
                    do {
                        if enabled {
                            try SMAppService.mainApp.register()
                        } else {
                            try SMAppService.mainApp.unregister()
                        }
                    } catch {
                        // non-fatal: user can change this in System Settings > General > Login Items
                    }
                }
            ))
            .padding(.horizontal)
            .padding(.top, 10)

            Toggle("Auto-start Bots on Launch", isOn: $manager.autoStartBots)
                .padding(.horizontal)
                .padding(.top, 4)

            Toggle("Trade Notifications", isOn: $manager.notificationsEnabled)
                .padding(.horizontal)
                .padding(.top, 4)

            Divider()

            HStack {
                Button("Add Bot") { showAddBot = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Spacer()
            }
            .padding()
        }
        .frame(width: 480)
        .sheet(isPresented: $showAddBot) {
            BotFormView(config: nil).environmentObject(manager)
        }
        .navigationTitle("Settings")
    }
}

struct BotSettingsRow: View {
    let config: BotConfig
    @EnvironmentObject var manager: BotManager
    @State private var showEdit = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(config.name).font(.headline)
                Text("port \(config.port) · \(config.strategy)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Button("Edit") { showEdit = true }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $showEdit) {
            BotFormView(config: config).environmentObject(manager)
        }
    }
}

struct BotFormView: View {
    @EnvironmentObject var manager: BotManager
    @Environment(\.dismiss) var dismiss

    let editing: BotConfig?

    @State private var name: String
    @State private var host: String
    @State private var port: String
    @State private var stakeCurrency: String
    @State private var projectPath: String
    @State private var customBinaryPath: String
    @State private var strategy: String
    @State private var extraConfigPath: String
    @State private var username: String
    @State private var password: String
    @State private var detectedStrategies: [String] = []

    init(config: BotConfig?) {
        self.editing = config
        _name             = State(initialValue: config?.name ?? "")
        _host             = State(initialValue: config?.host ?? "127.0.0.1")
        _port             = State(initialValue: config.map { String($0.port) } ?? "8080")
        _stakeCurrency    = State(initialValue: config?.stakeCurrency ?? "USDT")
        _projectPath      = State(initialValue: config?.projectPath ?? "")
        _customBinaryPath = State(initialValue: config?.customBinaryPath ?? "")
        _strategy         = State(initialValue: config?.strategy ?? "")
        _extraConfigPath  = State(initialValue: config?.extraConfigPath ?? "")
        _username         = State(initialValue: config?.username ?? "")
        _password         = State(initialValue: config?.password ?? "")
        _detectedStrategies = State(initialValue: BotFormView.scanStrategies(in: config?.projectPath ?? ""))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(editing == nil ? "Add Bot" : "Edit Bot")
                .font(.title2).bold()

            Form {
                Section("Bot") {
                    TextField("Name", text: $name)
                    HStack {
                        TextField("API Host", text: $host)
                        TextField("Port", text: $port)
                            .frame(width: 70)
                    }
                    TextField("Stake Currency", text: $stakeCurrency)
                        .frame(width: 80)
                }

                Section("Freqtrade") {
                    HStack {
                        TextField("Project folder", text: $projectPath)
                        Button("Browse") { pickFolder() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    HStack {
                        TextField("Binary path (optional)", text: $customBinaryPath)
                        Button("Browse") { pickBinary() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    if detectedStrategies.isEmpty {
                        TextField("Strategy name", text: $strategy)
                    } else {
                        Picker("Strategy", selection: $strategy) {
                            ForEach(detectedStrategies, id: \.self) { s in
                                Text(s).tag(s)
                            }
                        }
                    }
                    HStack {
                        TextField("Extra config (optional)", text: $extraConfigPath)
                        Button("Browse") { pickExtraConfig() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }

                Section("API Credentials") {
                    TextField("Username", text: $username)
                    SecureField("Password", text: $password)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Cancel") { dismiss() }
                    .buttonStyle(.bordered)
                Spacer()
                Button(editing == nil ? "Add" : "Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.isEmpty || projectPath.isEmpty || strategy.isEmpty)
            }
        }
        .padding()
        .frame(width: 460)
    }

    // MARK: - Folder / File Pickers

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Select your Freqtrade project folder"
        if panel.runModal() == .OK, let url = panel.url {
            projectPath = url.path
            detectedStrategies = BotFormView.scanStrategies(in: url.path)
            if strategy.isEmpty, let first = detectedStrategies.first {
                strategy = first
            }
        }
    }

    private func pickBinary() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "Select the freqtrade executable"
        if panel.runModal() == .OK {
            customBinaryPath = panel.url?.path ?? customBinaryPath
        }
    }

    private func pickExtraConfig() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "Select an additional config file (optional)"
        if panel.runModal() == .OK {
            extraConfigPath = panel.url?.path ?? extraConfigPath
        }
    }

    // MARK: - Strategy Detection

    static func scanStrategies(in projectPath: String) -> [String] {
        guard !projectPath.isEmpty else { return [] }
        let strategiesDir = projectPath + "/user_data/strategies"
        guard let files = try? FileManager.default.contentsOfDirectory(atPath: strategiesDir)
        else { return [] }
        return files
            .filter { $0.hasSuffix(".py") && !$0.hasPrefix("_") }
            .map { $0.replacingOccurrences(of: ".py", with: "") }
            .sorted()
    }

    // MARK: - Save

    private func save() {
        let portNum = Int(port) ?? 8080
        if var existing = editing,
           let idx = manager.configs.firstIndex(where: { $0.id == existing.id }) {
            existing.name             = name
            existing.host             = host.isEmpty ? "127.0.0.1" : host
            existing.port             = portNum
            existing.stakeCurrency    = stakeCurrency.isEmpty ? "USDT" : stakeCurrency
            existing.projectPath      = projectPath
            existing.customBinaryPath = customBinaryPath
            existing.strategy         = strategy
            existing.extraConfigPath  = extraConfigPath
            existing.username = username
            existing.password = password
            manager.configs[idx] = existing
        } else {
            let config = BotConfig(id: UUID(), name: name,
                                   host: host.isEmpty ? "127.0.0.1" : host,
                                   port: portNum,
                                   projectPath: projectPath,
                                   customBinaryPath: customBinaryPath,
                                   strategy: strategy,
                                   extraConfigPath: extraConfigPath,
                                   stakeCurrency: stakeCurrency.isEmpty ? "USDT" : stakeCurrency,
                                   username: username,
                                   password: password)
            manager.addConfig(config)
        }
        dismiss()
    }
}
