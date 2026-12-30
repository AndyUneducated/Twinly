#!/bin/sh
# Builds the downloadable release archive: build/Twinly-<version>.zip and its SHA-256 file.
#
# The app is signed ad hoc, so the archive carries no personal signing identity. It is not
# notarized, so macOS asks the user to confirm the first launch; the README explains how.
#
# The version comes from MARKETING_VERSION in project.yml.
#
# Usage: scripts/release.sh
set -eu
cd "$(dirname "$0")/.."

version=$(sed -n 's/^ *MARKETING_VERSION: *"\(.*\)"/\1/p' project.yml)
[ -n "$version" ] || { echo "MARKETING_VERSION not found in project.yml"; exit 1; }

scripts/build.sh

app=build/Release/Twinly.app
codesign --verify --deep --strict "$app"
built=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
[ "$built" = "$version" ] || { echo "The app says $built but project.yml says $version"; exit 1; }

zip="Twinly-$version.zip"
rm -f "build/$zip" "build/$zip.sha256"
ditto -c -k --keepParent "$app" "build/$zip"
(cd build && shasum -a 256 "$zip" | tee "$zip.sha256")
echo "Built build/$zip"
