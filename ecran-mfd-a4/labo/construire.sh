#!/bin/bash
# construire.sh [sans|sans-scene] : « sans-scene » enlève aussi la déclaration de l'affichage en plein écran.
# construire.sh [sans] : « sans » = sans l'autorisation CarPlay d'Apple, comme l'app installée avec un compte gratuit
D=(); [ -n "$1" ] && D=(CODE_SIGN_ENTITLEMENTS=)
[ "$1" = sans-scene ] && /usr/libexec/PlistBuddy -c "Delete :UIApplicationSceneManifest:UISceneConfigurations:CPTemplateApplicationSceneSessionRoleApplication" carplay/Support/Info.plist
( cd carplay && xcodegen >/dev/null && xcodebuild -project MFD.xcodeproj -target MFD -configuration Debug -sdk iphonesimulator SYMROOT="$PWD/build" CODE_SIGN_IDENTITY=- ARCHS=arm64 "${D[@]}" build > /tmp/build.txt 2>&1
  grep -E "error:|warning: .*(MFD|Carte|Commun)|BUILD" /tmp/build.txt | sort -u | head -40 )
