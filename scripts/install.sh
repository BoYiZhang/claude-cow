#!/usr/bin/env bash
# 安装 ClaudeCow：构建（如需）→ 停止旧实例 → 复制 App → 安装 Hook → 注册 LaunchAgent → 启动。
# 用法：bash scripts/install.sh
# 卸载：bash scripts/uninstall.sh（或卸载时加 --purge 同时删除本地数据）

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

LABEL="com.claudecow.app"
APP_SRC="dist/ClaudeCow.app"
APP_DST="$HOME/Applications/ClaudeCow.app"
HOOK_SRC="hooks/claude-cow-hook.py"
HOOK_DST="$HOME/.claude/hooks/claude-cow-hook.py"
MANAGER="tools/hook_manager.py"
LAUNCH_AGENT_DIR="$HOME/Library/LaunchAgents"
LAUNCH_AGENT_DST="$LAUNCH_AGENT_DIR/$LABEL.plist"
GUI_DOMAIN="gui/$(id -u)"

# 结束正在运行的 ClaudeCow 实例：LaunchAgent 托管的先 bootout，
# 再按可执行文件绝对路径精确结束手动 open 起来的实例，避免新实例撞单实例锁。
stop_existing_instances() {
  launchctl bootout "$GUI_DOMAIN/$LABEL" 2>/dev/null || true

  local exes=("$APP_DST/Contents/MacOS/ClaudeCow" "$APP_SRC/Contents/MacOS/ClaudeCow")
  local pids=()
  local exe pid
  for exe in "${exes[@]}"; do
    while read -r pid; do
      if [[ -n "$pid" ]]; then
        pids+=("$pid")
      fi
    done < <(pgrep -x -f "$exe" 2>/dev/null || true)
  done

  if [[ ${#pids[@]} -eq 0 ]]; then
    echo "    未发现运行中的实例"
    return
  fi

  echo "    停止已有实例：${pids[*]}"
  kill "${pids[@]}" 2>/dev/null || true
  local i alive
  for i in $(seq 1 50); do
    alive=0
    for pid in "${pids[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        alive=1
        break
      fi
    done
    if [[ "$alive" -eq 0 ]]; then
      return
    fi
    sleep 0.1
  done

  echo "    实例未在 5 秒内退出，强制结束"
  kill -9 "${pids[@]}" 2>/dev/null || true
}

echo "==> [1/6] 检查安装产物"
if [[ ! -d "$APP_SRC" ]]; then
  echo "    未找到 ${APP_SRC}，先执行构建"
  bash scripts/build-app.sh
fi

echo "==> [2/6] 停止正在运行的实例"
stop_existing_instances

echo "==> [3/6] 复制 App 到 ~/Applications"
mkdir -p "$HOME/Applications"
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
echo "    已安装：$APP_DST"
echo "    回滚：rm -rf \"$APP_DST\""

echo "==> [4/6] 安装 Hook 脚本"
[[ -f "$HOOK_SRC" ]] || { echo "错误：缺少 $HOOK_SRC" >&2; exit 1; }
mkdir -p "$HOME/.claude/hooks"
cp "$HOOK_SRC" "$HOOK_DST"
echo "    已安装：$HOOK_DST"
echo "    回滚：rm -f \"$HOOK_DST\""

echo "==> [5/6] 合并 Hook 配置（不覆盖其他 hooks）"
[[ -f "$MANAGER" ]] || { echo "错误：缺少 $MANAGER" >&2; exit 1; }
python3 "$MANAGER" install
echo "    回滚：python3 \"$ROOT/$MANAGER\" uninstall"

echo "==> [6/6] 注册 LaunchAgent 并启动"
mkdir -p "$LAUNCH_AGENT_DIR"
launchctl bootout "$GUI_DOMAIN/$LABEL" 2>/dev/null || true

# Resources 里的 plist 使用 __HOME__ 占位：launchd 不展开 $HOME，安装时必须替换成绝对路径。
RENDERED_PLIST="$(mktemp "${TMPDIR:-/tmp}/claudecow-launchagent.XXXXXX")"
trap 'rm -f "$RENDERED_PLIST"' EXIT
sed "s|__HOME__|$HOME|g" Resources/com.claudecow.app.plist > "$RENDERED_PLIST"
plutil -lint "$RENDERED_PLIST" >/dev/null
mv "$RENDERED_PLIST" "$LAUNCH_AGENT_DST"
trap - EXIT

launchctl bootstrap "$GUI_DOMAIN" "$LAUNCH_AGENT_DST"
echo "    已注册：$LAUNCH_AGENT_DST"
echo "    回滚：bash scripts/uninstall.sh"

echo
echo "==> App 由 LaunchAgent 的 RunAtLoad 启动（不再重复 open，避免双实例）"

cat <<EOF

安装完成。首次运行请在系统提示中允许控制 iTerm2 或 Terminal.app（自动化权限）。
验证：bash scripts/verify.sh
卸载：bash scripts/uninstall.sh            # 保留 ~/Library/Application Support/ClaudeCow
      bash scripts/uninstall.sh --purge    # 同时删除本地数据
EOF
