#!/bin/bash
# Étape 4 : la même chose depuis une page web dans Safari (comme dans Bluefy) : son muet joué par la page, un seul toucher.
. labo/commun.sh
xcrun simctl terminate "$U" fr.perso.mfd; ./clic carplay 53 426; sleep 2
curl -s -o /dev/null -w "page locale : %{http_code}\n" http://localhost:8123/index.html
xcrun simctl openurl "$U" http://localhost:8123/index.html; sleep 8; tel 1; mac 1
./clic tel 366 593; sleep 2; ./clic tel 200 250; sleep 4; tel 2; vue 2
./clic carplay 365 124; sleep 4; vue 3; tel 3; mac 3; film 4-safari 8; vue 4
heure fini
