#!/bin/bash
# Étape 5 : fenêtres écartées ; « À l'écoute » publié par l'app, puis par une page web dans Safari.
. labo/commun.sh
ranger; mac 0
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 8
./clic carplay 371 125; sleep 4; vue 1; mac 1; sleep 2; vue 2; sleep 2; vue 3
heure safari; xcrun simctl terminate "$U" fr.perso.mfd; ./clic carplay 53 452; sleep 2; vue 4
xcrun simctl openurl "$U" http://localhost:8123/index.html; sleep 6; tel 5
./clic tel 366 593; sleep 1; ./clic tel 200 250; sleep 3; tel 6
./clic carplay 371 125; sleep 4; vue 7; tel 7; mac 7; sleep 2; vue 8; sleep 2; vue 9
heure fini
