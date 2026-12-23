#!/bin/bash
# Étape 11 : écran de l'Audi (1540 × 720) : un nouvel iPhone simulé, dont l'écran CarPlay a cette taille dès le départ.
. labo/commun.sh
osascript -e 'tell application "System Events" to tell process "Simulator" to get name of every menu item of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1'
xcrun simctl shutdown "$U"; killall Simulator; sleep 2
defaults write com.apple.iphonesimulator CarPlayExtraOptions -bool YES
RT=$(xcrun simctl list runtimes | grep -oE 'com.apple.CoreSimulator.SimRuntime.iOS-26-[0-9-]+' | sort -V | tail -1)
U=$(xcrun simctl create MFD2 com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$RT"); echo "$U" > /tmp/udid; xcrun simctl boot "$U"; heure démarrage; xcrun simctl bootstatus "$U" -b | tail -1; heure démarré
xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app
open -a Simulator --args -CurrentDeviceUDID "$U"; sleep 10
osascript -e 'tell application "Simulator" to activate' -e 'delay 1' -e 'tell application "System Events" to tell process "Simulator" to click menu item "CarPlay" of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1'
sleep 4; mac 1
osascript <<'A'
tell application "Simulator" to activate
tell application "System Events" to tell process "Simulator"
  set w to first window whose name does not start with "MFD"
  log (name of w)
  repeat with i from 1 to 2
    set f to text field i of w
    set focused of f to true
    delay 0.3
    keystroke "a" using command down
    keystroke (item i of {"1540", "720"})
    key code 48
    delay 0.3
  end repeat
end tell
A
mac 2; osascript -e 'tell application "System Events" to tell process "Simulator" to click button "Run" of (first window whose name does not start with "MFD")'
sleep 12; vue 3; mac 3; ranger; swiftc -o ou labo/ou.swift; heure ouvert
sips -g pixelWidth -g pixelHeight "$OUT/3.png" | tail -2
# Touche l'icône au-dessus d'un nom lu sur l'écran CarPlay
icone(){ local p; vue tmp; p=$(./ou "$OUT/tmp.png" "$1") || { echo "pas vu : $1"; return 1; }; set -- $p; echo "icône vers $1 $(($2-60))"; ./clic carplay "$1" $(($2-60)); }
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9; vue 4; mac 4
icone "Now Playing"; sleep 5; vue 5; mac 5; sleep 2; vue 6; heure fini
