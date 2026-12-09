#!/usr/bin/env bash
# 只读校验 ClaudeCow 安装状态，不做任何修改。
# 用法：bash scripts/verify.sh
# 退出码：0 = 全部通过；1 = 存在失败项。

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

LABEL="com.claudecow.app"
APP_DST="$HOME/Applications/ClaudeCow.app"
APP_BIN="$APP_DST/Contents/MacOS/ClaudeCow"
HOOK_DST="$HOME/.claude/hooks/claude-cow-hook.py"
SETTINGS="$HOME/.claude/settings.json"
LAUNCH_AGENT_DST="$HOME/Library/LaunchAgents/$LABEL.plist"
GUI_DOMAIN="gui/$(id -u)"

FAIL=0
PASS=0

pass() { printf '  [PASS] %s\n' "$*"; PASS=$((PASS + 1)); }
fail() { printf '  [FAIL] %s\n' "$*" >&2; FAIL=$((FAIL + 1)); }
info() { printf '  [INFO] %s\n' "$*"; }

echo "==> plist 语法"
if [[ -f Resources/Info.plist ]] && plutil -lint Resources/Info.plist >/dev/null 2>&1; then
  pass "Resources/Info.plist"
else
  fail "Resources/Info.plist 缺失或语法错误"
fi
if [[ -f Resources/com.claudecow.app.plist ]] && plutil -lint Resources/com.claudecow.app.plist >/dev/null 2>&1; then
  pass "Resources/com.claudecow.app.plist"
else
  fail "Resources/com.claudecow.app.plist 缺失或语法错误"
fi

echo "==> 安装产物"
if [[ -d "$APP_DST" ]]; then
  pass "App 存在：$APP_DST"
else
  fail "App 不存在：${APP_DST}（先执行 scripts/install.sh）"
fi

if [[ -f "$APP_DST/Contents/Info.plist" ]] && plutil -lint "$APP_DST/Contents/Info.plist" >/dev/null 2>&1; then
  pass "bundle Info.plist 语法正确"
else
  fail "bundle Info.plist 缺失或语法错误"
fi

if [[ -x "$APP_BIN" ]]; then
  pass "可执行文件存在：$APP_BIN"
  ARCHS="$(lipo -archs "$APP_BIN" 2>/dev/null || true)"
  info "lipo -archs: ${ARCHS:-<读取失败>}"
  for wanted in x86_64 arm64; do
    if printf '%s\n' "$ARCHS" | tr ' ' '\n' | grep -qx "$wanted"; then
      pass "包含 $wanted 架构"
    else
      fail "缺少 $wanted 架构"
    fi
  done
else
  fail "可执行文件不存在：$APP_BIN"
fi

echo "==> 签名"
if [[ -d "$APP_DST" ]] && codesign --verify --deep --strict "$APP_DST" >/dev/null 2>&1; then
  pass "codesign --verify --deep --strict"
else
  fail "签名校验失败（未安装或签名损坏）"
fi

echo "==> Hook"
if [[ -f "$HOOK_DST" ]]; then
  pass "Hook 脚本存在：$HOOK_DST"
else
  fail "Hook 脚本不存在：$HOOK_DST"
fi

if [[ -f "$SETTINGS" ]] && grep -q "claude-cow-hook.py" "$SETTINGS"; then
  pass "settings.json 已登记 claude-cow-hook.py"
else
  fail "settings.json 未登记 claude-cow-hook.py"
fi

echo "==> LaunchAgent"
if [[ -f "$LAUNCH_AGENT_DST" ]]; then
  pass "plist 存在：$LAUNCH_AGENT_DST"
  if plutil -lint "$LAUNCH_AGENT_DST" >/dev/null 2>&1; then
    pass "LaunchAgent plist 语法正确"
  else
    fail "LaunchAgent plist 语法错误"
  fi
else
  fail "LaunchAgent plist 不存在：$LAUNCH_AGENT_DST"
fi

if launchctl print "$GUI_DOMAIN/$LABEL" >/dev/null 2>&1; then
  pass "LaunchAgent 已加载：$GUI_DOMAIN/$LABEL"
else
  fail "LaunchAgent 未加载：$GUI_DOMAIN/$LABEL"
fi

echo
echo "结果：$PASS 项通过，$FAIL 项失败"
[[ "$FAIL" -eq 0 ]]
