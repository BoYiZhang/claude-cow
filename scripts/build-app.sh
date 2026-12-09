#!/usr/bin/env bash
# 构建 universal2 ClaudeCow.app（x86_64 + arm64），仅依赖 Command Line Tools。
# 用法：bash scripts/build-app.sh
# 产物：dist/ClaudeCow.app

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

BIN_NAME="ClaudeCow"
APP="dist/ClaudeCow.app"
CONTENTS="$APP/Contents"
X86_BIN=".build/x86_64/release/$BIN_NAME"
ARM_BIN=".build/arm64/release/$BIN_NAME"

die() {
  echo "错误：$*" >&2
  exit 1
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "缺少命令 $1"
}

require_cmd swift
require_cmd lipo
require_cmd plutil
require_cmd codesign
require_cmd xattr
require_cmd iconutil
require_cmd sips

# SwiftPM 在不同版本下 release 目录可能是软链或带 triple 的真实目录，做一次兜底查找。
resolve_binary() {
  local arch="$1"
  local candidate
  for candidate in \
    ".build/$arch/release/$BIN_NAME" \
    ".build/$arch/$arch-apple-macosx13.0/release/$BIN_NAME" \
    ".build/$arch/$arch-apple-macosx/release/$BIN_NAME"; do
    if [[ -x "$candidate" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

echo "==> [1/6] 构建 x86_64"
swift build -c release --triple x86_64-apple-macosx13.0 --scratch-path .build/x86_64

echo "==> [1/6] 构建 arm64"
if ! swift build -c release --triple arm64-apple-macosx13.0 --scratch-path .build/arm64; then
  cat >&2 <<'EOF'

错误：arm64 交叉编译失败。
本机若为 Intel + 仅 Command Line Tools，交叉编译 arm64 可能不可用。
处理方式：
  1. 在 Apple Silicon（M1 及以上）机器上执行 scripts/build-app.sh，得到 universal2 产物；或
  2. 在具备完整 Xcode / 通用 SDK 的环境中重试。
不要交付只有单架构的 .app：LaunchAgent 与 TCC 授权都依赖固定路径的 universal2 bundle。
EOF
  exit 1
fi

X86_BIN="$(resolve_binary x86_64 || true)"
ARM_BIN="$(resolve_binary arm64 || true)"
[[ -n "$X86_BIN" ]] || die "找不到 x86_64 构建产物（期望 .build/x86_64/release/${BIN_NAME}）"
[[ -n "$ARM_BIN" ]] || die "找不到 arm64 构建产物（期望 .build/arm64/release/${BIN_NAME}）"

echo "==> [2/6] 组装 .app 目录"
rm -rf "$APP"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"

lipo -create "$X86_BIN" "$ARM_BIN" -output "$CONTENTS/MacOS/$BIN_NAME"
chmod +x "$CONTENTS/MacOS/$BIN_NAME"

cp Resources/Info.plist "$CONTENTS/Info.plist"

# 图标：优先用已生成的 icns；缺失但存在 1024 PNG 时就地生成。
if [[ -f Resources/AppIcon.icns ]]; then
  cp Resources/AppIcon.icns "$CONTENTS/Resources/AppIcon.icns"
elif [[ -f Resources/icon-1024.png ]]; then
  echo "==> 由 Resources/icon-1024.png 生成 AppIcon.icns"
  ICONSET_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/claudecow-iconset.XXXXXX")"
  ICONSET="$ICONSET_ROOT/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for spec in \
    "16:icon_16x16" "32:icon_16x16@2x" \
    "32:icon_32x32" "64:icon_32x32@2x" \
    "128:icon_128x128" "256:icon_128x128@2x" \
    "256:icon_256x256" "512:icon_256x256@2x" \
    "512:icon_512x512" "1024:icon_512x512@2x"; do
    px="${spec%%:*}"
    name="${spec##*:}"
    sips -z "$px" "$px" Resources/icon-1024.png --out "$ICONSET/$name.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$CONTENTS/Resources/AppIcon.icns"
  rm -rf "$ICONSET_ROOT"
else
  echo "警告：缺少 Resources/AppIcon.icns，应用将没有自定义图标" >&2
fi

# hook 脚本随 bundle 分发，供 App 内“安装修复 Hook”功能使用。
for required in hooks/claude-cow-hook.py tools/hook_manager.py Resources/com.claudecow.app.plist; do
  [[ -f "$required" ]] || die "缺少 ${required}（需要先由 hook 实现任务产出该文件）"
  cp "$required" "$CONTENTS/Resources/$(basename "$required")"
done

echo "==> [3/6] 校验 Info.plist"
plutil -lint "$CONTENTS/Info.plist"

echo "==> [4/6] ad-hoc 签名"
codesign --force --sign - --identifier com.claudecow.app "$CONTENTS/MacOS/$BIN_NAME"
codesign --force --sign - --identifier com.claudecow.app "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"

echo "==> [5/6] 校验架构"
ARCHS="$(lipo -archs "$CONTENTS/MacOS/$BIN_NAME")"
echo "lipo -archs: $ARCHS"
for wanted in x86_64 arm64; do
  if ! printf '%s\n' "$ARCHS" | tr ' ' '\n' | grep -qx "$wanted"; then
    die "产物缺少 ${wanted} 架构（实际：${ARCHS}）"
  fi
done

echo "==> [6/6] 清理 quarantine 属性"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

echo
echo "构建完成：$ROOT/$APP"
echo "启动：open \"$ROOT/$APP\""
echo "提示：必须从 .app 启动，不要用 swift run（裸二进制拿不到 bundle id 与 LSUIElement）。"
