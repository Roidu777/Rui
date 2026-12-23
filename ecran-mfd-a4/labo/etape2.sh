#!/bin/bash
# Étape 2 : « À l'écoute » alimenté par une page web dans Safari (comme dans Bluefy) : son muet joué par la page, un seul toucher.
. labo/commun.sh
xcrun simctl terminate "$U" fr.perso.mfd
mkdir -p /tmp/web; { echo "<script>localStorage.setItem('mfd.voiture','true')</script>"; cat labo/page.html; } > /tmp/web/index.html
( cd /tmp/web && nohup python3 -m http.server 8123 >/dev/null 2>&1 & )
sleep 1; xcrun simctl openurl "$U" http://localhost:8123/index.html; sleep 10; tel 1
./clic tel 366 593; sleep 2; ./clic tel 200 250; sleep 4; tel 2; vue 2
./clic carplay 365 100; sleep 4; vue 3; tel 3; mac 3; film 4-safari 10; vue 4
heure fini
