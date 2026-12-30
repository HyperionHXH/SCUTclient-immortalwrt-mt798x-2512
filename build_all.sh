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

if [ -z "$BUILD_TARGET" ] || ! [[ "$BUILD_TARGET" =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
  echo '请用 BUILD_TARGET 指定 profile_groups.conf 里的分组、profiles.conf 里的设备 profile，或 all。' >&2
  exit 2
fi

read_groups() {
  awk -F'|' '
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    {
      gsub(/^[ \t]+|[ \t]+$/, "", $1)
      gsub(/^[ \t]+|[ \t]+$/, "", $2)
      gsub(/^[ \t]+|[ \t]+$/, "", $3)
      if ($1 == "" || $2 == "" || $3 == "") { print "profile_groups.conf 行格式无效：" $0 > "/dev/stderr"; exit 1 }
      print $1 "|" $2 "|" $3
    }
  ' "$SCRIPT_DIR/profile_groups.conf"
}

read_profiles() {
  awk -F'|' '
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    {
      gsub(/^[ \t]+|[ \t]+$/, "", $1)
      gsub(/^[ \t]+|[ \t]+$/, "", $2)
      if ($1 == "" || $2 == "") { print "profiles.conf 行格式无效：" $0 > "/dev/stderr"; exit 1 }
      print $1 "|" $2
    }
  ' "$SCRIPT_DIR/profiles.conf"
}

resolve_targets() {
  if [ "$BUILD_TARGET" = "all" ]; then
    read_groups
    return
  fi
  local group_line profile_line
  group_line="$(read_groups | awk -F'|' -v p="$BUILD_TARGET" '$1 == p { print; found=1 } END { if (!found) exit 1 }' || true)"
  if [ -n "$group_line" ]; then
    printf '%s\n' "$group_line"
    return
  fi
  profile_line="$(read_profiles | awk -F'|' -v p="$BUILD_TARGET" '$1 == p { print; found=1 } END { if (!found) exit 1 }' || true)"
  if [ -n "$profile_line" ]; then
    printf '%s|%s|%s\n' "$BUILD_TARGET" "$(printf '%s' "$profile_line" | cut -d'|' -f2)" "$BUILD_TARGET"
    return
  fi
  echo "未知的编译目标：$BUILD_TARGET" >&2
  exit 1
}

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
echo "  目标: $BUILD_TARGET"
echo "  开始时间: $(date)"
echo "========================================="

clone_openwrt

actual_commit="$(git -C "$OPENWRT_DIR" rev-parse HEAD)"
if [ "$actual_commit" != "$REPO_COMMIT" ]; then
  echo "源码提交为 $actual_commit，尚未审查；预期 $REPO_COMMIT" >&2
  exit 1
fi

cd "$OPENWRT_DIR"
export PACKAGE_CONF="${PACKAGE_CONF:-$SCRIPT_DIR/package.conf}"
bash "$SCRIPT_DIR/01_prepare.sh"
bash "$SCRIPT_DIR/scripts/validate_fur602.sh" .

mkdir -p "$ARTIFACT_DIR"
mapfile -t target_lines < <(resolve_targets)
if [ "${#target_lines[@]}" -eq 0 ]; then
  echo "没有可编译的目标" >&2
  exit 1
fi

for target_line in "${target_lines[@]}"; do
  target="$(printf '%s' "$target_line" | cut -d'|' -f1)"
  artifact_subdir="$(printf '%s' "$target_line" | cut -d'|' -f2)"
  profiles="$(printf '%s' "$target_line" | cut -d'|' -f3)"
  branch_artifacts="$ARTIFACT_DIR/$target"
  rm -rf "$branch_artifacts"
  mkdir -p "$branch_artifacts"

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

    mapfile -t profile_list < <(printf '%s\n' "$profiles" | tr ',' ' ' | xargs -n1)
    for profile in "${profile_list[@]}"; do
      find "$image_dir" -maxdepth 1 -type f \
        \( -name "*-${profile}-*factory*" -o -name "*-${profile}-*sysupgrade*" -o -name "*-${profile}.manifest" \) \
        -exec cp -f {} "$branch_artifacts/" \;
    done
    (
      cd "$branch_artifacts"
      find . -maxdepth 1 -type f ! -name sha256sums -printf '%P\0' | sort -z | xargs -0 sha256sum > sha256sums
    )

    shopt -s nullglob
    sysupgrade=("$branch_artifacts"/*-sysupgrade.*)
    manifests=("$branch_artifacts"/*.manifest)
    if [ "${#sysupgrade[@]}" -eq 0 ] || [ "${#manifests[@]}" -eq 0 ]; then
      echo "没有找到 $target 的 sysupgrade 或 manifest" >&2
      exit 1
    fi
    bash "$SCRIPT_DIR/scripts/package_proxy_addons.sh" . "${manifests[0]}" "$branch_artifacts/proxy-addon"

    profile_install_dir="$branch_artifacts/install"
    mkdir -p "$profile_install_dir"
    for profile in "${profile_list[@]}"; do
      find "$image_dir" -maxdepth 1 -type f -name "*-${profile}-*" \
        \( -name '*initramfs*' -o -name '*recovery*' -o -name '*preloader*' -o -name '*bl31*' -o -name '*fip*' -o -name '*gpt*' \) \
        -exec cp -f {} "$profile_install_dir/" \;
    done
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
done

echo ""
echo "========================================="
echo "  全部完成：$(date)"
echo "========================================="
find "$ARTIFACT_DIR" -maxdepth 2 -type f | sort
du -sh "$ARTIFACT_DIR"/*
