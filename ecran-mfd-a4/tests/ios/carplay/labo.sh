#!/bin/bash
# Exploration (provisoire) : que montre un écran CarPlay branché au simulateur d'iPhone ?
set -x
OUT="$PWD/captures"; mkdir -p "$OUT"
sw_vers; ls -d /Applications/Xcode*.app; xcodebuild -version
xcrun simctl list runtimes; xcrun simctl list devicetypes | grep iPhone | tail -12
RT=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; r=[x for x in json.load(sys.stdin)['runtimes'] if x['isAvailable'] and x['platform']=='iOS']; r.sort(key=lambda x:[int(n) for n in x['version'].split('.')]); print(r[-1]['identifier'])")
TYPE=$(xcrun simctl list devicetypes -j | python3 -c "import json,sys; print([x for x in json.load(sys.stdin)['devicetypes'] if x['name'] in ('iPhone 17','iPhone 16','iPhone 18')][-1]['identifier'])")
echo "runtime $RT, modèle $TYPE"
swiftc -O -o clic tests/ios/carplay/clic.swift &
( cd carplay && xcodegen && xcodebuild -project MFD.xcodeproj -target MFD -configuration Debug -sdk iphonesimulator SYMROOT="$PWD/build" CODE_SIGN_IDENTITY=- ONLY_ACTIVE_ARCH=YES build 2>&1 | tail -15 )
APP=$(ls -d carplay/build/Debug-iphonesimulator/MFD.app); ls -la "$APP"
wait
U=$(xcrun simctl create MFD "$TYPE" "$RT"); xcrun simctl boot "$U"; time xcrun simctl bootstatus "$U" -b | tail -3
xcrun simctl install "$U" "$APP"
open -a Simulator --args -CurrentDeviceUDID "$U"; sleep 15
snap(){ screencapture -x "$OUT/$1-mac.png"; xcrun simctl io "$U" screenshot "$OUT/$1-tel.png" 2>&1 | tail -1; xcrun simctl io "$U" screenshot --display=external "$OUT/$1-carplay.png" 2>&1 | tail -1; }
snap 0
osascript -e 'tell application "Simulator" to activate' -e 'delay 1' -e 'tell application "System Events" to tell process "Simulator" to get name of every menu item of menu 1 of menu bar item "I/O" of menu bar 1'
osascript -e 'tell application "System Events" to tell process "Simulator" to get name of every menu item of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1'
osascript -e 'tell application "System Events" to tell process "Simulator" to click menu item "CarPlay" of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1'
sleep 12
./clic liste
xcrun simctl io "$U" enumerate | head -60
snap 1-accueil
defaults read com.apple.iphonesimulator | head -60
# L'app MFD : sur le téléphone, avec un essai « À l'écoute » (son muet, titre et image)
SIMCTL_CHILD_MFD_JS="$(cat tests/ios/carplay/essai.js)" xcrun simctl launch "$U" fr.perso.mfd; sleep 8
snap 2-lecture
sleep 3; snap 3-lecture
xcrun simctl spawn "$U" log show --last 2m --style compact --predicate 'process == "MFD" OR eventMessage CONTAINS[c] "nowplaying"' 2>/dev/null | tail -60 > "$OUT/journal.txt"
