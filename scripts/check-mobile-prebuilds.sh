#!/usr/bin/env bash
# Check the prebuilds of a mobile platform package (platforms/android or
# platforms/ios), which can't be loaded on the build machine: their
# architecture, the minimum OS version, the page size on Android, and that they
# leave the Node-API symbols for the dynamic linker to resolve (built without
# napi-rs's dyn-symbols).
#
# Usage: check-mobile-prebuilds.sh android|ios
#
# The android prebuilds are checked with readelf (binutils or llvm-readelf),
# the ios ones with Xcode's tools, on macOS

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PKG_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

ANDROID_API=29
IOS_MIN_VERSION=15.0

package="${1:-}"
case "$package" in
  android) hosts=(android-arm64 android-x64) ;;
  ios) hosts=(ios-arm64 ios-arm64-simulator) ;;
  *)
    echo "usage: $0 android|ios" >&2
    exit 1
    ;;
esac

failed=0
fail() {
  echo "  FAIL: $*" >&2
  failed=1
}

readelf_cmd() {
  if command -v readelf >/dev/null 2>&1; then
    readelf "$@"
  else
    llvm-readelf "$@"
  fi
}

check_android() {
  local file="$1" host="$2" machine align api
  case "$host" in
    android-arm64) machine="AArch64" ;;
    android-x64) machine="Advanced Micro Devices X86-64" ;;
  esac
  grep -q "Machine: *$machine" <<< "$(readelf_cmd -hW "$file")" ||
    fail "not an $machine binary"
  # the alignment of each LOAD segment must be at least 16 KB
  while read -r align; do
    if [ $((align)) -lt 16384 ]; then
      fail "LOAD segment aligned to $align, not 16 KB"
    fi
  done < <(readelf_cmd -lW "$file" | awk '$1 == "LOAD" { print $NF }')
  # the API level the NDK's crt objects record in the .note.android.ident
  # section: a 32-bit little-endian integer at the start of the description,
  # after the note header (3 words) and its name ("Android\0", 2 words)
  api="$(readelf_cmd -x .note.android.ident "$file" 2>/dev/null |
    awk '/^ *0x/ { printf "%s", $2 $3 $4 $5 }' | cut -c41-48)"
  if [ -n "$api" ]; then
    api=$((16#${api:6:2}${api:4:2}${api:2:2}${api:0:2}))
    [ "$api" -eq "$ANDROID_API" ] || fail "built for API $api, not $ANDROID_API"
    echo "  API level $api"
  else
    fail "no .note.android.ident section"
  fi
  grep -q '^napi_create_object$' \
    <<< "$(readelf_cmd --dyn-syms -W "$file" | awk '$7 == "UND" { print $8 }')" ||
    fail "napi_create_object is not left undefined (built with dyn-symbols?)"
}

check_ios() {
  local file="$1" host="$2" platform build
  case "$host" in
    ios-arm64) platform="IOS" ;;
    ios-arm64-simulator) platform="IOSSIMULATOR" ;;
  esac
  [ "$(lipo -archs "$file")" = "arm64" ] || fail "not an arm64 binary"
  build="$(xcrun vtool -show-build "$file")"
  grep -q "platform $platform\$" <<< "$build" || fail "not built for $platform"
  grep -q "minos $IOS_MIN_VERSION\$" <<< "$build" ||
    fail "minimum version is not $IOS_MIN_VERSION"
  grep -q '^_napi_create_object$' <<< "$(nm -u "$file")" ||
    fail "napi_create_object is not left undefined (built with dyn-symbols?)"
}

for host in "${hosts[@]}"; do
  file="$PKG_DIR/platforms/$package/prebuilds/$host/rgb-tools__rgb-lib-bare-$package.bare"
  echo "$host: $file"
  if [ ! -f "$file" ]; then
    fail "missing"
    continue
  fi
  "check_$package" "$file" "$host"
done

if [ "$failed" -ne 0 ]; then
  echo "[check] $package prebuilds: FAILED" >&2
  exit 1
fi
echo "[check] $package prebuilds: OK"
