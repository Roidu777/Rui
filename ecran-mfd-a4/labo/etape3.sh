#!/bin/bash
# Étape 3 : « À l'écoute » dessiné par l'app : vues, téléphone verrouillé (les valeurs doivent continuer à changer), tableau de bord.
. labo/commun.sh
swiftc -o clic labo/clic.swift
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 9; tel 1
./clic carplay 365 124; sleep 4; vue 1; mac 1
film 2-ecoute 8; vue 2
