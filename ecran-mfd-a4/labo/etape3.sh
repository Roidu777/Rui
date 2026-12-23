#!/bin/bash
# Étape 3 : l'app dessine elle-même « À l'écoute » ; téléphone verrouillé, les valeurs doivent continuer à changer. Tableau de bord CarPlay.
. labo/commun.sh
swiftc -o clic labo/clic.swift; cp labo/page.html index.html; heure compile; bash labo/construire.sh; heure compilé
xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9; tel 1
./clic carplay 365 100; sleep 4; vue 1
for v in 2 3; do ./clic carplay 665 240; sleep 3; vue $v; done; tel 3; mac 3
menu Device Lock; sleep 6; vue 4; sleep 5; vue 5; sleep 5; vue 6; heure verrouillé
menu Device Home; sleep 3; tel 7                  # écran verrouillé rallumé : carte en direct et « À l'écoute »
./clic carplay 53 426; sleep 2; vue 8; ./clic carplay 53 426; sleep 2; vue 9
./clic glissecar 250 240 700 240; sleep 2; vue 10; ./clic glissecar 250 240 700 240; sleep 2; vue 11; mac 11
P=$(pgrep -f "MFD.app/MFD" | head -1); echo "app : $P"; ps -o pid,etime,state,command -p "$P" | cut -c1-150
ls -t ~/Library/Logs/DiagnosticReports | head; cp ~/Library/Logs/DiagnosticReports/MFD*.ips "$OUT"/ 2>/dev/null
heure fini
