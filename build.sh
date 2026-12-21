#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="Floating Captions.app"
mkdir -p "$app/Contents/MacOS" .build
# Preserve the installed signature when the inputs have not changed.
inputs=$(shasum -a 256 Captions.swift Panel.swift History.swift Archive.swift Info.plist build.sh)
if [[ -f .build/inputs && "$(cat .build/inputs)" == "$inputs" ]] && codesign --verify --strict "$app"; then
    echo "Build atualizado"
    exit 0
fi
swiftc -module-cache-path .build/modules -swift-version 5 -parse-as-library -target arm64-apple-macos26.0 Captions.swift Panel.swift History.swift Archive.swift -o "$app/Contents/MacOS/Captions"
cp Info.plist "$app/Contents/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
printf "%s\n" "$inputs" > .build/inputs
