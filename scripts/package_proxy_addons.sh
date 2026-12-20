#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "用法：$0 <OpenWrt 源码目录> <已选设备的 manifest> <新的附加包目录>" >&2
  exit 2
fi

build="$(realpath "$1")"
manifest="$(realpath "$2")"
output="$(realpath -m "$3")"
apk="$build/staging_dir/host/bin/apk"
repo="$build/staging_dir/packages/mediatek"
arch="$(sed -n 's/^CONFIG_TARGET_ARCH_PACKAGES="\([^"]*\)"$/\1/p' "$build/.config")"
[ -n "$arch" ]
package_conf="$(dirname "$0")/../package.conf"
# 防止镜像打包漏掉 defconfig 选中的内置简中包。
awk 'NR==FNR {installed[$1]=1; next}
  {sub(/#.*/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); sub(/=y$/, "")}
  /^luci-i18n-.*-zh-cn$/ && !installed[$0] {
    print "镜像缺少简中包：" $0 > "/dev/stderr"; missing=1
  }
  END {exit missing}' "$manifest" "$package_conf"
mkdir "$output"

# 从同次构建的仓库求解依赖；离线安装时不混用其他内核 ABI 的软件源。
# 仅发布项目明确请求的可选包及其依赖，不打包其他 profile 或默认模块。
mapfile -t requested < <(sed -nE 's/^[[:space:]]*([A-Za-z0-9_.+@-]+)=m[[:space:]]*(#.*)?$/\1/p' "$package_conf")
[ "${#requested[@]}" -gt 0 ]
"$apk" fetch --recursive --link --no-network --arch "$arch" --keys-dir "$build" \
  --repositories-file /dev/null --repository "file://$repo/packages.adb" \
  --output "$output" "${requested[@]}"

while read -r name _ version; do
  rm -f -- "$output/$name-$version.apk"
done < "$manifest"

(
  cd "$output"
  for package in "${requested[@]}"; do
    compgen -G "$package-[0-9]*.apk" >/dev/null || {
      echo "未找到同次构建的可选软件包：$package" >&2
      exit 1
    }
  done
  # OpenWrt APK 本体未单签；已从签名的原索引下载并核验包摘要。
  # 新索引重新签名，路由器安装时仍须信任该构建的公钥。
  "$apk" mkndx --allow-untrusted --keys-dir "$build" --sign "$build/private-key.pem" \
    --output packages.adb ./*.apk
  sha256sum packages.adb ./*.apk > sha256sums
  sha256sum -c sha256sums
)
