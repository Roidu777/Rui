#!/bin/bash
# Étape 4 : « À l'écoute » publié par l'app elle-même, puis par une page web dans Safari ; journal du système.
. labo/commun.sh
journal(){ xcrun simctl spawn "$U" log show --last "$2" --style compact --predicate "$3" 2>/dev/null | cut -c1-420 > "$OUT/$1.txt"; wc -l "$OUT/$1.txt"; }
cp labo/page.html index.html; heure compile; bash labo/construire.sh; heure compilé
cat /tmp/adaptateur.txt; lsof -nP -iTCP:35000 | tail -2
xcrun simctl spawn "$U" launchctl list | grep -iE "car|playing|music|media" | cut -c1-150
xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9; tel 1; vue 1; mac 1
./clic carplay 53 426; sleep 2; vue 2
./clic carplay 365 100; sleep 4; vue 3; mac 3
film 4-app 10; vue 4
journal 4-journal 12s 'process CONTAINS[c] "car" OR process CONTAINS[c] "nowplaying" OR eventMessage CONTAINS[c] "nowplayingitem" OR eventMessage CONTAINS[c] "carplay"'
# Safari : la page en ligne, avec un seul toucher (« reprise au premier toucher »)
xcrun simctl terminate "$U" fr.perso.mfd
mkdir -p /tmp/web; { echo "<script>localStorage.setItem('mfd.voiture','true')</script>"; cat labo/page.html; } > /tmp/web/index.html
( cd /tmp/web && nohup python3 -m http.server 8123 >/dev/null 2>&1 & )
sleep 1; xcrun simctl openurl "$U" http://localhost:8123/index.html; sleep 9; tel 5
./clic tel 200 420; sleep 4; tel 6; vue 6; mac 6
film 7-safari 10; vue 7
journal 7-journal 12s 'process CONTAINS[c] "car" OR process CONTAINS[c] "nowplaying" OR eventMessage CONTAINS[c] "nowplayingitem" OR eventMessage CONTAINS[c] "carplay"'
heure fini
