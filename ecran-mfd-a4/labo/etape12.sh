#!/bin/bash
# Étape 12 : app reconstruite (sans l'autorisation d'Apple) puis page dans Safari, sur un écran CarPlay remis à zéro à chaque fois.
. labo/commun.sh
[ -x ou ] || swiftc -o ou labo/ou.swift
nul(){ ps ax | grep '[m]ediaremoted' | grep -i simruntime | awk '{print $1}' | xargs kill -9; sleep 3; }
icone(){ local p; vue tmp; p=$(./ou "$OUT/tmp.png" "$1") || { echo "pas vu : $1"; return 1; }; set -- $p; echo "icône vers $1 $(($2-60))"; ./clic carplay "$1" $(($2-60)); }
# Bouton en bas à gauche : accueil, puis tableau de bord.
bas(){ local h; vue tmp; h=$(sips -g pixelHeight "$OUT/tmp.png" | awk '/pixelHeight/{print $2}'); ./clic carplay 53 $((h-28)); sleep 2; }
accueil(){ local i; for i in 1 2 3; do vue tmp; ./ou "$OUT/tmp.png" Calendar >/dev/null && return 0; bas; done; echo "accueil introuvable"; }
xcrun simctl terminate "$U" fr.perso.mfd; cp labo/page.html index.html; bash labo/construire.sh sans; xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app; heure installée
ranger; mac 0; nul; accueil
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9
icone "Now Playing"; sleep 5; vue 1; mac 1; sleep 2; vue 2; heure app
# Tableau de bord CarPlay, avec la carte en direct
accueil; bas; sleep 2; vue 3; mac 3; heure "tableau de bord"
# App balayée par l'utilisateur : rien ne doit rester figé sur l'écran de la voiture.
accueil; icone "Now Playing"; menu Device "App Switcher"; sleep 3; tel 4; ./clic glisse 200 430 200 40; sleep 4; tel 5; vue 5; heure balayée
# La page dans Safari, app désinstallée (sinon iOS la relance pour « À l'écoute »).
xcrun simctl uninstall "$U" fr.perso.mfd; nul; mkdir -p /tmp/web; { echo "<script>localStorage.setItem('mfd.voiture','true')</script>"; cat labo/page.html; } > /tmp/web/index.html
curl -sI http://localhost:8123/index.html | head -1 | grep -q 200 || (cd /tmp/web && nohup python3 -m http.server 8123 >/dev/null 2>&1 &)
menu Device Home; sleep 1; xcrun simctl openurl "$U" "http://localhost:8123/index.html?v=12"; sleep 14; tel 6; ./clic tel 200 250; sleep 3; tel 7
accueil; icone "Now Playing"; sleep 4; vue 7; mac 7; sleep 2; vue 8
xcrun simctl spawn "$U" log show --last 20s --style compact --predicate 'process == "mediaremoted" AND eventMessage CONTAINS "rtwork"' 2>/dev/null | cut -c1-300 | tail -80 > "$OUT/journal-page.txt"; heure page
# Formes d'image : une toutes les 14 s
cp labo/pochette.html /tmp/web/; xcrun simctl openurl "$U" "http://localhost:8123/pochette.html"; sleep 8; ./clic tel 200 400; sleep 2; tel 9
for i in 10 11 12 13 14 15 16 17 18 19 20 21; do vue $i; sleep 3; done
xcrun simctl spawn "$U" log show --last 90s --style compact --predicate 'process == "mediaremoted" AND eventMessage CONTAINS "rtwork"' 2>/dev/null | grep -iE "title|mime|width|height|artwork" | cut -c1-200 | tail -150 > "$OUT/journal-images.txt"
heure fini
