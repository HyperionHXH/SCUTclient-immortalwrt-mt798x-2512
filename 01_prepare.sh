#!/bin/bash
set -e -o pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OPENWRT_DIR="${OPENWRT_DIR:-$(pwd)}"
SCUTCLIENT_COMMIT="d9d618be97870813252b5ce7540f6a4ea4c22ab0"
SCUT_UNICOM_COMMIT="bde48b51e2d85f0e829ba2ef4d60c46a7c079c71"
DOWNLOAD_PATCH="$SCRIPT_DIR/patches/2512/build-system/download-reliability.patch"

clone_pinned() {
  local repo="$1" commit="$2" dest="$3"
  rm -rf -- "$dest"
  git init -q "$dest"
  git -C "$dest" fetch --depth=1 "https://github.com/$repo.git" "$commit"
  git -C "$dest" checkout --detach FETCH_HEAD
  [ "$(git -C "$dest" rev-parse HEAD)" = "$commit" ]
}

cd "$OPENWRT_DIR"

if git apply --reverse --check "$DOWNLOAD_PATCH" >/dev/null 2>&1; then
  echo "下载器可靠性补丁已经应用。"
elif git apply --check "$DOWNLOAD_PATCH"; then
  git apply "$DOWNLOAD_PATCH"
  echo "已应用下载器可靠性补丁。"
else
  echo "错误：下载器可靠性补丁与当前源码不匹配。" >&2
  exit 1
fi

for patch_script in "$SCRIPT_DIR"/patches/2512/*.sh; do
  [ -e "$patch_script" ] || continue
  bash "$patch_script" "$OPENWRT_DIR"
done

./scripts/feeds update -a

# Rust 1.96.0 的 CI LLVM 下载返回 404。用随 Rust 源码发布的 LLVM；
# Filogic 只需要 AArch64 目标和 X86 / AArch64 宿主后端。
rust_llvm_patch="$SCRIPT_DIR/patches/2512/build-system/rust-bundled-llvm.patch"
if ! git -C feeds/packages apply --reverse --check "$rust_llvm_patch" >/dev/null 2>&1; then
  git -C feeds/packages apply "$rust_llvm_patch"
fi

# Xray 26.11.9 需要 Go 1.27。沿用官方 25.12 的构建规则，
# 同步更新工具链目录、包名和版本；不会引入 master buildroot 的宏。
go_dir=feeds/packages/lang/golang
if [ -d "$go_dir/golang1.26" ]; then
  mv -T "$go_dir/golang1.26" "$go_dir/golang1.27"
fi
rm -f package/feeds/packages/golang1.26
sed -i \
  -e 's/^PKG_NAME:=golang1\.26$/PKG_NAME:=golang1.27/' \
  -e 's/^GO_VERSION_MAJOR_MINOR:=1\.26$/GO_VERSION_MAJOR_MINOR:=1.27/' \
  -e 's/^GO_VERSION_PATCH:=8$/GO_VERSION_PATCH:=5/' \
  -e 's|^PKG_HASH:=.*|PKG_HASH:=72b8bac669666b1a72706f0703babf8936f316183afd4cdc479adb2a59b34779|' \
  "$go_dir/golang1.27/Makefile"
sed -i 's/^GO_DEFAULT_VERSION:=1\.26$/GO_DEFAULT_VERSION:=1.27/' "$go_dir/golang-values.mk"
sed -i 's|^HOST_BUILD_DEPENDS:=golang1\.26/host$|HOST_BUILD_DEPENDS:=golang$(PKG_VERSION)/host|' "$go_dir/golang/Makefile"
grep -Fxq 'HOST_BUILD_DEPENDS:=golang$(PKG_VERSION)/host' "$go_dir/golang/Makefile"
grep -qx 'PKG_NAME:=golang1.27' "$go_dir/golang1.27/Makefile"
grep -qx 'GO_VERSION_MAJOR_MINOR:=1.27' "$go_dir/golang1.27/Makefile"
grep -qx 'GO_VERSION_PATCH:=5' "$go_dir/golang1.27/Makefile"
grep -qx 'GO_DEFAULT_VERSION:=1.27' "$go_dir/golang-values.mk"

# PassWall 26.12.13-1；核心 Xray 26.11.9、Sing-box 1.14.10、Hysteria 2.14.1。
clone_pinned Openwrt-Passwall/openwrt-passwall-packages bebbcc24c9d6b2736763d0b35f478ca294d4d52c package/passwall-packages
for makefile in package/passwall-packages/*/Makefile; do
  rm -rf -- "feeds/packages/net/$(basename "$(dirname "$makefile")")"
done
rm -rf feeds/luci/applications/{luci-app-passwall,luci-app-openclash,luci-app-nikki} feeds/luci/themes/luci-theme-argon
clone_pinned Openwrt-Passwall/openwrt-passwall e4b4564e867e170708c122ab21481b4966401afd package/passwall
clone_pinned vernesong/OpenClash e553e82e01c697aefbe1555261a503f425e00ccd package/openclash  # v0.48.002
clone_pinned nikkinikki-org/OpenWrt-nikki 2f47af550bc2562f103b4966f494e456b0e0b931 package/nikki  # v1.27.0 / Mihomo v1.19.35
rm -rf package/nikki/mihomo-alpha feeds/packages/net/{nikki,mihomo,mihomo-meta,mihomo-alpha}

# OpenClash 默认在持久目录找 Clash Meta；与 Nikki 共用同一份已签名 Mihomo。
openclash_makefile=package/openclash/luci-app-openclash/Makefile
sed -i \
  -e '/^PKG_BUILD_DIR:=/a PKG_BUILD_DEPENDS:=luci-base/host' \
  -e 's/^\([[:space:]]*DEPENDS:=\)/\1+mihomo-meta /' \
  -e '/luasrc\/\* .*\/usr\/lib\/lua\/luci\//a\	$(INSTALL_DIR) $(1)/etc/openclash/core\n\tln -s /usr/bin/mihomo $(1)/etc/openclash/core/clash_meta' \
  "$openclash_makefile"
grep -Fq '+mihomo-meta' "$openclash_makefile"
grep -Fq 'ln -s /usr/bin/mihomo $(1)/etc/openclash/core/clash_meta' "$openclash_makefile"

clone_pinned jerrykuku/luci-theme-argon 0968f7ab22571b45ab28b3950b566740dc303062 package/luci-theme-argon
clone_pinned hanwckf/luci-app-scutclient "$SCUTCLIENT_COMMIT" feeds/luci/applications/luci-app-scutclient
git -C feeds/luci/applications/luci-app-scutclient apply \
  "$SCRIPT_DIR/patches/2512/luci-app-scutclient-modern-luci.patch"
bash "$SCRIPT_DIR/scripts/validate_scutclient.sh" \
  feeds/luci/applications/luci-app-scutclient/luasrc/controller/scutclient.lua

rm -rf package/scut-unicom
mkdir -p package/scut-unicom
scut_source="$(mktemp -d)"
(clone_pinned wykdg/route_script "$SCUT_UNICOM_COMMIT" "$scut_source" && \
  install -m 0644 "$scut_source/scut-unicom/Makefile" package/scut-unicom/Makefile)
rm -rf -- "$scut_source"
sed -i \
  -e 's#^PKG_RELEASE:=$(shell date "+%Y-%m-%d")#PKG_VERSION:=20230410\nPKG_RELEASE:=1#' \
  -e "s#route_script/master/#route_script/$SCUT_UNICOM_COMMIT/#g" \
  -e '/define Download\/route/,/^endef/s/HASH:=skip/HASH:=4bbf7a69720d828e9457dd8e7170e6b7557c2ec10622659f0be72a298b7cd646/' \
  -e '/define Download\/script/,/^endef/s/HASH:=skip/HASH:=b7d3dad634be2bb7506d0a7b15ed85e03fa574773ba0589dc8e3dca2e841f307/' \
  -e 's#^  VERSION:=$(PKG_RELEASE)#  VERSION:=$(PKG_VERSION)-r$(PKG_RELEASE)#' \
  package/scut-unicom/Makefile

openvpn_server_dir="feeds/luci/applications/luci-app-openvpn-server"
if [ -d "$openvpn_server_dir" ]; then
  rm -f "$openvpn_server_dir/root/etc/config/openvpn"
  openvpn_defaults="$openvpn_server_dir/root/etc/uci-defaults/openvpn"
  if [ -f "$openvpn_defaults" ] && ! grep -q "openvpn.myvpn=openvpn" "$openvpn_defaults"; then
    tmp_file="$(mktemp)"
    {
      cat <<'EOF'
if ! uci -q get openvpn.myvpn >/dev/null; then
uci -q batch <<-'EOF_UCI' >/dev/null
	set openvpn.myvpn=openvpn
	set openvpn.myvpn.enabled='0'
	set openvpn.myvpn.proto='tcp-server'
	set openvpn.myvpn.port='1194'
	set openvpn.myvpn.ddns='example.com'
	set openvpn.myvpn.dev='tun'
	set openvpn.myvpn.topology='subnet'
	set openvpn.myvpn.server='10.8.0.0 255.255.255.0'
	set openvpn.myvpn.comp_lzo='adaptive'
	set openvpn.myvpn.ca='/etc/openvpn/pki/ca.crt'
	set openvpn.myvpn.dh='/etc/openvpn/pki/dh.pem'
	set openvpn.myvpn.cert='/etc/openvpn/pki/server.crt'
	set openvpn.myvpn.key='/etc/openvpn/pki/server.key'
	set openvpn.myvpn.persist_key='1'
	set openvpn.myvpn.persist_tun='1'
	set openvpn.myvpn.user='nobody'
	set openvpn.myvpn.group='nogroup'
	set openvpn.myvpn.max_clients='10'
	set openvpn.myvpn.keepalive='10 120'
	set openvpn.myvpn.verb='3'
	set openvpn.myvpn.status='/var/log/openvpn_status.log'
	set openvpn.myvpn.log='/tmp/openvpn.log'
	add_list openvpn.myvpn.push='route 192.168.1.0 255.255.255.0'
	add_list openvpn.myvpn.push='comp-lzo adaptive'
	add_list openvpn.myvpn.push='redirect-gateway def1 bypass-dhcp'
	add_list openvpn.myvpn.push='dhcp-option DNS 192.168.1.1'
	commit openvpn
EOF_UCI
fi

EOF
      cat "$openvpn_defaults"
    } > "$tmp_file"
    cat "$tmp_file" > "$openvpn_defaults"
    rm -f "$tmp_file"
  fi
fi

rm -rf package/luci-app-tailscale

./scripts/feeds update -i packages luci
./scripts/feeds install -a

# Passwall 需要 haproxy 二进制，但系统自带的示例服务不应在首启时常驻。
haproxy_defaults="package/base-files/files/etc/uci-defaults/99-disable-unused-haproxy"
mkdir -p "$(dirname "$haproxy_defaults")"
cat > "$haproxy_defaults" <<'EOF'
#!/bin/sh

if [ -x /etc/init.d/haproxy ]; then
	/etc/init.d/haproxy disable
	/etc/init.d/haproxy stop
fi

exit 0
EOF
chmod 0755 "$haproxy_defaults"

if [ -f package/base-files/files/etc/rc.local ] && \
   ! grep -q 'scut_unicom/add_route.sh server_ip username password' package/base-files/files/etc/rc.local; then
  sed -i '/^exit 0/i # 如果要使用联通加速，取消下一行注释并填好参数\n#sleep 10 && /usr/share/scut_unicom/add_route.sh server_ip username password' \
    package/base-files/files/etc/rc.local
fi

default_settings="package/emortal/default-settings/files/99-default-settings"
if [ -f "$default_settings" ] && ! grep -q 'trojan-go' "$default_settings"; then
  sed -i "s#exit 0#[ ! -f '/usr/sbin/trojan' ] \\&\\& [ -f '/usr/bin/trojan-go' ] \\&\\& ln -sf /usr/bin/trojan-go /usr/bin/trojan\\nexit 0#" "$default_settings"
fi
