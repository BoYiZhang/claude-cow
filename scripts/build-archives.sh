#!/usr/bin/env bash
# 生成发布包：universal / x86_64 / arm64 三种 zip。
# 用法：bash scripts/build-archives.sh
# 前置：已执行 scripts/build-app.sh，或本脚本会自动构建 universal 产物。

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT"

BIN_NAME="ClaudeCow"
APP="dist/ClaudeCow.app"

die() { echo "错误：$*" >&2; exit 1; }
require_cmd() { command -v "$1" >/dev/null 2>&1 || die "缺少命令 $1"; }

require_cmd ditto
require_cmd lipo
require_cmd codesign
require_cmd plutil

if [[ ! -d "$APP" ]]; then
  bash scripts/build-app.sh
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || true)"
[[ -n "$VERSION" ]] || die "无法读取 App 版本号"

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

UNIVERSAL_ZIP="dist/${BIN_NAME}-v${VERSION}-universal.zip"
ditto -c -k --keepParent "$APP" "$UNIVERSAL_ZIP"
echo "已生成：$UNIVERSAL_ZIP"

for arch in x86_64 arm64; do
  bin="$(resolve_binary "$arch" || true)"
  [[ -n "$bin" ]] || die "找不到 ${arch} 构建产物（先执行 scripts/build-app.sh）"

  stage="dist/.stage-${arch}"
  out="$stage/${BIN_NAME}.app"
  rm -rf "$stage"
  mkdir -p "$stage"
  ditto "$APP" "$out"
  cp "$bin" "$out/Contents/MacOS/$BIN_NAME"
  chmod +x "$out/Contents/MacOS/$BIN_NAME"

  codesign --force --sign - --identifier com.claudecow.app "$out/Contents/MacOS/$BIN_NAME"
  codesign --force --sign - --identifier com.claudecow.app "$out"
  codesign --verify --deep --strict "$out"

  actual="$(lipo -archs "$out/Contents/MacOS/$BIN_NAME")"
  [[ "$actual" == "$arch" ]] || die "产物架构不符：期望 ${arch}，实际 ${actual}"

  zip="dist/${BIN_NAME}-v${VERSION}-${arch}.zip"
  rm -f "$zip"
  ditto -c -k --keepParent "$out" "$zip"
  rm -rf "$stage"
  echo "已生成：${zip}（${actual}）"
done

echo
echo "完成。发布包："
ls -lh dist/${BIN_NAME}-v${VERSION}-*.zip
