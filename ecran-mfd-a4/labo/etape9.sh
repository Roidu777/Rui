#!/bin/bash
# Étape 9 (suite de la 8, page dans Safari) : suivant, puis pause depuis la voiture : les valeurs continuent-elles à changer ?
. labo/commun.sh
./clic carplay 665 267; sleep 3; vue 1; tel 1
./clic carplay 449 267; sleep 3; vue 2; sleep 2; vue 3; sleep 3; vue 4; tel 4; mac 4
./clic carplay 449 267; sleep 3; vue 5
heure fini
