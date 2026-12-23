#!/bin/bash
# Étape 2 : carte en direct (écran verrouillé et tableau de bord CarPlay), app en arrière-plan.
. labo/commun.sh
menu(){ osascript -e "tell application \"Simulator\" to activate" -e "tell application \"System Events\" to tell process \"Simulator\" to click menu item \"$1\" of menu 1 of menu bar item \"Device\" of menu bar 1"; }
cp labo/page.html index.html
heure compile; bash labo/construire.sh; ls carplay/build/Debug-iphonesimulator/MFD.app carplay/build/Debug-iphonesimulator/MFD.app/PlugIns
xcrun simctl terminate "$U" fr.perso.mfd; xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app
lance "webkit.messageHandlers.mfd.postMessage('connectWifi')"; sleep 9; heure lancée; tel 1; vue 1
./clic carplay 53 426; sleep 2; vue 2
./clic carplay 53 426; sleep 2; vue 3; mac 3
menu Home; sleep 3; tel 4; vue 4
film 5-carte 20; tel 5
menu Lock; sleep 2; tel 6; vue 6; mac 6
xcrun simctl spawn "$U" log show --last 90s --style compact --predicate 'process == "MFD" OR eventMessage CONTAINS "fr.perso.mfd"' 2>/dev/null | grep -iE "activit|carte|widget|error" | tail -60 | cut -c1-300 > "$OUT/journal.txt"
heure fini
