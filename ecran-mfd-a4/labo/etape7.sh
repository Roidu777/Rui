#!/bin/bash
# Étape 7 : l'app sans l'autorisation CarPlay d'Apple (comme chez l'utilisateur) : « À l'écoute », vues, téléphone verrouillé.
. labo/commun.sh
cp labo/page.html index.html; bash labo/construire.sh sans; codesign -d --entitlements - carplay/build/Debug-iphonesimulator/MFD.app 2>&1 | grep -ci carplay
xcrun simctl uninstall "$U" fr.perso.mfd; xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app; heure installée
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9; vue 1; tel 1
./clic carplay 371 125; sleep 5; vue 2; mac 2; sleep 2; vue 3
./clic carplay 665 290; sleep 3; vue 4; heure suivant
menu Device Lock; sleep 4; vue 5; sleep 2; vue 6; sleep 3; vue 7; heure verrouillé
menu Device Home; sleep 3; tel 8; mac 8
heure fini
