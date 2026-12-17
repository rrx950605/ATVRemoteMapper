#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
export MACOSX_DEPLOYMENT_TARGET=14.0
src="$here/mic"
out="$here/../.build/voice"
opus=${OPUS_PREFIX:-/opt/homebrew/opt/opus}
identity=${APP_IDENTITY:--}
mkdir -p "$out/SiriRemoteMic.driver/Contents/MacOS" "$out/SiriRemoteMic.driver/Contents/Resources"
clang -bundle -O2 -Wall -Wextra -Werror -mmacosx-version-min=14.0 \
    -DATV_PRIVATE_RING -DATV_REMOTE_ONLY -include "$src/driver/SiriRemoteMic.config.h" \
    "$src/driver/SiriRemoteMic.c" -framework CoreFoundation -framework CoreAudio -framework Accelerate \
    -o "$out/SiriRemoteMic.driver/Contents/MacOS/SiriRemoteMic"
cp "$src/driver/Info.plist" "$out/SiriRemoteMic.driver/Contents/Info.plist"
cp "$src/driver/vendor/BlackHole-LICENSE.txt" "$out/SiriRemoteMic.driver/Contents/Resources/BlackHole-LICENSE.txt"
cp "$here/LICENSE" "$out/SiriRemoteMic.driver/Contents/Resources/SiriRemoteForge-LICENSE.txt"
clang -c -O2 -Wall -Wextra -Werror -DATV_PRIVATE_RING "$src/router/SiriRemoteMicRingWriter.c" -o "$out/ring.o"
clang -c -O2 -Wall -Wextra -Werror "$src/router/MonitorAudioRing.c" -o "$out/monitor.o"
swiftc -O -import-objc-header "$src/router/router_shim.h" -I"$opus/include" \
    "$opus/lib/libopus.a" "$src/OpusVoiceDecoder.swift" "$src/router/VoiceFrameParser.swift" \
    "$src/router/PklgTailReader.swift" "$src/router/MonitorPlayer.swift" \
    "$src/router/SiriRemoteMicRouter.swift" "$out/ring.o" "$out/monitor.o" \
    -framework AVFoundation -o "$out/srm_router"
clang -O2 -Wall -Wextra -Werror "$here/drop-audio-user.c" -o "$out/drop-audio-user"
swiftc -O "$here/MicrophoneService.swift" "$src/router/VoiceFrameParser.swift" \
    -framework CoreAudio -o "$out/microphone-service"
swiftc -O "$here/TextReassemblyTest.swift" "$src/router/VoiceFrameParser.swift" -o "$out/text-reassembly-test"
"$out/text-reassembly-test"
swiftc -O -parse-as-library -import-objc-header "$here/test-opus.h" -I"$opus/include" \
    "$opus/lib/libopus.a" "$here/TailRouterTest.swift" -o "$out/tail-router-test"
"$out/tail-router-test" "$out/srm_router"
clang -O2 -Wall -Wextra -Werror "$src/driver/srm_driver_contract_test.c" \
    -framework CoreFoundation -framework CoreAudio -o "$out/driver-contract-test"
clang -O2 -Wall -Wextra -Werror -DATV_PRIVATE_RING -DATV_REMOTE_ONLY "$src/driver/srm_io_sim.c" \
    -framework CoreFoundation -framework CoreAudio -o "$out/driver-io-test"
swiftc -O "$here/Detect.swift" -o "$out/detect"
for item in detect SiriRemoteMic.driver srm_router drop-audio-user microphone-service; do
    codesign --force --sign "$identity" --options runtime "$out/$item"
    codesign --verify --strict "$out/$item"
done
"$out/driver-contract-test" "$out/SiriRemoteMic.driver/Contents/MacOS/SiriRemoteMic"
"$out/driver-io-test" "$out/SiriRemoteMic.driver/Contents/MacOS/SiriRemoteMic"
"$out/detect" --test
