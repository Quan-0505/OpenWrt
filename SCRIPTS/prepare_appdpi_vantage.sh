#!/usr/bin/env bash
set -euo pipefail
mode=${1:-prepare}
appdpi_ref=563b39e0593db241a96e550f9bb7405893e5fa64
vantage_ref=c17fd6bc6369f9ba9a4d917eeaf8e1c909ddef78
if [[ "$mode" == config ]]; then
    for package in appdpi appdpi-rulepack appdpi-urlpack appdpi-cdn appdpi-geoip-ip2region-v4 appdpi-geoip-ip2region-v6 appdpi-geoip-qqwry appdpi-geoip-zxipv6wry luci-app-appdpi luci-i18n-appdpi-zh-cn luci-theme-vantage luci-i18n-vantage-theme-zh-cn; do
        sed -i "/^CONFIG_PACKAGE_${package}=/d; /^# CONFIG_PACKAGE_${package} is not set$/d" .config
        printf 'CONFIG_PACKAGE_%s=y\n' "$package" >> .config
    done
    exit 0
fi
source_dir="${APPDPI_SOURCE_DIR:-$(cd .. && pwd)/panabit-appdpi-source}"
source_dir="$(realpath -m "$source_dir")"
theme_dir="${VANTAGE_SOURCE_DIR:-$(cd .. && pwd)/vantage-source}"
fetch_source() {
    local directory=$1 url=$2 revision=$3
    if [[ ! -d "$directory/.git" ]]; then git init -q "$directory"; git -C "$directory" remote add origin "$url"; fi
    git -C "$directory" fetch -q --depth 1 origin "$revision"
    git -C "$directory" checkout -q --detach FETCH_HEAD
    test "$(git -C "$directory" rev-parse HEAD)" = "$revision"
}
if [[ "${APPDPI_ARCHIVE_REVISION:-}" == "$appdpi_ref" ]] && [[ ! -e "$source_dir/.git" ]]; then
    test -f "$source_dir/openwrt/appdpi/Makefile"
elif [[ -d "$source_dir/.git" ]] && [[ "$(git -C "$source_dir" rev-parse HEAD)" = "$appdpi_ref" ]]; then
    :
else
    fetch_source "$source_dir" https://github.com/SuLingGG/panabit-appdpi.git "$appdpi_ref"
fi
if [[ ! -d "$theme_dir/.git" ]] || [[ "$(git -C "$theme_dir" rev-parse HEAD)" != "$vantage_ref" ]]; then
    fetch_source "$theme_dir" https://github.com/anothaDev/luci-theme-vantage.git "$vantage_ref"
fi
# The engine download must match the package definitions and bundled rulepack.
sed -i "s/^PKG_SOURCE_VERSION:=HEAD\$/PKG_SOURCE_VERSION:=$appdpi_ref/" "$source_dir/openwrt/appdpi/Makefile"
sed -i "s/^APPDPI_VERSION:=.*/APPDPI_VERSION:=2026.12.16/; s/^APPDPI_RELEASE:=.*/APPDPI_RELEASE:=1001/" "$source_dir/openwrt/appdpi/Makefile"
# Source builds of OpenWrt 25.12 use the libgcc package name.
sed -i 's/+libgcc1\>/+libgcc/' "$source_dir/openwrt/appdpi/Makefile"
test -s "$source_dir/rules/panabit.rulepack"
test -s "$source_dir/rules/panabit.urlpack"
# These upstream text datasets use CRLF, but the package magic checks require LF.
sed -i 's/\r$//' "$source_dir/rules/panabit.rulepack" "$source_dir/rules/panabit.urlpack"
theme_makefile="$theme_dir/luci-theme-vantage/Makefile"
# This pinned 1.3.2 changeset still declares 1.3.1 in the package recipe.
sed -i 's/^PKG_VERSION:=1\.3\.1$/PKG_VERSION:=1.3.2/' "$theme_makefile"
grep -Fxq 'PKG_VERSION:=1.3.2' "$theme_makefile"
test -s "$theme_dir/luci-theme-vantage/po/zh_Hans/vantage-theme.po"
mkdir -p package
ln -sfn "$source_dir/openwrt" package/appdpi
ln -sfn "$theme_dir/luci-theme-vantage" package/luci-theme-vantage

# The pinned export contains CRLF shell scripts, which dash cannot parse.
find "$source_dir/scripts" -type f -name '*.sh' -exec sed -i 's/\r$//' {} +
sed -i 's/\r$//' "$source_dir/openwrt/appdpi/files/appdpi.init"
sh "$source_dir/scripts/gen-cdn-data.sh" "$source_dir/openwrt/appdpi-cdn/files"

mkdir -p package/base-files/files/usr/share/licenses/appdpi
cp "$source_dir/LICENSE" package/base-files/files/usr/share/licenses/appdpi/LICENSE

# Reuse this exact checkout when compiling the engine, including private sources.
if [[ -n "${GITHUB_ENV:-}" ]]; then
    printf 'APPDFI_SRC_DIR=%s\nAPPDFI_BUILD=%s\n' "$source_dir" "$appdpi_ref" >> "$GITHUB_ENV"
fi
