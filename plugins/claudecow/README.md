# ClaudeCow plugin for Claude Code

This plugin installs the ClaudeCow `SessionStart` / `SessionEnd` hook and adds
`/claudecow` to open the app.

The plugin only installs the hook. The ClaudeCow macOS app must be installed
separately:

1. Download the latest release:
   <https://github.com/BoYiZhang/claude-cow/releases/latest>
2. Move `ClaudeCow.app` to `~/Applications` and open it once.
3. Allow control of iTerm2 / Terminal.app when macOS asks.

## Install

```text
/plugin marketplace add BoYiZhang/claude-cow
/plugin install claudecow@claudecow
```

## Avoid duplicate hooks

If **Hook capture** is already enabled in ClaudeCow's settings, disable one of
the two hooks (the app's built-in hook or this plugin's hook). Running both
writes duplicate events.

## Data

The hook only writes small JSON events to ClaudeCow's local spool under
`~/Library/Application Support/ClaudeCow/spool`. It never reads prompt text,
runs git, or touches the network.
