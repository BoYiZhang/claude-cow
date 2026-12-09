#!/usr/bin/env bash
# 卸载 ClaudeCow：Hook → LaunchAgent → App。
# 默认保留 ~/Library/Application Support/ClaudeCow；--purge 时一并删除。
# 用法：bash scripts/uninstall.sh [--purge]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

LABEL="com.claudecow.app"
APP_DST="$HOME/Applications/ClaudeCow.app"
HOOK_DST="$HOME/.claude/hooks/claude-cow-hook.py"
MANAGER="tools/hook_manager.py"
LAUNCH_AGENT_DST="$HOME/Library/LaunchAgents/$LABEL.plist"
GUI_DOMAIN="gui/$(id -u)"
DATA_DIR="$HOME/Library/Application Support/ClaudeCow"

PURGE=0
case "${1:-}" in
  --purge) PURGE=1 ;;
  "") ;;
  *)
    echo "用法：$0 [--purge]" >&2
    exit 2
    ;;
esac

echo "==> [1/4] 卸载 Hook 配置"
if [[ -f "$MANAGER" ]]; then
  python3 "$MANAGER" uninstall
else
  echo "    警告：缺少 ${MANAGER}，无法自动清理 settings.json；请手工移除指向 claude-cow-hook.py 的 hooks 条目" >&2
fi
if [[ -f "$HOOK_DST" ]]; then
  rm -f "$HOOK_DST"
  echo "    已删除：$HOOK_DST"
fi

echo "==> [2/4] 注销 LaunchAgent"
launchctl bootout "$GUI_DOMAIN/$LABEL" 2>/dev/null || true
if [[ -f "$LAUNCH_AGENT_DST" ]]; then
  rm -f "$LAUNCH_AGENT_DST"
  echo "    已删除：$LAUNCH_AGENT_DST"
fi

echo "==> [3/4] 删除 App"
if [[ -d "$APP_DST" ]]; then
  rm -rf "$APP_DST"
  echo "    已删除：$APP_DST"
fi

echo "==> [4/4] 本地数据"
if [[ "$PURGE" -eq 1 ]]; then
  if [[ -d "$DATA_DIR" ]]; then
    rm -rf "$DATA_DIR"
    echo "    已删除：$DATA_DIR"
  fi
else
  echo "    已保留：$DATA_DIR"
  echo "    如需一并删除，重新执行：bash scripts/uninstall.sh --purge"
fi

echo
echo "卸载完成。"
