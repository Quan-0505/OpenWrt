#!/usr/bin/env bash
set -Eeuo pipefail
trap 'printf "DaeNext build failed at line %s: %s\n" "$LINENO" "$BASH_COMMAND" >&2' ERR

# Run from the firmware repository root after OpenWrt toolchain/install.
ROOT=$(pwd)
DAED_REF=d9512df3a05390d3d65d0058ce77b714011fab79
DAED_VERSION=3.3.0
arch=${1:?Specify aarch64 or x86_64}
case "$arch" in
  aarch64|x86_64) ;;
  *) echo "Unsupported architecture: $arch" >&2; exit 1 ;;
esac
TARGET="$arch-unknown-linux-musl"
OUTPUT_ROOT="${DAENEXT_BUILD_ROOT:-$ROOT}"
mkdir -p "$OUTPUT_ROOT"
DEST="$ROOT/openwrt/package/new/daed/source-built"

release_repo="$OUTPUT_ROOT/rust-daed-source"
prepared="$OUTPUT_ROOT/rust-daed-$DAED_VERSION"
(
  flock 9
  if [[ ! -d "$release_repo/.git" ]]; then
    git init -q "$release_repo"
    git -C "$release_repo" fetch --depth 1 https://github.com/Quan-0505/rust-daed.git "$DAED_REF"
    git -C "$release_repo" checkout -q --detach FETCH_HEAD
  fi
  test "$(git -C "$release_repo" rev-parse HEAD)" = "$DAED_REF"
  git -C "$release_repo" diff --exit-code HEAD -- source patches scripts

  if [[ ! -f "$prepared/prepared-revision" ]]; then
    temp=$(mktemp -d "$OUTPUT_ROOT/.rust-daed-prepare.XXXXXX")
    trap 'rm -rf -- "$temp"' EXIT
    python3 "$release_repo/scripts/prepare-sources.py" "$temp/ui"
    cmp "$temp/ui/DaeNext/crates/dae-outbound-core/src/sticky.rs" "$release_repo/source/sticky.rs"
    # Upstream DaeNext v3.3.0 already defines RTA_VIA for musl; apply only the cross-compile fix.
    grep -Fq 'const RTA_VIA: u16 = 18;' "$temp/ui/DaeNext/crates/dae-netutil/src/rtnetlink.rs"
    git -C "$temp/ui/DaeNext" apply "$ROOT/PATCH/daed-pkg/boringssl-library-only.patch"
    pnpm --dir "$temp/ui" install --frozen-lockfile
    node -e 'const fs = require("node:fs"); const [path, version] = process.argv.slice(1); const p = JSON.parse(fs.readFileSync(path)); p.version = version; fs.writeFileSync(path, JSON.stringify(p, null, 2) + "\n");' \
      "$temp/ui/apps/web/package.json" "$DAED_VERSION"
    pnpm --dir "$temp/ui" --filter daed build
    pnpm --dir "$temp/ui" --filter daed test
    python3 "$release_repo/scripts/inject-openwrt-embed.py" "$temp/ui/apps/web/dist"
    python3 "$ROOT/SCRIPTS/verify_daenext_assets.py" "$temp/ui/apps/web/dist"
    mkdir "$temp/geo"
    for name in geoip geosite; do
      curl -fLsS --connect-timeout 15 --max-time 120 --retry 2 \
        "https://cdn.jsdelivr.net/gh/Loyalsoldier/v2ray-rules-dat@release/$name.dat" -o "$temp/geo/$name.dat" ||
      curl -fLsS --connect-timeout 15 --max-time 120 --retry 2 \
        "https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/$name.dat" -o "$temp/geo/$name.dat"
      test -s "$temp/geo/$name.dat"
    done
    printf '%s\n' "$DAED_REF" > "$temp/prepared-revision"
    mv -T "$temp" "$prepared"
  fi
  test "$(cat "$prepared/prepared-revision")" = "$DAED_REF"
) 9>"$OUTPUT_ROOT/.rust-daed-prepare.lock"

read -r version CORE_REF WEB_REF < <(python3 -c '
import json, sys
with open(sys.argv[1], encoding="utf-8") as stream:
    config = json.load(stream)
print(config["version"], config["core"]["revision"], config["ui"]["revision"])
' "$release_repo/source/upstream.json")
test "$version" = "$DAED_VERSION"
test "$(git -C "$prepared/ui/DaeNext" rev-parse HEAD)" = "$CORE_REF"
test "$(git -C "$prepared/ui" rev-parse HEAD)" = "$WEB_REF"
cmp "$prepared/ui/DaeNext/crates/dae-outbound-core/src/sticky.rs" "$release_repo/source/sticky.rs"

source "$ROOT/SCRIPTS/daenext_toolchain.sh"
export STAGING_DIR="$ROOT/openwrt/staging_dir"
export PATH="$(dirname "$GCC"):$PATH"
target_var="${TARGET//-/_}"
export "CARGO_TARGET_${target_var^^}_LINKER=$GCC"
export "CC_$target_var=$GCC" "CXX_$target_var=${PREFIX}g++" "AR_$target_var=${PREFIX}ar"
export BORING_BSSL_SYSROOT="$SYSROOT"
export "BINDGEN_EXTRA_CLANG_ARGS_$target_var=--sysroot=$SYSROOT -isystem $TARGET_INCLUDE"
export RUSTFLAGS='-C target-cpu=generic -C target-feature=+crt-static'
export CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}"
export CARGO_PROFILE_RELEASE_LTO=false
export CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1
export CARGO_TARGET_DIR="$OUTPUT_ROOT/rust-daed-target-$arch"
export DAE_DAEMON_VERSION="daed rust-native product version=v$DAED_VERSION rust-daed=$DAED_REF core=$CORE_REF ui=$WEB_REF target=$TARGET"
(
  cd "$prepared/ui/DaeNext"
  rustc --version
  rustup target add "$TARGET"
  cargo build --locked --release --target "$TARGET" -p dae-daemon --bin daed
  git diff --exit-code -- Cargo.lock
)
BIN="$CARGO_TARGET_DIR/$TARGET/release/daed"
file "$BIN"
case "$arch" in
  aarch64) machine=AArch64; run=(qemu-aarch64) ;;
  x86_64) machine='Advanced Micro Devices X86-64'; run=() ;;
esac
"${PREFIX}readelf" -h "$BIN" | grep -F "$machine"
if "${PREFIX}readelf" -l "$BIN" | grep INTERP; then
  echo 'Refusing a dynamically linked daemon in the OpenWrt image' >&2
  exit 1
fi
"${run[@]}" "$BIN" --version | tee "$ROOT/daenext-version.txt"
for revision in "version=v$DAED_VERSION" "$DAED_REF" "$CORE_REF" "$WEB_REF"; do
  grep -Fq "$revision" "$ROOT/daenext-version.txt"
done

web_dist="$prepared/ui/apps/web/dist"
rm -rf "$DEST"
install -Dm755 "$BIN" "$DEST/usr/bin/daed"
"${PREFIX}strip" "$DEST/usr/bin/daed"
install -Dm755 "$ROOT/PATCH/daed-pkg/daed/daed.init" "$DEST/etc/init.d/daed"
mkdir -p "$DEST/etc/config" "$DEST/etc/daed" "$DEST/usr/share/daed/web"
printf "config daed 'main'\n\toption enabled '1'\n" > "$DEST/etc/config/daed"
cp -a "$web_dist/." "$DEST/usr/share/daed/web/"
cp -p "$prepared/geo/"*.dat "$DEST/usr/share/daed/"
install -Dm644 "$release_repo/source/luci/menu-luci-app-daed.json" "$DEST/usr/share/luci/menu.d/luci-app-daed.json"
install -Dm644 "$release_repo/source/luci/acl-luci-app-daed.json" "$DEST/usr/share/rpcd/acl.d/luci-app-daed.json"
install -Dm644 "$release_repo/source/luci/view-daed-console.js" "$DEST/www/luci-static/resources/view/daed/console.js"
install -Dm644 "$release_repo/source/luci/view-daed-index.js" "$DEST/www/luci-static/resources/view/daed/index.js"
python3 "$ROOT/SCRIPTS/verify_daenext_assets.py" "$DEST/usr/share/daed/web"
printf 'rust_daed=%s\ncore=%s\nweb=%s\nweb_version=%s\ntarget=%s\n' \
  "$DAED_REF" "$CORE_REF" "$WEB_REF" "$DAED_VERSION" "$TARGET" > "$DEST/usr/share/daed/source-revisions"
(cd "$release_repo" && sha256sum patches/*.patch source/sticky.rs) >> "$DEST/usr/share/daed/source-revisions"
(cd "$DEST" && sha256sum usr/bin/daed usr/share/daed/*.dat) >> "$DEST/usr/share/daed/source-revisions"
