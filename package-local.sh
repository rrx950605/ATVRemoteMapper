#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
app="$PWD/.build/local/ATVRemoteMapper.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/atv-remote-mapper "$app/Contents/MacOS/ATVRemoteMapper"
cp Resources/Info.plist "$app/Contents/"
cp Resources/{AppIcon-v8.icns,ControllerPreview.png,RemotePreview.png,DefaultConfig.json} "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
echo "$app"
