#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: bash scripts/backup_router.sh root@ROUTER
Run in Linux/WSL with an authorized SSH key and a verified known_hosts entry.
Set ROUTER_SSH=ssh.exe in WSL to use the Windows SSH key and known_hosts.
Writes only to a new private directory under the Linux home directory.
Archives the running system and mounted USB filesystems. This is a live,
file-level backup, not a consistent offline disk image or a restore script.
Keep the original USB unmodified for rollback. Never restore a 23.05 overlay
as the running overlay on 25.12.
EOF
}

if [ "${1:-}" = --help ]; then usage; exit 0; fi
if [ "$#" -ne 1 ] || ! [[ "$1" =~ ^root@[A-Za-z0-9][A-Za-z0-9.-]*$ ]]; then
  usage >&2
  exit 2
fi
host="$1"
umask 077
home="$(realpath "$HOME")"
repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
case "$home/" in "$repo/"*|/mnt/[A-Za-z]/*) echo 'Backup requires a Linux home outside the repository.' >&2; exit 1;; esac
out="$(mktemp -d "$home/router-backup.XXXXXXXX")"
[ "$(stat -c %a "$out")" = 700 ]
report_failure() {
  if [ "$1" -ne 0 ]; then
    printf 'Incomplete backup; do not use for flashing: %s\n' "$out" >&2
  fi
}
trap 'report_failure "$?"' EXIT
remote=("${ROUTER_SSH:-ssh}" -T -o BatchMode=yes -o ConnectTimeout=7 -o StrictHostKeyChecking=yes -o ServerAliveInterval=15 -o ServerAliveCountMax=3 "$host")

"${remote[@]}" 'sh -s' >"$out/inventory.txt" 2>"$out/inventory.stderr" <<'REMOTE'
set -e
printf '\n[system board]\n'; ubus call system board
printf '\n[MTD]\n'; if [ -r /proc/mtd ]; then cat /proc/mtd; fi
printf '\n[block devices]\n'; cat /proc/partitions
printf '\n[boot args]\n'; cat /proc/cmdline
printf '\n[mountinfo]\n'; cat /proc/self/mountinfo
printf '\n[filesystem IDs]\n'; block info
printf '\n[enabled services]\n'; ls -l /etc/rc.d
printf '\n[packages]\n'
if command -v apk >/dev/null; then apk list --installed; else opkg list-installed; fi
REMOTE

"${remote[@]}" 'sysupgrade -b -' >"$out/sysupgrade.tar.gz" 2>"$out/sysupgrade.stderr"
"${remote[@]}" 'sh -s' >"$out/config.tar.gz" 2>"$out/config.stderr" <<'REMOTE'
set -e
cd /
set -- etc
for path in root usr/local; do [ ! -d "$path" ] || set -- "$@" "$path"; done
tar -czf - "$@"
REMOTE

# Check the physical ancestry of block mounts instead of assuming /dev/sda1.
# A non-UBI block extroot whose transport can't be identified needs separate review.
"${remote[@]}" 'sh -s' >"$out/usb-mounts.tsv" 2>"$out/usb-mounts.stderr" <<'REMOTE'
set -e
while read -r dev point fs rest; do
  case "$point" in /|/rom) continue;; esac
  case "$dev" in /dev/*) ;; *) continue;; esac
  blockname="${dev##*/}"
  if [ -L "/sys/class/block/$blockname" ]; then
    sys="$(readlink -f "/sys/class/block/$blockname")"
    case "$sys" in */usb[0-9]*/*) printf '%s\t%s\t%s\n' "$dev" "$point" "$fs"; continue;; esac
  fi
  if [ "$point" = /overlay ]; then
    case "$dev" in /dev/ubi[0-9]*|/dev/mtdblock[0-9]*|/dev/mmcblk[0-9]*) ;; *) exit 1;; esac
  fi
done </proc/mounts
REMOTE

n=0
while IFS=$'\t' read -r dev point fs; do
  # Restrict interpolation to ordinary mount paths and reject submounts rather
  # than crossing filesystem boundaries or missing hidden directories.
  if ! [[ "$dev" =~ ^/dev/[A-Za-z0-9._-]+$ && "$point" =~ ^(/[A-Za-z0-9._-]+)+$ && "$point/" != *'/../'* && "$point/" != *'/./'* ]]; then
    echo 'USB mount path needs manual review; backup incomplete.' >&2
    exit 1
  fi
  n=$((n+1))
  "${remote[@]}" "sh -s -- '$dev' '$point'" >"$out/usb-$n.tar.gz" 2>"$out/usb-$n.stderr" <<'REMOTE'
set -e
awk -v d="$1" -v p="$2" '
  $1 == d && $2 == p { found++ }
  index($2, p "/") == 1 { nested++ }
  END { exit !(found == 1 && !nested) }
' /proc/mounts
tar -czf - -C "$2" .
REMOTE
  printf 'usb-%s.tar.gz\t%s\t%s\t%s\n' "$n" "$dev" "$point" "$fs" >>"$out/usb-archives.tsv"
done <"$out/usb-mounts.tsv"

(
  cd "$out"
  for archive in ./*.tar.gz; do
    gzip -t "$archive"
    tar -tzf "$archive" >/dev/null
  done
  tar -tzf config.tar.gz | grep -Fx 'etc/config/network' >/dev/null
  tar -tzf config.tar.gz | grep -Fx 'etc/config/fstab' >/dev/null
  sha256sum ./*.tar.gz inventory.txt usb-mounts.tsv >SHA256SUMS
  if [ -e usb-archives.tsv ]; then sha256sum usb-archives.tsv >>SHA256SUMS; fi
  sha256sum -c --quiet SHA256SUMS
)
printf 'Verified live backup: %s (%s USB mounts archived)\n' "$out" "$n"
