#!/bin/bash
# Étape 12 : app reconstruite (sans l'autorisation d'Apple) puis page dans Safari, sur un écran CarPlay remis à zéro à chaque fois.
. labo/commun.sh
nul(){ ps ax | grep '[m]ediaremoted' | grep -i simruntime | awk '{print $1}' | xargs kill -9; sleep 3; }
icone(){ local p; vue tmp; p=$(./ou "$OUT/tmp.png" "$1") || { echo "pas vu : $1"; return 1; }; set -- $p; echo "icône vers $1 $(($2-60))"; ./clic carplay "$1" $(($2-60)); }
[ -x ou ] || swiftc -o ou labo/ou.swift
xcrun simctl terminate "$U" fr.perso.mfd; cp labo/page.html index.html; bash labo/construire.sh sans; xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app; heure installée
ranger; mac 0; nul; ./clic carplay 53 452; sleep 2
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9
icone "Now Playing"; sleep 5; vue 1; mac 1; sleep 2; vue 2; heure app
# App balayée par l'utilisateur : rien ne doit rester figé sur l'écran de la voiture.
menu Device "App Switcher"; sleep 3; tel 3; ./clic glisse 200 430 200 40; sleep 4; tel 4; vue 4; heure balayée
nul; mkdir -p /tmp/web; { echo "<script>localStorage.setItem('mfd.voiture','true')</script>"; cat labo/page.html; } > /tmp/web/index.html
curl -sI http://localhost:8123/index.html | head -1 || (cd /tmp/web && nohup python3 -m http.server 8123 >/dev/null 2>&1 &)
menu Device Home; sleep 1; xcrun simctl openurl "$U" "http://localhost:8123/index.html?v=12"; sleep 12; tel 5; ./clic tel 200 250; sleep 3; tel 6
vue 6; mac 6; ./clic carplay 53 452; sleep 2; icone "Now Playing"; sleep 4; vue 7; sleep 2; vue 8
heure fini
