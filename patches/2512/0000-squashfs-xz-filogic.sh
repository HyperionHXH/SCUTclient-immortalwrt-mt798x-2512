#!/usr/bin/env bash
set -euo pipefail

OPENWRT_DIR="${1:-${OPENWRT_DIR:-$PWD}}"
PATCH_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PATCH="$PATCH_DIR/build-system/squashfs-xz-filogic.patch"

cd "$OPENWRT_DIR"

if git apply --reverse --check "$PATCH" >/dev/null 2>&1; then
  echo "filogic SquashFS XZ 补丁已经应用。"
elif git apply --check "$PATCH"; then
  git apply "$PATCH"
  echo "已应用 filogic SquashFS XZ 补丁。"
else
  echo "错误：filogic SquashFS XZ 补丁与当前源码不匹配。" >&2
  exit 1
fi
