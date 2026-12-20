#!/usr/bin/env bash
set -euo pipefail

# Use a fresh, disposable ImageBuilder directory. No access to the running router.
if [ "$#" -ne 6 ]; then
  echo "用法：$0 <ImageBuilder 归档> <签名 APK 仓库归档> <官方 .itb> <PassWall 简中 APK> <Nikki 发布归档> <新产物目录>" >&2
  exit 2
fi
repo_root=$(cd "$(dirname "$0")/.." && pwd)
builder=$(realpath "$1")
bundle=$(realpath "$2")
official=$(realpath "$3")
passwall_i18n=$(realpath "$4")
nikki_release=$(realpath "$5")
out=$(realpath -m "$6")
[ ! -e "$out" ]
sha256sum -c <<EOF
e6af4f8c5db66e52c4bd5e2b629f8a617d61c6ebc94dc8c52754fa143cb4ac9a  $builder
5c7563a6019a1c2acab84da1b05dc57c4a7186e38b73f4cb2e86e8e4625ea450  $bundle
b8833eab4b87d45031294ac26b4c27380d1b8228812a7d39317fe9a948c94540  $official
ac32f51d4fd00d8faba98fdd80e642e062d8c5b5385c34229a0be2474120b8be  $passwall_i18n
b0f7eea3d7a526672640ac56be4bd02df012080eae5fd1e69692d83aea3e03a1  $nikki_release
EOF
for tool in dumpimage fdtget unsquashfs 7z openssl; do command -v "$tool" >/dev/null; done
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/builder" "$work/repos"
tar --zstd -xf "$builder" -C "$work/builder" --strip-components=1
tar --zstd -xf "$bundle" -C "$work/repos"
cd "$work/builder"
apk=$PWD/staging_dir/host/bin/apk
for feed in proxy scut; do
  dir="$work/repos/$feed"
  (cd "$dir/apk"; sha256sum -c --quiet SHA256SUMS)
  "$apk" --keys-dir "$dir" verify "$dir/apk/packages.adb"
  printf '%s\n' "$dir/apk/packages.adb" >> repositories
done
cmp "$work/repos/proxy/public-key.pem" "$work/repos/scut/public-key.pem"
cp "$work/repos/proxy/public-key.pem" keys/rax3000m-build-input.pem

# Import only the hash-pinned language APKs, never the rest of the Nikki feed.
# The signing key is disposable and only trusted by this ImageBuilder run.
i18n_repo="$work/repos/i18n"
mkdir "$i18n_repo"
passwall_apk=luci-i18n-passwall-zh-cn-26.12.13.apk
nikki_apk=luci-i18n-nikki-zh-cn-26.346.40537~2f47af5.apk
cp "$passwall_i18n" "$i18n_repo/$passwall_apk"
tar -xOzf "$nikki_release" "./$nikki_apk" > "$i18n_repo/$nikki_apk"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$work/i18n-private.pem" 2>/dev/null
openssl pkey -in "$work/i18n-private.pem" -pubout -out keys/rax3000m-i18n-input.pem
"$apk" mkndx --allow-untrusted --sign "$work/i18n-private.pem" --output "$i18n_repo/packages.adb" \
  "$i18n_repo/$passwall_apk" "$i18n_repo/$nikki_apk"
"$apk" --keys-dir "$PWD/keys" verify "$i18n_repo/packages.adb"
printf '%s\n' "$i18n_repo/packages.adb" >> repositories

profile=cmcc_rax3000m
kernel='6.12.103~b5b7729ffbba3ecdd83f339de8fadfb8-r1'
test -f "packages/kernel-$kernel.apk"
bash "$repo_root/05_validate_profile.sh" "$profile"
bash "$repo_root/patches/2512/0000-squashfs-xz-filogic.sh" .
# 25.12.2 ImageBuilder's FormatPackages otherwise carries the last explicit
# version into subsequent unversioned packages (including device defaults).
# shellcheck disable=SC2016 # Match literal GNU Make expressions.
grep -Fq '$(eval pkg_name:=' Makefile
# shellcheck disable=SC2016 # Insert a GNU Make expression, not a shell one.
sed -i '/^[[:space:]]*$(eval pkg_name:=/a\  $(eval pkg_ver:=)' Makefile
# Keep the official kernel, base-files, libc and device defaults. Pin the custom
# apps to the packages already exercised on that baseline. No user overlay.
packages=(
  luci-app-scutclient=1.3-r2 scutclient=3.1.3-r2 scut-unicom=20230410-r1
  luci-app-autoreboot=26.249.28459~d6167ea
  luci-app-passwall=26.12.13-r1 luci-app-openclash=0.48.002 luci-app-nikki=1.27.0-r1
  luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn luci-i18n-package-manager-zh-cn
  luci-i18n-autoreboot-zh-cn luci-i18n-passwall-zh-cn=26.12.13 luci-i18n-nikki-zh-cn=26.346.40537~2f47af5
  # Mihomo is shared by OpenClash and Nikki; PassWall can use sing-box.
  # Optional engines and large rule databases are installed on USB instead.
  mihomo-meta=1.19.35 sing-box=1.14.10-r1 geoview=0.2.9-r1
  kmod-usb-storage kmod-fs-ext4 e2fsprogs
)
disabled=(passwall passwall_server openclash nikki scutclient autoreboot microsocks haproxy)
# The official feed can supply the same OpenClash version without the link.
# Make the shared Mihomo entry point part of the image regardless of APK origin.
mkdir -p "$work/files/etc/openclash/core"
ln -s /usr/bin/mihomo "$work/files/etc/openclash/core/clash_meta"
make image PROFILE="$profile" PACKAGES="${packages[*]}" DISABLED_SERVICES="${disabled[*]}" \
  FILES="$work/files" EXTRA_IMAGE_NAME=official-kernel-nand BIN_DIR="$work/images"

shopt -s nullglob
images=("$work/images"/*-"$profile"-squashfs-sysupgrade.itb)
manifests=("$work/images"/*-"$profile".manifest)
[ "${#images[@]}" -eq 1 ] && [ "${#manifests[@]}" -eq 1 ]
image=${images[0]}
manifest=${manifests[0]}
required=("kernel=$kernel" "${packages[@]}")
for entry in "${required[@]}"; do
  if [[ $entry == *=* ]]; then
    grep -Fx "${entry%%=*} - ${entry#*=}" "$manifest"
  else
    awk -v name="$entry" '$1==name {found=1} END{exit !found}' "$manifest"
  fi
done

fwtool=$PWD/staging_dir/host/bin/fwtool
"$fwtool" -i "$work/reference.json" "$official"
"$fwtool" -i "$work/rebuilt.json" "$image"
python3 - "$work/reference.json" "$work/rebuilt.json" <<'PY'
import json
import sys

with open(sys.argv[1]) as src, open(sys.argv[2]) as dst:
    reference, rebuilt = json.load(src), json.load(dst)
for key in ('supported_devices', 'new_supported_devices', 'compat_version'):
    if reference.get(key) != rebuilt.get(key):
        raise SystemExit(f'Upgrade metadata differs from upstream: {key}')
PY

# For this exact upstream profile, FIT components 0..3 are the kernel and
# three FDT payloads; component 4 is the SquashFS rootfs we have rebuilt.
fdtget -l "$official" /images > "$work/components"
fdtget -l "$image" /images | cmp "$work/components" -
for node in /configurations /configurations/config-1 /configurations/mt7981b-cmcc-rax3000m-nand /images/kernel-1; do
  for prop in $(fdtget -p "$official" "$node"); do
    case $prop in data-position|data-offset|data-size) continue;; esac
    test "$(fdtget -t bx "$image" "$node" "$prop")" = "$(fdtget -t bx "$official" "$node" "$prop")"
  done
done
for index in 0 1 2 3; do
  dumpimage -T flat_dt -p "$index" -o "$work/reference" "$official"
  dumpimage -T flat_dt -p "$index" -o "$work/rebuilt" "$image"
  cmp "$work/reference" "$work/rebuilt"
done
dumpimage -T flat_dt -p 4 -o "$work/rootfs" "$image"
unsquashfs -s "$work/rootfs" > "$work/rootfs-info"
grep -Fx 'Compression xz' "$work/rootfs-info"
grep -Fx 'Block size 262144' "$work/rootfs-info"
unsquashfs -ll "$work/rootfs" > "$work/rootfs-list"
grep -E '^l.* /?squashfs-root/etc/openclash/core/clash_meta -> /usr/bin/mihomo$' "$work/rootfs-list"
for catalog in base firewall package-manager autoreboot passwall nikki; do
  grep -F "squashfs-root/usr/lib/lua/luci/i18n/$catalog.zh-cn.lmo" "$work/rootfs-list"
done
for service in "${disabled[@]}"; do
  if grep -Eq "/etc/rc\.d/S[0-9]+$service ->" "$work/rootfs-list"; then
    echo "首启不应自动运行 $service" >&2
    exit 1
  fi
done
# Keep the FIT below the project budget; reserve NAND room for both boot
# environments, recovery and rootfs_data instead of using the eMMC limit.
size=$(stat -c %s "$image")
if (( size > 64 * 1024 * 1024 )); then
  echo "FIT 超过 64 MiB NAND 打包预算：$size 字节" >&2
  exit 1
fi
printf 'Verified FIT: %s bytes\n' "$size"

mkdir -p "$out"
cp "$image" "$manifest" "$out/"
cd "$out"
sha256sum -- "${image##*/}" "${manifest##*/}" > sha256sums
sha256sum -c sha256sums
7z a -t7z -m0=lzma2 -mx=9 -md=256m -mfb=273 -ms=on -mmt=2 -myx=9 \
  rax3000m-25.12.2-official-kernel-nand.7z -- "${image##*/}" "${manifest##*/}" sha256sums
7z t rax3000m-25.12.2-official-kernel-nand.7z
