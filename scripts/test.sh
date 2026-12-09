#!/usr/bin/env bash
# 统一测试入口：Command Line Tools 下 Swift Testing 需要显式框架搜索路径。
set -euo pipefail

DEV_DIR="$(xcode-select -p)"
cd "$(dirname "$0")/.."

if [[ "$DEV_DIR" == *CommandLineTools* ]]; then
  export DYLD_FRAMEWORK_PATH="${DEV_DIR}/Library/Developer/Frameworks"
  export DYLD_LIBRARY_PATH="${DEV_DIR}/Library/Developer/usr/lib"
  exec swift test \
    -Xswiftc -F -Xswiftc "${DEV_DIR}/Library/Developer/Frameworks" \
    "$@"
fi

exec swift test "$@"
