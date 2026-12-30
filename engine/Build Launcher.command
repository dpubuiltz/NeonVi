#!/bin/bash
# Finder can run this independently on an existing WinMac installation.
set -euo pipefail
cd "$(dirname "$0")"
src=tools/macos/launcher
version=$(awk -F'"' '/^version = "/ {print $2; exit}' Cargo.toml)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid Cargo workspace version" >&2; exit 1; }
bundle=Silvex.app/Contents
work=target/launcher
mkdir -p "$bundle/MacOS" "$bundle/Resources" "$work/Silvex.iconset"
export CLANG_MODULE_CACHE_PATH="$PWD/target/launcher-cache"
swiftc -target arm64-apple-macosx15.0 -O "$src"/{Launch,Bindings,Controls,Update,Session,Style,SetupGuide,DualSense,App,CommunityModel,Community,Catalogue,ConfigFacts,Engine,SetupSteps,BenchmarkModel,BenchmarksPage,OpenApps,PlayPage,SettingsPage,SwitchesPage}.swift -o "$work/Silvex"
swift "$src/Icon.swift" "$work/Silvex.iconset"
iconutil -c icns "$work/Silvex.iconset" -o "$bundle/Resources/Silvex.icns"
# The switch descriptions and the chip table. `cargo test -p xtask` keeps the first complete.
cp "$src"/data/{switches,chips}.json "$bundle/Resources/"
rm -f "$bundle/Resources/switches.txt"
cp "$src"/{update.sh,mirror-update.sh,mirrors.txt,release-signers.txt} "$bundle/Resources/"
cp "$src/Info.plist" "$bundle/"
plutil -replace CFBundleShortVersionString -string "$version" "$bundle/Info.plist"
mv -f "$work/Silvex" "$bundle/MacOS/"
codesign --force --sign - Silvex.app
echo "Open Silvex.app next to setup.sh to play."
