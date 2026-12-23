#!/bin/bash
# Étape 5 : écran CarPlay de 1540 × 720 comme dans l'Audi ; app en plein écran, puis tableau de bord avec la carte en direct.
. labo/commun.sh
osascript -e 'tell application "Simulator" to activate' -e 'tell application "System Events" to tell process "Simulator"' -e 'set w to first window whose name starts with "TV Out"' -e 'set value of text field 1 of w to "1540"' -e 'set value of text field 2 of w to "720"' -e 'click button "Run" of w' -e 'end tell'
sleep 12; mac 1; vue 1; ./clic liste
xcrun simctl io "$U" enumerate | grep -A12 "Display class: 1" | head -20
lance "webkit.messageHandlers.mfd.postMessage('connectWifi')"; sleep 12; tel 2; vue 2; mac 2
heure fini
