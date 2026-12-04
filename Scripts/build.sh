#!/bin/bash
# Servisi, test aracını ve menü çubuğu uygulamasını derler -> build/
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
SW="-O -swift-version 5 -import-objc-header Shared/Bridging.h -Xcc -IShared"

clang -O2 -Wall -c Shared/smc.c -o build/smc.o
clang -O2 -Wall -framework IOKit build/smc.o Shared/smcctl.c -o build/smcctl
swiftc $SW Shared/Common.swift Daemon/main.swift build/smc.o -framework IOKit -o build/svsbataryad

APP=build/SvS.Batarya.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cp Resources/Info.plist "$APP/Contents/"
mkdir -p "$APP/Contents/Resources" && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
swiftc $SW -parse-as-library Shared/Common.swift App/App.swift App/Updater.swift -o "$APP/Contents/MacOS/SvS.Batarya"
codesign --force -s - "$APP" >/dev/null
codesign --force -s - build/svsbataryad build/smcctl >/dev/null
echo "Derleme tamam: build/"
