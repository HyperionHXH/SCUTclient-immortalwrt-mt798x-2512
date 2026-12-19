#!/bin/bash
set -e -o pipefail

CONFIG_FILE="${CONFIG_FILE:-.config}"
PACKAGE_CONF="${PACKAGE_CONF:-../package.conf}"

declare -A seen=()

while IFS= read -r pkg || [ -n "$pkg" ]; do
  pkg="${pkg%$'\r'}"
  pkg="${pkg%%#*}"
  pkg="${pkg#"${pkg%%[![:space:]]*}"}"
  pkg="${pkg%"${pkg##*[![:space:]]}"}"

  [ -z "$pkg" ] && continue

  if ! [[ "$pkg" =~ ^[A-Za-z0-9_.+@-]+(=[ymn])?$ ]]; then
    echo "package.conf 条目格式无效：'$pkg'" >&2
    exit 1
  fi

  state=y
  if [[ "$pkg" == *=* ]]; then
    state="${pkg##*=}"
    pkg="${pkg%=*}"
  fi

  if [[ -n "${seen[$pkg]:-}" ]]; then
    echo "package.conf 条目重复：'$pkg'" >&2
    exit 1
  fi
  seen[$pkg]=1

  if [ "$state" = n ]; then
    echo "# CONFIG_PACKAGE_${pkg} is not set"
  else
    echo "CONFIG_PACKAGE_${pkg}=$state"
  fi
done < "$PACKAGE_CONF" >> "$CONFIG_FILE"
