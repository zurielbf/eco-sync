#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
version=7.6.1
archive_name="SmartDeviceLink-$version.xcframework.zip"
expected=4b2b84f6f67aced7e75994311fb0591b22932a6c62b93134c156b1980e1b2399
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
archive="${1:-$HOME/Downloads/$archive_name}"

if [[ $# -eq 0 && ! -f "$archive" ]]; then
  archive="$staging/$archive_name"
  curl --fail --location --silent --show-error \
    "https://github.com/smartdevicelink/sdl_ios/releases/download/$version/$archive_name" \
    --output "$archive"
fi

actual="$(shasum -a 256 < "$archive" | cut -d ' ' -f 1)"
if [[ "$actual" != "$expected" ]]; then
  printf 'La suma SHA-256 del paquete SDL %s no coincide.\n' "$version" >&2
  exit 1
fi

unzip -q "$archive" -d "$staging"
mkdir -p "$root/Vendor"
ditto "$staging/SmartDeviceLink.xcframework" "$root/Vendor/SmartDeviceLink.xcframework"
printf 'SmartDeviceLink %s instalado en Vendor.\n' "$version"
