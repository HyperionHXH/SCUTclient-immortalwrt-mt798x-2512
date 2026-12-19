#!/usr/bin/env bash
set -euo pipefail

root="${1:-${OPENWRT_DIR:-$PWD}}"
patch_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
target="$root/target/linux/mediatek"
image="$target/image/filogic.mk"
network="$target/filogic/base-files/etc/board.d/02_network"
profile=cmcc_rax3000m-nand-legacy
board=cmcc,rax3000m-nand-legacy
dts=mt7981b-cmcc-rax3000m-nand-legacy.dts

install -m 0644 "$patch_dir/files/$dts" "$target/dts/$dts"
if ! grep -Fxq "define Device/$profile" "$image"; then
  cat >> "$image" <<'DEVICE'

define Device/cmcc_rax3000m-nand-legacy
  DEVICE_VENDOR := CMCC
  DEVICE_MODEL := RAX3000M (Legacy NAND)
  DEVICE_DTS := mt7981b-cmcc-rax3000m-nand-legacy
  DEVICE_DTS_DIR := ../dts
  DEVICE_PACKAGES := kmod-mt7915e kmod-mt7981-firmware mt7981-wo-firmware kmod-usb3
  SUPPORTED_DEVICES += cmcc,rax3000m
  UBINIZE_OPTS := -E 5
  BLOCKSIZE := 128k
  PAGESIZE := 2048
  IMAGE_SIZE := 116736k
  KERNEL_IN_UBI := 1
  IMAGES := sysupgrade.bin factory.bin
  IMAGE/sysupgrade.bin := sysupgrade-tar | check-size | append-metadata
  IMAGE/factory.bin := append-ubi | check-size
endef
TARGET_DEVICES += cmcc_rax3000m-nand-legacy
DEVICE
fi

if ! grep -Fq "$board" "$network"; then
  grep -Fxq $'\tcmcc,rax3000m|\\' "$network"
  sed -i '/^[[:space:]]*cmcc,rax3000m|\\$/a\	cmcc,rax3000m-nand-legacy|\\' "$network"
fi

# Legacy's distinct board name must hit default nand_do_upgrade, not fit_do_upgrade.
! grep -Fq "$board" "$target/filogic/base-files/lib/upgrade/platform.sh"
