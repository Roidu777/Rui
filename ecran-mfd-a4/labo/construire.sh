#!/bin/bash
( cd carplay && xcodegen >/dev/null && xcodebuild -project MFD.xcodeproj -target MFD -configuration Debug -sdk iphonesimulator SYMROOT="$PWD/build" CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=YES build > /tmp/build.txt 2>&1
  grep -E "error:|warning: .*(MFD|Carte|Commun)|BUILD" /tmp/build.txt | sort -u | head -40 )
