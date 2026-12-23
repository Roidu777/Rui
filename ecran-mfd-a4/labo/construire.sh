#!/bin/bash
# construire.sh [sans] : « sans » = sans l'autorisation CarPlay d'Apple, comme l'app installée avec un compte gratuit
D=(); [ "$1" = sans ] && D=(CODE_SIGN_ENTITLEMENTS=)
( cd carplay && xcodegen >/dev/null && xcodebuild -project MFD.xcodeproj -target MFD -configuration Debug -sdk iphonesimulator SYMROOT="$PWD/build" CODE_SIGN_IDENTITY=- ARCHS=arm64 "${D[@]}" build > /tmp/build.txt 2>&1
  grep -E "error:|warning: .*(MFD|Carte|Commun)|BUILD" /tmp/build.txt | sort -u | head -40 )
