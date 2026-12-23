#!/bin/bash
# Étape 12 : app reconstruite (sans l'autorisation d'Apple) puis page dans Safari, sur un écran CarPlay remis à zéro.
. labo/commun.sh
nul(){ ps ax | grep '[m]ediaremoted' | grep -i simruntime | awk '{print $1}' | xargs kill -9; sleep 3; }
cp labo/page.html index.html; bash labo/construire.sh sans; xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app; heure installée
ranger; mac 0; nul
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9
./clic carplay 371 125; sleep 5; vue 1; mac 1; sleep 2; vue 2
xcrun simctl terminate "$U" fr.perso.mfd; sleep 3; vue 3; nul; vue 4; heure app
{ echo "<script>localStorage.setItem('mfd.voiture','true')</script>"; cat labo/page.html; } > /tmp/web/index.html
xcrun simctl openurl "$U" "http://localhost:8123/index.html?v=12"; sleep 8; ./clic tel 200 250; sleep 3; tel 5
vue 5; mac 5; ./clic carplay 53 452; sleep 2; ./clic carplay 371 125; sleep 4; vue 6; sleep 2; vue 7
heure fini
