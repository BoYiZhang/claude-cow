# ClaudeCow

> A macOS menu-bar dashboard for Claude Code sessions: see active/finished sessions, jump back to the terminal, resume them, and check today's token usage.

<p align="center">
  <img src="docs/images/bubble.png" width="96" alt="ClaudeCow bubble">
  <img src="docs/images/dashboard.png" width="320" alt="ClaudeCow dashboard">
</p>

[中文](README.md) · [MIT License](LICENSE) · [Latest release](https://github.com/BoYiZhang/claude-cow/releases/latest)

## Why

Claude Code sessions end up scattered across terminal windows and tabs. ClaudeCow keeps them in one always-available menu-bar panel so you can find a session, focus it, resume it, and see how many tokens you have used today.

## Demo

![ClaudeCow animated demo](docs/images/demo.gif)

## Features

- **Session list**: active / finished, grouped by project, pin, rename, mark done.
- **Terminal integration**: iTerm2 and Terminal.app; double-click an active session to focus its tab, or a finished session to run `claude --resume` in a new window.
- **Today's tokens**: `in / out / total` plus cache hit rate, calculated from local transcripts.
- **Local-first**: no network, no uploads; all state stays on your Mac.

## Supported terminals

| Terminal | Detection | Focus | Resume | Backfill |
| --- | --- | --- | --- | --- |
| iTerm2 | ✅ | ✅ | ✅ | ✅ |
| Terminal.app | ✅ | ✅ | ✅ | ✅ |
| Warp / VS Code, etc. | ✅ (Hook) | — | — | Process liveness only |

Unsupported terminals still appear in the panel, but only their `claude` process liveness can be checked; focus and resume are unavailable.

## Quick start

1. Install ClaudeCow (below).
2. Open the app and allow control of iTerm2 / Terminal.app when macOS asks.
3. Run `claude` in iTerm2 or Terminal; the bubble shows the active session count.
4. Click the bubble to open the dashboard:
   - double-click an active session to focus its tab;
   - double-click a finished session to resume it;
   - closing the terminal tab marks the session done.
5. Check today's token line at the bottom of the dashboard.

## Install

### Download a release (recommended)

Open the [latest release](https://github.com/BoYiZhang/claude-cow/releases/latest) and pick the build for your Mac:

| Mac | Download |
| --- | --- |
| Apple Silicon (M1–M4) | `ClaudeCow-v1.0.0-arm64.zip` |
| Intel | `ClaudeCow-v1.0.0-x86_64.zip` |
| Not sure | `ClaudeCow-v1.0.0-universal.zip` |

1. Unzip and move `ClaudeCow.app` to `~/Applications`.
2. Open the app and enable **Hook capture** and **Launch at login** in **Settings → Behavior**.
3. Allow control of iTerm2 / Terminal.app when macOS asks.

> Releases are ad-hoc signed. If Gatekeeper blocks the app, right-click the app → Open, or build from source.

### From source

```bash
swift build
swift test
bash scripts/build-app.sh
bash scripts/install.sh
```

`install.sh` copies the app, installs the hook, registers a LaunchAgent, and starts it.
Verify with `bash scripts/verify.sh`.
Uninstall with `bash scripts/uninstall.sh` (`--purge` also removes local data).

## Interface

| Area | Purpose |
| --- | --- |
| Bubble | Always-on menu-bar entry with the active session count |
| Dashboard | Active/finished list, project groups, pin/rename/mark done |
| Token line | `Token   in … · out … · total … · cache …%` |
| Settings | Appearance, panel behavior, default model, hook capture, logs, data directory |
| Logs | Runtime and hook diagnostics; prompt text is not logged |

## Today's tokens

| Field | Meaning |
| --- | --- |
| `in` | `input_tokens`, uncached input |
| `out` | `output_tokens` |
| `total` | in + out + cache write + cache read |
| `cache` | `cache_read_input_tokens / (in + cache write + cache read)` |

- No per-model split and no currency; the four token categories map directly to their billing rates.
- Source: today's local `~/.claude/projects/**/*.jsonl`; refreshed at launch and every 60 seconds.
- Set `CLAUDE_CONFIG_DIR` to override the transcript root.

## Privacy and security

- Everything runs locally; session data and token usage are never uploaded.
- Data directory: `~/Library/Application Support/ClaudeCow` (`sessions.json`, `preferences.json`, `logs/`).
- Automation access is managed by macOS TCC and can be revoked in **System Settings → Privacy & Security → Automation**.
- Logs do not contain prompt text.

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| Hook not installed | Settings → Behavior → enable **Hook capture**; or run `bash scripts/install.sh` from source |
| Double-click does nothing / permission prompt | Allow iTerm2 / Terminal in **System Settings → Privacy & Security → Automation** |
| Session does not appear | Check the terminal is supported, the hook is installed, and `claude` is running; inspect the logs |
| Token usage is 0 | Check that today has Claude Code sessions and transcripts; verify `CLAUDE_CONFIG_DIR` |
| Need diagnostics | Check `~/Library/Application Support/ClaudeCow/logs/`; from source run `bash scripts/verify.sh` |

## Claude Code plugin (optional)

The plugin only installs the hook; the GUI app is still required:

```text
/plugin marketplace add BoYiZhang/claude-cow
/plugin install claudecow@claudecow
```

> If **Hook capture** is already enabled in the app, do not enable the plugin hook too, or events will be duplicated.

## Development

```bash
swift build
swift test
bash scripts/build-app.sh        # universal2 app
bash scripts/build-archives.sh   # universal / x86_64 / arm64 zip
```

- Sources: `Sources/ClaudeCow` (AppKit / SwiftUI) and `Sources/ClaudeCowCore` (sessions, terminals, tokens).
- Tests: `Tests/ClaudeCowCoreTests`.
- With only Command Line Tools, `swift test` needs a full Xcode Swift toolchain or extra Testing framework paths.
- Plugin directory: `plugins/claudecow`.

## License

MIT, see [LICENSE](LICENSE).
