#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export COPYFILE_DISABLE=1
work=$(mktemp -d "$PWD/.build/package.XXXXXX")
image="$work/image"
opt="$image/Optional-Microphone"
mkdir -p "$opt" "$work/install" "$work/remove"
cp -R .build/local/ATVRemoteMapper.app "$image/"
codesign --force --timestamp --options runtime -s "$APP_IDENTITY" "$image/ATVRemoteMapper.app"
ln -s /Applications "$image/Applications"
cp Microphone/README.txt "$opt/00-Read-Me.txt"
cp Microphone/{LICENSE,Opus-LICENSE.txt} "$opt/"
cp -R .build/voice/{SiriRemoteMic.driver,detect,drop-audio-user,microphone-service,srm_router} "$work/install/"
cp Microphone/microphone-launchd.plist "$work/install/"
for task in install remove; do
    cp Microphone/"$task" "$work/$task/postinstall"
    chmod 755 "$work/$task/postinstall"
    name=Install
    if [ "$task" = remove ]; then name=Remove; fi
    pkgbuild --nopayload --identifier "org.ish-lab.remote.voice.$task" --version 0.2.0 --scripts "$work/$task" --sign "$INSTALLER_IDENTITY" --timestamp "$opt/$name-SiriRemoteMic.pkg"
done
dmg=.build/ATVRemoteMapper-0.2.0-arm64.dmg
hdiutil create -ov -volname "Remote Mapper 0.2.0" -srcfolder "$image" -format UDZO "$dmg"
codesign --force --timestamp -s "$APP_IDENTITY" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
spctl -a -t open --context context:primary-signature -vv "$dmg"
