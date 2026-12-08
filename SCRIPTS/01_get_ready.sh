#!/bin/bash
set -euo pipefail

scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT

# 这个脚本的作用是从不同的仓库中克隆openwrt相关的代码，并进行一些处理

# 定义一个函数，用来克隆指定的仓库和分支
clone_repo() {
  # 参数1是仓库地址，参数2是分支名，参数3是目标目录
  repo_url=$1
  branch_name=$2
  target_dir=$3
  # 克隆仓库到目标目录，并指定分支名和深度为1
  if [[ -n "${OPENWRT_SOURCE_CACHE:-}" && -d "$OPENWRT_SOURCE_CACHE/$target_dir/.git" ]]; then
    git clone -q --shared "$OPENWRT_SOURCE_CACHE/$target_dir" "$target_dir"
  else
    git clone -b "$branch_name" --depth 1 "$repo_url" "$target_dir"
  fi
}

# 定义一些变量，存储仓库地址和分支名
latest_release=v25.12.6
lede_repo="https://github.com/coolsnowwolf/lede.git"
openwrt_repo="https://github.com/openwrt/openwrt.git"
openwrt_pkg_repo="https://github.com/openwrt/packages.git"
openwrt_add_repo="https://github.com/QiuSimons/OpenWrt-Add.git"

# Shared caches are optional; the selected revisions are still recorded in each tree.
pids=()
clone_repo "$openwrt_repo" "$latest_release" openwrt & pids+=("$!")
clone_repo "$openwrt_repo" openwrt-25.12 openwrt_snap & pids+=("$!")
clone_repo "$lede_repo" master lede & pids+=("$!")
clone_repo "$openwrt_repo" main openwrt_ma & pids+=("$!")
clone_repo "$openwrt_pkg_repo" master openwrt_pkg_ma & pids+=("$!")
clone_repo "$openwrt_add_repo" master OpenWrt-Add & pids+=("$!")
for pid in "${pids[@]}"; do wait "$pid"; done
test "$(git -C openwrt rev-parse HEAD)" = "$(git -C openwrt rev-parse "$latest_release^{commit}")"

# The additive feed retired these two firmware recipes. Keep their last known
# layout independently from the live feed and use only the needed directories.
base_recipe_ref=285881de166563dbcc8fb04d87bde91a8a0a3251
if [[ -n "${OPENWRT_SOURCE_CACHE:-}" && -d "$OPENWRT_SOURCE_CACHE/OpenWrt-Add-base/.git" ]]; then
  git clone -q --shared "$OPENWRT_SOURCE_CACHE/OpenWrt-Add-base" OpenWrt-Add-base
else
  git init -q OpenWrt-Add-base
  git -C OpenWrt-Add-base fetch -q --depth 1 "$openwrt_add_repo" "$base_recipe_ref"
  git -C OpenWrt-Add-base checkout -q --detach FETCH_HEAD
fi
test "$(git -C OpenWrt-Add-base rev-parse HEAD)" = "$base_recipe_ref"

# 进行一些处理
cp -rf openwrt_snap/include/package-pack.mk "$scratch/package-pack.mk.bak"
cp -rf openwrt_snap/include/package.mk "$scratch/package.mk.bak"
cp -rf openwrt_snap/include/kernel.mk "$scratch/kernel.mk.bak"
cp -rf openwrt_snap/scripts/metadata.pm "$scratch/metadata.pm.bak"
cp -rf openwrt/package/libs/toolchain/Makefile "$scratch/Makefile.bak"
cp -rf openwrt/package/system/procd "$scratch/procd.bak"
cp -rf openwrt/package/libs/libubox "$scratch/libubox.bak"
find openwrt/package/* -maxdepth 0 ! -name 'firmware' ! -name 'kernel' ! -name 'base-files' ! -name 'Makefile' -exec rm -rf {} +
rm -rf ./openwrt/package/base-files/files/lib
cp -rf ./openwrt_snap/package/base-files/files/lib ./openwrt/package/base-files/files/
rm -rf ./openwrt_snap/package/firmware ./openwrt_snap/package/kernel ./openwrt_snap/package/base-files ./openwrt_snap/package/Makefile
cp -rf ./openwrt_snap/package/* ./openwrt/package/
cp -rf "$scratch/package-pack.mk.bak" ./openwrt/include/package-pack.mk
cp -rf "$scratch/package.mk.bak" ./openwrt/include/package.mk
cp -rf "$scratch/kernel.mk.bak" ./openwrt/include/kernel.mk
cp -rf "$scratch/metadata.pm.bak" ./openwrt/scripts/metadata.pm
cp -rf "$scratch/Makefile.bak" ./openwrt/package/libs/toolchain/Makefile
cp -rf ./openwrt_snap/feeds.conf.default ./openwrt/feeds.conf.default
rm -rf openwrt/package/system/procd
cp -rf "$scratch/procd.bak" ./openwrt/package/system/procd
rm -rf openwrt/package/libs/libubox
cp -rf "$scratch/libubox.bak" ./openwrt/package/libs/libubox

# 退出脚本
exit 0
