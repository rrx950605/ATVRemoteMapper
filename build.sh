#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p .build/release
DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"

swiftc \
  -O \
  -target "arm64-apple-macosx$DEPLOYMENT_TARGET" \
  -framework ApplicationServices \
  -framework AppKit \
  -framework CoreFoundation \
  -framework CoreGraphics \
  -framework GameController \
  -framework IOKit \
  -framework Security \
  -framework LocalAuthentication \
  -F/System/Library/PrivateFrameworks \
  -framework MultitouchSupport \
  Sources/ATVRemoteMapper/main.swift \
  Sources/ATVRemoteMapper/CECVolume.swift \
  Sources/ATVRemoteMapper/BuiltInAudioOutput.swift \
  Sources/ATVRemoteMapper/RemoteButtonGesture.swift \
  Sources/ATVRemoteMapper/RemotePlayKeyInterceptor.swift \
  Sources/ATVRemoteMapper/SettingsForm.swift \
  Sources/ATVRemoteMapper/MappingEditor.swift \
  Sources/ATVRemoteMapper/ActionPicker.swift \
  Sources/ATVRemoteMapper/MapperWorkspace.swift \
  Sources/ATVRemoteMapper/MappedInputEvents.swift \
  Sources/ATVRemoteMapper/ChatGPTVoiceLauncher.swift \
  Sources/ATVRemoteMapper/QuickPassword.swift \
  Sources/ATVRemoteMapper/TVNetworkInput.swift \
  -o .build/release/atv-remote-mapper

echo ".build/release/atv-remote-mapper"
