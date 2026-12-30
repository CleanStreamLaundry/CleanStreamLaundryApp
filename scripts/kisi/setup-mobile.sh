#!/bin/bash
# Vendor frameworks are downloaded locally, never redistributed in Git.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fetch() {
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 -o "$tmp/$1" "$2"
  echo "$3  $tmp/$1" | shasum -a 256 -c -
}
fetch android.aar https://github.com/kisi-inc/kisi-android-st2u-sdk-public/releases/download/0.16/st2u-0.16.aar eb2856b9c5d976b0d7d0b1a08f3423f1467dfde05ade4a193abbac4d4ae199f6
fetch ios.zip https://codeload.github.com/kisi-inc/kisi-ios-st2u-framework/zip/refs/tags/0.8.0 c9beb46082a80b6e5fb4dda9fb6019d830dbabfde93388b2d621eae2c1deff99
unzip -q "$tmp/ios.zip" -d "$tmp"
mkdir -p android/app/libs ios/Kisi
cp "$tmp/android.aar" android/app/libs/st2u-0.16.aar
cp -R "$tmp/kisi-ios-st2u-framework-0.8.0/SecureAccess.xcframework" ios/Kisi/
