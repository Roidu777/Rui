#!/bin/bash
# Étape 8 : réglages de CarPlay (pochette dans « À l'écoute »), puis page web annoncée « en direct » (sans barre de lecture).
. labo/commun.sh
menu Device Home; sleep 1; ./clic carplay 53 452; sleep 2; vue 0; ./clic carplay 701 125; sleep 4; vue 1
xcrun simctl terminate "$U" fr.perso.mfd; { echo "<script>localStorage.setItem('mfd.voiture','true')</script>"; cat labo/page.html; } > /tmp/web/index.html
xcrun simctl openurl "$U" "http://localhost:8123/index.html?v=8"; sleep 6; ./clic tel 200 250; sleep 3; tel 2
./clic carplay 53 452; sleep 2; ./clic carplay 371 125; sleep 4; vue 3; mac 3; sleep 2; vue 4
heure fini
