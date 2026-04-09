# Changelog

All notable changes to FreqtradeBar are documented here.

## [1.2.0] — 2026-04-09

### Added
- Launch at Login toggle in Settings
- Auto-start Bots on Launch toggle in Settings (starts all configured bots automatically on app launch)
- Trade Notifications toggle in Settings — fires a native macOS notification when a trade opens or closes, with the bot name and trading pair

## [1.0.0] — 2026-04-05

Initial release.

### Added
- Menu bar app to manage and monitor multiple Freqtrade bots
- Per-bot configuration: name, port, project path, strategy, optional extra config and custom binary path
- Start/Stop bots directly from the menu bar popover
- Live status polling every 30 seconds via Freqtrade HTTP API (profit, open trades, uptime)
- FreqUI quick-link button per bot
- Auto-detect available strategies by scanning `user_data/strategies/*.py`
- Credentials stored per-bot (username/password for API Basic Auth)
- Bot PIDs persisted across app restarts so running bots survive a quit/relaunch
- App icon and Gatekeeper workaround documentation

### Fixed
- Minimum deployment target set to macOS 15.6
- Replaced Keychain credential storage with UserDefaults to avoid repeated system access prompts
