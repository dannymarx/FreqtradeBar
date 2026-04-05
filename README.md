# FreqtradeBar

A macOS menu bar app for managing and monitoring [Freqtrade](https://www.freqtrade.io/) bots.

![macOS](https://img.shields.io/badge/macOS-15.6%2B-blue) ![Swift](https://img.shields.io/badge/Swift-5.9-orange)

![FreqtradeBar screenshot](docs/screenshot.png)

## Installation

Download the latest `FreqtradeBar.dmg` from [Releases](https://github.com/dannymarx/FreqtradeBar/releases), open it, and drag FreqtradeBar to Applications.

**First launch:** macOS will say the app is "damaged" because it's unsigned. Run this once in Terminal:

```sh
xattr -cr /Applications/FreqtradeBar.app
```

Then open normally.

## What it does

- Shows all your configured bots in a menu bar popover
- Displays running status, open trade count, and total profit per bot
- Start and stop bots directly from the menu bar
- Opens FreqUI in your browser with one click
- Polls each bot's API every 30 seconds
- Stores API credentials in the macOS Keychain
- Auto-detects strategies from `user_data/strategies/*.py` when you pick a project folder

## Requirements

- macOS 15.6 or later
- Xcode 15+ (to build)
- One or more Freqtrade installations with the REST API enabled

## Building

1. Clone the repo
2. Copy the example config and fill in your Apple Developer Team ID:

```sh
cp Config/Local.xcconfig.example Config/Local.xcconfig
# Edit Config/Local.xcconfig and set DEVELOPMENT_TEAM = YOUR_TEAM_ID
```

3. Open `FreqtradeBar.xcodeproj` in Xcode and hit ⌘R

> If you don't have a paid developer account, you can still build and run locally — just set your personal team in Xcode's signing settings.

## Setup

Open **Settings** from the popover footer and add a bot:

| Field | Description |
|---|---|
| Name | Label shown in the popover |
| API Host / Port | Where Freqtrade's REST API is listening (default `127.0.0.1:8080`) |
| Stake Currency | Used for profit display (default `USDT`) |
| Project folder | Root of your Freqtrade installation |
| Binary path | Leave empty to use `.venv/bin/freqtrade` inside the project folder |
| Strategy | Picked from a dropdown if `.py` files are found in `user_data/strategies/` |
| Extra config | Optional second `--config` flag passed to Freqtrade |
| Username / Password | Freqtrade API credentials, stored in Keychain |

## How bots are launched

When you hit **Start**, the app runs:

```
{freqtrade binary} trade \
  --config {projectPath}/user_data/config.json \
  [--config {extraConfigPath}] \
  --strategy {strategy}
```

The working directory is set to your project folder and any variables in `{projectPath}/.env` are merged into the environment. PIDs are saved to `UserDefaults` so the app can track processes across restarts.

**Stop** sends `SIGTERM` to the process.

## Remote / Docker bots

The host field accepts any address, so you can point it at a remote machine or Docker container — the app just talks to the HTTP API. Start/Stop only works for locally managed processes.

## Notes

- Bot configs are saved in `UserDefaults` as JSON
- Credentials are stored in the macOS Keychain under `{uuid}.username` / `{uuid}.password`
- The app uses `MenuBarExtra` (SwiftUI) and requires no background agent or helper tool

## License

MIT
