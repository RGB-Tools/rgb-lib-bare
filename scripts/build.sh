#!/usr/bin/env bash
# Build the rgb-lib napi-rs crate for a Bare host and stage the addon in its
# platform package, in platforms/<package>/ (from template/), linked into
# node_modules so the main package loads it.
#
# The desktop targets each have their own package, @rgb-tools/rgb-lib-bare-
# <target>, and are built via @napi-rs/cli, which also generates the type
# definitions (index.d.ts, put at the package root) from the #[napi]
# annotations and doc comments. The mobile targets go in one package per
# operating system, @rgb-tools/rgb-lib-bare-android and -ios, with a prebuild
# per host, and are built with plain cargo: they don't need the type
# definitions, and the napi CLI's Android setup only supports arm64 and arm
#
# Usage: build.sh [--cross] [<target>]
#
#   <target>  one of linux-x64, linux-arm64, darwin-x64, darwin-arm64,
#             win32-x64 (default: the host), android-arm64, android-x64,
#             ios-arm64, ios-arm64-simulator, or android / ios for all the
#             hosts of that package
#   --cross   desktop targets only: cross-compile via napi's --cross-compile:
#             cargo-zigbuild (needs zig on PATH) for linux and darwin,
#             cargo-xwin for win32. CI uses it for the linux targets, so the
#             addon links against an older glibc than the one of the build
#             machine
#
# The android targets need the Android NDK, found via ANDROID_NDK_LATEST_HOME,
# ANDROID_NDK_HOME or ANDROID_NDK_ROOT, or as the newest version in the ndk
# directory of the Android SDK (ANDROID_HOME or ANDROID_SDK_ROOT). The ios
# targets build on macOS, with Xcode

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
NAPI_DIR="$PKG_DIR/rgb-lib/bindings/napi"
NAPI_CLI="$PKG_DIR/node_modules/.bin/napi"

TEMPLATE_DIR="$PKG_DIR/template"

# the minimum OS versions of the mobile targets: the ones of Bare (its Android
# runtime targets API 29) and of bare-link (which links the addons into iOS
# apps)
ANDROID_API=29
IOS_MIN_VERSION=15.0

ANDROID_HOSTS=(android-arm64 android-x64)
IOS_HOSTS=(ios-arm64 ios-arm64-simulator)

usage() {
  echo "usage: $0 [--cross] [linux-x64|linux-arm64|darwin-x64|darwin-arm64|win32-x64|android-arm64|android-x64|android|ios-arm64|ios-arm64-simulator|ios]" >&2
  exit 1
}

die() {
  echo "[build] $*" >&2
  exit 1
}

cross=0
target=""
for arg in "$@"; do
  case "$arg" in
    --cross) cross=1 ;;
    -*) usage ;;
    *)
      [ -z "$target" ] || usage
      target="$arg"
      ;;
  esac
done

# a whole mobile package: build each of its hosts
case "$target" in
  android|ios)
    [ "$cross" -eq 0 ] || die "--cross is only for the desktop targets"
    if [ "$target" = android ]; then hosts=("${ANDROID_HOSTS[@]}"); else hosts=("${IOS_HOSTS[@]}"); fi
    for host in "${hosts[@]}"; do
      bash "$0" "$host"
    done
    exit 0
    ;;
esac

# the Bare host of this machine: the default target, and the one whose addon
# can be loaded here
case "$(uname -s)" in
  Linux) platform="linux" ;;
  Darwin) platform="darwin" ;;
  MINGW*|MSYS*|CYGWIN*) platform="win32" ;;
  *) platform="" ;;
esac
case "$(uname -m)" in
  x86_64|amd64) arch="x64" ;;
  aarch64|arm64) arch="arm64" ;;
  *) arch="" ;;
esac
host=""
if [ -n "$platform" ] && [ -n "$arch" ]; then
  host="${platform}-${arch}"
fi
if [ -z "$target" ]; then
  [ -n "$host" ] || die "Unsupported host: $(uname -s) $(uname -m)"
  target="$host"
fi

# Bare host -> Rust target triple, and the platform package of the host
mobile=0
case "$target" in
  linux-x64) triple="x86_64-unknown-linux-gnu" ;;
  linux-arm64) triple="aarch64-unknown-linux-gnu" ;;
  darwin-x64) triple="x86_64-apple-darwin" ;;
  darwin-arm64) triple="aarch64-apple-darwin" ;;
  win32-x64) triple="x86_64-pc-windows-msvc" ;;
  android-arm64) triple="aarch64-linux-android"; mobile=1 ;;
  android-x64) triple="x86_64-linux-android"; mobile=1 ;;
  ios-arm64) triple="aarch64-apple-ios"; mobile=1 ;;
  ios-arm64-simulator) triple="aarch64-apple-ios-sim"; mobile=1 ;;
  *)
    echo "[build] Unsupported target: $target" >&2
    usage
    ;;
esac
if [ "$mobile" -eq 1 ]; then
  [ "$cross" -eq 0 ] || die "--cross is only for the desktop targets"
  package="${target%%-*}"
else
  package="$target"
fi

# strip the symbol table from the addon. Not via napi's --strip, which passes
# -s to the linker: rustc's default release profile (strip = "debuginfo") adds
# --strip-debug after it, and lld honors the last of the two
export CARGO_PROFILE_RELEASE_STRIP="${CARGO_PROFILE_RELEASE_STRIP:-symbols}"

# The cargo features of all builds. Without the default dyn-symbols feature,
# the addon leaves the Node-API symbols for the dynamic linker to resolve
# against the host when it's loaded, like any Bare addon, instead of looking
# them up at runtime in the host executable, which fails when Bare is embedded
# as a library (bare-kit, as in mobile apps)
features=(--no-default-features --features all)

# the Android NDK: the first of the environment variables naming an existing
# directory, else the newest NDK of the Android SDK
find_ndk() {
  local var dir sdk
  for var in ANDROID_NDK_LATEST_HOME ANDROID_NDK_HOME ANDROID_NDK_ROOT; do
    dir="${!var:-}"
    if [ -n "$dir" ] && [ -d "$dir" ]; then
      echo "$dir"
      return
    fi
  done
  for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}"; do
    if [ -n "$sdk" ] && [ -d "$sdk/ndk" ]; then
      dir="$(find "$sdk/ndk" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -n 1)"
      if [ -n "$dir" ]; then
        echo "$dir"
        return
      fi
    fi
  done
  die "Android NDK not found: set ANDROID_NDK_HOME"
}

# the cargo setup of a mobile target; sets link_args, the linker arguments of
# the addon (not of its dependencies, so they're passed via cargo rustc rather
# than RUSTFLAGS)
setup_android() {
  local ndk host_tag toolchain clang triple_var triple_env shims tool
  ndk="$(find_ndk)"
  case "$(uname -s)" in
    Linux) host_tag="linux-x86_64" ;;
    Darwin) host_tag="darwin-x86_64" ;;
    *) die "Android targets build on Linux or macOS" ;;
  esac
  toolchain="$ndk/toolchains/llvm/prebuilt/$host_tag"
  clang="$toolchain/bin/$triple$ANDROID_API-clang"
  [ -x "$clang" ] || die "NDK compiler missing: $clang"
  echo "[build] ndk=$ndk api=$ANDROID_API"

  triple_var="$(echo "$triple" | tr 'a-z-' 'A-Z_')"
  triple_env="${triple//-/_}"
  export "CARGO_TARGET_${triple_var}_LINKER=$clang"
  export "CC_${triple_env}=$clang"
  export "CXX_${triple_env}=$clang++"
  export "AR_${triple_env}=$toolchain/bin/llvm-ar"
  export "RANLIB_${triple_env}=$toolchain/bin/llvm-ranlib"
  # OpenSSL (vendored by rgb-lib on Android) looks for the NDK, and for the
  # binutils prefixed by the target triple, which recent NDKs don't have
  export ANDROID_NDK_ROOT="$ndk" ANDROID_NDK_HOME="$ndk"
  shims="$NAPI_DIR/target/ndk-shims/$triple"
  mkdir -p "$shims"
  for tool in ar nm objcopy objdump ranlib readelf strip; do
    ln -sf "$toolchain/bin/llvm-$tool" "$shims/$triple-$tool"
  done
  export PATH="$shims:$toolchain/bin:$PATH"

  # 16 KB pages, which Google Play requires (NDK r28 and later default to it)
  link_args=(-C "link-arg=-Wl,-z,max-page-size=16384")
}

setup_ios() {
  [ "$(uname -s)" = Darwin ] || die "iOS targets build on macOS, with Xcode"
  export IPHONEOS_DEPLOYMENT_TARGET="${IPHONEOS_DEPLOYMENT_TARGET:-$IOS_MIN_VERSION}"
  echo "[build] iphoneos deployment target=$IPHONEOS_DEPLOYMENT_TARGET"
  # leave the Node-API symbols for the dynamic linker, as napi-build does on
  # macOS (but not on iOS), and cmake-bare for Bare's addons
  link_args=(-C "link-arg=-Wl,-undefined,dynamic_lookup")
}

platform_pkg="@rgb-tools/rgb-lib-bare-$package"
platform_dir="$PKG_DIR/platforms/$package"
# the addon name Bare derives from the package name
addon_name="rgb-tools__rgb-lib-bare-$package"
dts_src="$NAPI_DIR/index.d.ts"

echo "[build] target=$target triple=$triple package=$platform_pkg"

if [ "$mobile" -eq 1 ]; then
  case "$target" in
    android-*) setup_android; lib="librgb_lib_napi.so" ;;
    ios-*) setup_ios; lib="librgb_lib_napi.dylib" ;;
  esac
  target_dir="$(cargo metadata --manifest-path "$NAPI_DIR/Cargo.toml" --no-deps --format-version 1 |
    node -p 'JSON.parse(require("fs").readFileSync(0, "utf8")).target_directory')"
  addon_src="$target_dir/$triple/release/$lib"
  rm -f "$addon_src"
  cargo_args=(rustc --release --lib "${features[@]}" --target "$triple"
    --manifest-path "$NAPI_DIR/Cargo.toml" -- "${link_args[@]}")
  echo "[build] cargo ${cargo_args[*]}"
  cargo "${cargo_args[@]}"
else
  if [ ! -x "$NAPI_CLI" ]; then
    echo "[build] @napi-rs/cli not found at $NAPI_CLI" >&2
    echo "[build] run 'npm install' from $PKG_DIR first" >&2
    exit 1
  fi
  napi_config="$SCRIPT_DIR/napi-build.json"
  # on Windows (Git Bash), give node a Windows path rather than an MSYS one
  if command -v cygpath >/dev/null 2>&1; then
    napi_config="$(cygpath -m "$napi_config")"
  fi
  napi_args=(build --release "${features[@]}" --no-js
    --target "$triple" --package-json-path "$napi_config")
  if [ "$cross" -eq 1 ]; then
    napi_args+=(--cross-compile)
  fi
  addon_src="$NAPI_DIR/rgb-lib-napi.node"
  # don't stage a stale addon if the build doesn't produce one
  rm -f "$addon_src"
  echo "[build] napi ${napi_args[*]}"
  (cd "$NAPI_DIR" && "$NAPI_CLI" "${napi_args[@]}")
  [ -f "$dts_src" ] || die "expected types missing: $dts_src"
fi

[ -f "$addon_src" ] || die "expected addon missing: $addon_src"

version="$(cd "$PKG_DIR" && node -p "require('./package.json').version")"

# the platform package, from the template. A mobile package holds the
# prebuilds of all the hosts of its operating system: keep the ones of the
# other hosts
if [ "$mobile" -eq 1 ]; then
  rm -rf "$platform_dir/prebuilds/$target"
else
  rm -rf "$platform_dir"
fi
mkdir -p "$platform_dir/prebuilds/$target"
for file in package.json index.js README.md; do
  sed -e "s/%PLATFORM%/$package/g" -e "s/%VERSION%/$version/g" \
    -e "s/%OS%/${target%%-*}/g" -e "s/%CPU%/${target#*-}/g" \
    "$TEMPLATE_DIR/$file" > "$platform_dir/$file"
done
# the mobile packages are installed explicitly, to build apps (on any
# platform): no os and cpu, for npm to install them anywhere
if [ "$mobile" -eq 1 ]; then
  node -e '
    const fs = require("fs")
    const file = process.argv[1]
    const pkg = JSON.parse(fs.readFileSync(file, "utf8"))
    delete pkg.os
    delete pkg.cpu
    fs.writeFileSync(file, JSON.stringify(pkg, null, 2) + "\n")
  ' "$platform_dir/package.json"
fi
cp "$PKG_DIR/LICENSE" "$platform_dir/LICENSE"
cp "$addon_src" "$platform_dir/prebuilds/$target/${addon_name}.bare"
if [ "$mobile" -eq 0 ]; then
  cp "$dts_src" "$PKG_DIR/index.d.ts"
fi

# link the platform package into node_modules, replacing any installed one, so
# the main package (and the smoke test and example) load the addon just built
link="$PKG_DIR/node_modules/$platform_pkg"
mkdir -p "$(dirname "$link")"
rm -rf "$link"
ln -s "../../platforms/$package" "$link"

echo "[build] staged: $platform_dir/prebuilds/$target ($platform_pkg@$version)"
echo "[build] linked: $link"
if [ "$mobile" -eq 0 ]; then
  echo "[build] staged: $PKG_DIR/index.d.ts"
fi

# list the exports of the addon in the main package's index.js, so that ES
# modules can import them by name. This loads the addon, so only for the host
if [ "$target" = "$host" ]; then
  (cd "$PKG_DIR" && npx --no-install bare scripts/update-index-exports.js)
fi
