# ClaudeCow

A lightweight macOS menu-bar app for watching Claude Code sessions running in **iTerm2** and **Terminal.app**.

It keeps a local, always-available list of active and finished sessions, lets you jump back to the right terminal tab, resumes finished sessions in a new window, and shows today's token usage.

## Features

- Detects Claude Code sessions automatically through SessionStart / SessionEnd hooks.
- Supports iTerm2 and Terminal.app; unsupported terminals fall back to process liveness.
- Focuses the matching terminal tab, or resumes a finished session with `claude --resume`.
- Shows today's token usage as `in / out / total` plus the cache hit rate.
- Keeps all session data locally; no network calls and no accounts.

## Requirements

- macOS 13 or later.
- Xcode Command Line Tools (Swift 6) or a full Xcode installation.
- iTerm2 and/or Terminal.app for terminal integration.

## Build and test

```bash
swift build
swift test
```

## Install

```bash
bash scripts/build-app.sh
bash scripts/install.sh
```

The installer copies the app to `~/Applications`, installs the Claude Code hook, and registers a LaunchAgent. On first use macOS asks for permission to control iTerm2 / Terminal.app; allow it under **System Settings → Privacy & Security → Automation**.

## Data and privacy

- Session state, preferences, and logs live under `~/Library/Application Support/ClaudeCow`.
- Token usage is calculated from local Claude Code transcripts. Set `CLAUDE_CONFIG_DIR` to override the transcript location.
- The app does not upload session data or token usage.

## License

MIT. See [LICENSE](LICENSE).
