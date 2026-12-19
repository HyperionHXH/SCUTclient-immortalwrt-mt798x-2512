#!/usr/bin/env bash
set -euo pipefail

OPENWRT_DIR="${1:-${OPENWRT_DIR:-$PWD}}"
WRAPPER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXPECTED_SOURCE_COMMIT="${REPO_COMMIT:-4fc16f2985a358bd43bb522e43f05395fcbd6ed5}"
DTS="$OPENWRT_DIR/target/linux/mediatek/dts/mt7981b-honor-fur-602.dts"
IMAGE_MK="$OPENWRT_DIR/target/linux/mediatek/image/filogic.mk"
GLOBAL_IMAGE_MK="$OPENWRT_DIR/include/image.mk"
KERNEL_CONFIG="$OPENWRT_DIR/target/linux/generic/config-6.12"
SQUASHFS_TOOL_MAKEFILE="$OPENWRT_DIR/tools/squashfs4/Makefile"
FEEDS_CONF_DEFAULT="$OPENWRT_DIR/feeds.conf.default"
NETWORK_FILE="$OPENWRT_DIR/target/linux/mediatek/filogic/base-files/etc/board.d/02_network"
UPGRADE_FILE="$OPENWRT_DIR/target/linux/mediatek/filogic/base-files/lib/upgrade/platform.sh"
DOWNLOAD_SCRIPT="$OPENWRT_DIR/scripts/download.pl"
PROJECT_MIRRORS="$OPENWRT_DIR/scripts/projectsmirrors.json"
LOCAL_MIRRORS="$OPENWRT_DIR/scripts/localmirrors"
HAPROXY_DEFAULTS="$OPENWRT_DIR/package/base-files/files/etc/uci-defaults/99-disable-unused-haproxy"
DOWNLOAD_PATCH="$WRAPPER_DIR/patches/2512/build-system/download-reliability.patch"

fail() {
  echo "FUR602 适配校验失败：$*" >&2
  exit 1
}

require_file() {
  [ -f "$1" ] || fail "缺少文件 $1"
}

device_block_has() {
  local expected="$1"

  awk -v expected="$expected" '
    $0 == "define Device/honor_fur-602" { in_device = 1; count++ }
    in_device && index($0, expected) { found = 1 }
    in_device && $0 == "endef" { in_device = 0 }
    END { exit !(count == 1 && found) }
  ' "$IMAGE_MK"
}

dts_node_has() {
  local node="$1"
  local expected="$2"

  awk -v node="$node" -v expected="$expected" '
    {
      line = $0
      sub(/^[[:space:]]*/, "", line)
    }
    (line == node " {" || index(line, ": " node " {") > 0) { in_node = 1; count++ }
    in_node && index($0, expected) { found = 1 }
    in_node && line == "};" { in_node = 0 }
    END { exit !(count == 1 && found) }
  ' "$DTS"
}

for script in "$WRAPPER_DIR"/*.sh "$WRAPPER_DIR"/scripts/*.sh "$WRAPPER_DIR"/patches/2512/*.sh; do
  [ -f "$script" ] || continue
  bash -n "$script" || fail "脚本语法错误：$script"
done

actual_commit="$(git -C "$OPENWRT_DIR" rev-parse HEAD)"
[ "$actual_commit" = "$EXPECTED_SOURCE_COMMIT" ] || \
  fail "源码提交为 $actual_commit，尚未审查；预期 $EXPECTED_SOURCE_COMMIT"

require_file "$DTS"
require_file "$IMAGE_MK"
require_file "$GLOBAL_IMAGE_MK"
require_file "$KERNEL_CONFIG"
require_file "$SQUASHFS_TOOL_MAKEFILE"
require_file "$FEEDS_CONF_DEFAULT"
require_file "$NETWORK_FILE"
require_file "$UPGRADE_FILE"
require_file "$DOWNLOAD_SCRIPT"
require_file "$PROJECT_MIRRORS"
require_file "$LOCAL_MIRRORS"
require_file "$HAPROXY_DEFAULTS"
require_file "$DOWNLOAD_PATCH"

grep -Fq '/etc/init.d/haproxy disable' "$HAPROXY_DEFAULTS" || \
  fail "未默认禁用 HAProxy 示例服务"
grep -Fq '/etc/init.d/haproxy stop' "$HAPROXY_DEFAULTS" || \
  fail "未停止 HAProxy 示例服务"

[ ! -e "$OPENWRT_DIR/feeds.conf" ] || \
  fail "存在自定义 feeds.conf，基础 feed 应使用上游 feeds.conf.default"
awk '
  /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
  /^src-git [a-z]+ https:\/\/[^ ]+\^[0-9a-f]+$/ {
    split($3, parts, "\\^")
    if (length(parts[2]) == 40) { count++; next }
  }
  { bad = 1 }
  END { exit !(count == 5 && !bad) }
' "$FEEDS_CONF_DEFAULT" || fail "feeds.conf.default 未使用上游固定提交"

grep -Fq 'CONFIG_VERSION_NUMBER="25.12.2"' "$WRAPPER_DIR/04_make_profile_config.sh" || \
  fail "CONFIG_VERSION_NUMBER 未匹配 v25.12.2"
grep -Fq 'CONFIG_VERSION_REPO="https://downloads.immortalwrt.org/releases/25.12.2"' \
  "$WRAPPER_DIR/04_make_profile_config.sh" || \
  fail "CONFIG_VERSION_REPO 未匹配 v25.12.2 稳定包仓库"
grep -Fq 'CONFIG_TARGET_SQUASHFS_BLOCK_SIZE=256' "$WRAPPER_DIR/04_make_profile_config.sh" || \
  fail "04_make_profile_config.sh 未固定 SquashFS 块大小"
if grep -Fq 'CONFIG_TARGET_SQUASHFS_XZ' "$WRAPPER_DIR/04_make_profile_config.sh"; then
  fail "04_make_profile_config.sh 仍使用无效的 CONFIG_TARGET_SQUASHFS_XZ"
fi

grep -Fq 'ifeq ($(BOARD)/$(SUBTARGET),mediatek/filogic)' "$GLOBAL_IMAGE_MK" || \
  fail "include/image.mk 缺少 filogic 强制 XZ 覆盖"
grep -Fxq '  SQUASHFSCOMP := xz $(LZMA_XZ_OPTIONS)' "$GLOBAL_IMAGE_MK" || \
  fail "include/image.mk 未对 filogic 启用 XZ"
grep -Fq 'LZMA_XZ_OPTIONS := -Xpreset 9 -Xe' "$GLOBAL_IMAGE_MK" || \
  fail "include/image.mk 的 XZ 参数被改动"
grep -Fq 'CONFIG_SQUASHFS_XZ=y' "$KERNEL_CONFIG" || \
  fail "内核未启用 SquashFS XZ 解压"
grep -Fq 'XZ_SUPPORT=1' "$SQUASHFS_TOOL_MAKEFILE" || \
  fail "host mksquashfs 未启用 XZ 支持"
grep -Fq 'XZ_EXTENDED_OPTIONS=1' "$SQUASHFS_TOOL_MAKEFILE" || \
  fail "host mksquashfs 未启用 XZ 扩展参数（-Xpreset/-Xe）"

grep -Fq -- '--speed-limit 1024 --speed-time 30 --max-time 300' "$DOWNLOAD_SCRIPT" || \
  fail "download.pl 缺少低速连接和单次下载时限"
grep -Fq -- '--retry 2 --retry-delay 2 --retry-max-time 180' "$DOWNLOAD_SCRIPT" || \
  fail "download.pl 的重试次数仍可能长时间占用 Action"
[ "$(sed -n '1p' "$LOCAL_MIRRORS" | tr -d '\r')" = 'https://sources.cdn.openwrt.org' ] || \
  fail "OpenWrt CDN 不是首选下载源"

kernel_cdn_line="$(grep -nF '"https://cdn.kernel.org/pub"' "$PROJECT_MIRRORS" | cut -d: -f1 || true)"
kernel_iscas_line="$(grep -nF '"https://mirror.iscas.ac.cn/kernel.org"' "$PROJECT_MIRRORS" | cut -d: -f1 || true)"
[ -n "$kernel_cdn_line" ] && [ -n "$kernel_iscas_line" ] && \
  [ "$kernel_cdn_line" -lt "$kernel_iscas_line" ] || \
  fail "KERNEL 下载仍然优先访问 ISCAS，而不是 cdn.kernel.org"

grep -Fq '#include <dt-bindings/pinctrl/mt65xx.h>' "$DTS" || \
  fail "DTS 缺少 MTK pinctrl 常量头文件"
grep -Fq 'compatible = "honor,fur-602", "mediatek,mt7981";' "$DTS" || \
  fail "DTS compatible 错误"
grep -Fq 'compatible = "mediatek,mt7531";' "$DTS" || fail "未使用 MT7531 DSA"
grep -Fq 'mediatek,nmbm;' "$DTS" || fail "SPI NAND 未启用 NMBM"
grep -Fq 'mediatek,bmt-max-ratio = <1>;' "$DTS" || fail "NMBM 坏块比例错误"
grep -Fq 'mediatek,bmt-max-reserved-blocks = <64>;' "$DTS" || \
  fail "NMBM 保留块数量错误"
grep -Fq 'reg = <0x580000 0x7200000>;' "$DTS" || fail "UBI 分区布局错误"
grep -Fq 'eeprom_factory_0: eeprom@0' "$DTS" || fail "缺少无线 EEPROM 单元"
grep -Fq 'nvmem-cells = <&eeprom_factory_0>;' "$DTS" || fail "Wi-Fi 未引用 Factory EEPROM"

dts_node_has 'port@0' 'label = "wan";' || fail "交换机端口 0 不是 WAN"
dts_node_has 'port@1' 'label = "lan3";' || fail "交换机端口 1 不是 LAN3"
dts_node_has 'port@2' 'label = "lan2";' || fail "交换机端口 2 不是 LAN2"
dts_node_has 'port@3' 'label = "lan1";' || fail "交换机端口 3 不是 LAN1"
dts_node_has 'port@6' 'ethernet = <&gmac0>;' || fail "交换机 CPU 口未连接 GMAC0"

for expected in \
  'DEVICE_DTS := mt7981b-honor-fur-602' \
  'SUPPORTED_DEVICES += honor,fur-602' \
  'IMAGE_SIZE := 116736k' \
  'KERNEL_IN_UBI := 1' \
  'IMAGES += factory.bin' \
  'IMAGE/factory.bin := append-ubi | check-size $$$$(IMAGE_SIZE)' \
  'IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata'; do
  device_block_has "$expected" || fail "设备 profile 缺少：$expected"
done

awk '
  index($0, "honor,fur-602") { in_case = 1; found_board++ }
  in_case && index($0, "ucidef_set_interfaces_lan_wan \"lan1 lan2 lan3\" wan") { found_network = 1 }
  in_case && /^[[:space:]]*;;[[:space:]]*$/ { in_case = 0 }
  END { exit !(found_board == 1 && found_network) }
' "$NETWORK_FILE" || fail "LAN/WAN 网络配置错误"

grep -Fq $'\t*)' "$UPGRADE_FILE" || fail "升级脚本缺少默认设备分支"
grep -Fq $'\t\tnand_do_upgrade "$1"' "$UPGRADE_FILE" || fail "升级脚本不再默认执行 NAND 升级"
grep -Fq 'nand_do_platform_check "$board" "$1"' "$UPGRADE_FILE" || \
  fail "升级脚本不再默认校验 NAND sysupgrade"

echo "FUR602 25.12 适配校验通过。"
