# ClaudeCow v1.0.0

First public release.

## Highlights

- macOS menu-bar dashboard for Claude Code sessions.
- iTerm2 and Terminal.app: focus the matching tab, resume finished sessions, and backfill existing sessions.
- Today's token usage: `in / out / total` plus cache hit rate, by billing category.
- Local-only: no network, no uploads; MIT licensed.

## Install

Download the build for your Mac:

| Mac | Download |
| --- | --- |
| Apple Silicon (M1–M4) | `ClaudeCow-v1.0.0-arm64.zip` |
| Intel | `ClaudeCow-v1.0.0-x86_64.zip` |
| Not sure | `ClaudeCow-v1.0.0-universal.zip` |

1. Unzip and move `ClaudeCow.app` to `~/Applications`.
2. Open the app, enable **Hook capture** and **Launch at login**, and allow control of iTerm2 / Terminal.app when macOS asks.

## Claude Code plugin (optional)

```text
/plugin marketplace add BoYiZhang/claude-cow
/plugin install claudecow@claudecow
```

The plugin installs the hook only; the macOS app is still required. Do not enable both the app's hook and the plugin hook.

## Notes

- Requires macOS 13 or later.
- The release is ad-hoc signed. If Gatekeeper blocks the app, right-click the app → Open, or build from source.
- MIT license.
