#!/bin/bash
set -e -o pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/usr/games:/usr/local/games:/snap/bin"
export GOPROXY="${GOPROXY:-https://goproxy.cn,direct}"

REPO_URL="${REPO_URL:-https://github.com/immortalwrt/immortalwrt.git}"
REPO_BRANCH="${REPO_BRANCH:-openwrt-25.12}"
REPO_COMMIT="${REPO_COMMIT:-4fc16f2985a358bd43bb522e43f05395fcbd6ed5}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OPENWRT_DIR="${OPENWRT_DIR:-$SCRIPT_DIR/openwrt}"
ARTIFACT_DIR="${ARTIFACT_DIR:-$SCRIPT_DIR/artifacts}"
JOBS="${JOBS:-2}"
DOWNLOAD_JOBS="${DOWNLOAD_JOBS:-8}"
BUILD_TARGET="${BUILD_TARGET:-${BUILD_PROFILE:-}}"

if ! [[ "$BUILD_TARGET" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || [ "$BUILD_TARGET" = all ]; then
  echo '请用 BUILD_TARGET 指定一个已确认的设备 profile。' >&2
  exit 2
fi

clone_openwrt() {
  if [ -d "$OPENWRT_DIR/.git" ]; then
    echo "使用已有源码树：$OPENWRT_DIR"
    return
  fi

  git init "$OPENWRT_DIR"
  git -C "$OPENWRT_DIR" remote add origin "$REPO_URL"
  git -C "$OPENWRT_DIR" fetch --depth=1 origin "$REPO_COMMIT"
  git -C "$OPENWRT_DIR" checkout --detach FETCH_HEAD
}

echo "========================================="
echo "  ImmortalWrt MT798x 25.12 编译"
echo "  源码: $REPO_URL $REPO_BRANCH"
echo "  开始时间: $(date)"
echo "========================================="

clone_openwrt

actual_commit="$(git -C "$OPENWRT_DIR" rev-parse HEAD)"
if [ "$actual_commit" != "$REPO_COMMIT" ]; then
  echo "源码提交为 $actual_commit，尚未审查；预期 $REPO_COMMIT" >&2
  exit 1
fi

cd "$OPENWRT_DIR"
bash "$SCRIPT_DIR/01_prepare.sh"
bash "$SCRIPT_DIR/scripts/validate_fur602.sh" .

branch_artifacts="$ARTIFACT_DIR/$BUILD_TARGET"
mkdir -p "$ARTIFACT_DIR"
mkdir "$branch_artifacts"

target="$BUILD_TARGET"
profiles="$BUILD_TARGET"
(
  echo ""
  echo "========== $target =========="
  echo "开始时间: $(date)"

  bash "$SCRIPT_DIR/05_validate_profile.sh" "$profiles"
  bash "$SCRIPT_DIR/04_make_profile_config.sh" "$profiles" .config
  bash "$SCRIPT_DIR/02_add_package.sh"
  make defconfig
  bash "$SCRIPT_DIR/06_validate_target_config.sh" "$profiles"
  bash "$SCRIPT_DIR/03_validate_packages.sh"

  make download -j"$DOWNLOAD_JOBS"
  image_dir="$(mktemp -d "$OPENWRT_DIR/.images-$target.XXXXXX")"
  trap 'rm -rf -- "$image_dir"' EXIT
  make -j"$JOBS" BIN_DIR="$image_dir"

  profile_artifact_dir="$branch_artifacts"
  profile_install_dir="$branch_artifacts/install"
  mkdir "$profile_install_dir"
  find "$image_dir" -maxdepth 1 -type f \
    \( -name "*-${target}-*factory*" -o -name "*-${target}-*sysupgrade*" -o -name "*-${target}.manifest" \) \
    -exec cp -f {} "$profile_artifact_dir/" \;
  (
    cd "$profile_artifact_dir"
    find . -maxdepth 1 -type f ! -name sha256sums -printf '%P\0' | sort -z | xargs -0 sha256sum > sha256sums
  )

  shopt -s nullglob
  sysupgrade=("$profile_artifact_dir"/*-sysupgrade.*)
  manifests=("$profile_artifact_dir"/*.manifest)
  if [ "${#sysupgrade[@]}" -eq 0 ] || [ "${#manifests[@]}" -ne 1 ]; then
    echo "没有找到 $target 的 sysupgrade 或唯一的 manifest" >&2
    exit 1
  fi
  bash "$SCRIPT_DIR/scripts/package_proxy_addons.sh" . "${manifests[0]}" "$branch_artifacts/proxy-addon"

  find "$image_dir" -maxdepth 1 -type f -name "*-${target}-*" \
    \( -name '*initramfs*' -o -name '*recovery*' -o -name '*preloader*' -o -name '*bl31*' -o -name '*fip*' -o -name '*gpt*' \) \
    -exec cp -f {} "$profile_install_dir/" \;
  if find "$profile_install_dir" -maxdepth 1 -type f | grep -q .; then
    cat > "$profile_install_dir/README-install.zh-CN.txt" <<'EOF'
这个目录只用于新刷、救援或更换启动链。
日常升级请使用普通目录里的 sysupgrade 文件，不要随便刷 preloader、FIP、GPT 或 recovery。
刷写启动链前必须备份原厂分区，尤其是 Factory/factory 校准分区。
EOF
    (
      cd "$profile_install_dir"
      find . -maxdepth 1 -type f ! -name sha256sums -printf '%P\0' | sort -z | xargs -0 sha256sum > sha256sums
    )
  else
    rmdir "$profile_install_dir"
  fi

  echo "完成 $target：$branch_artifacts"
)

echo ""
echo "========================================="
echo "  全部完成：$(date)"
echo "========================================="
find "$branch_artifacts" -type f | sort
du -sh "$branch_artifacts"
