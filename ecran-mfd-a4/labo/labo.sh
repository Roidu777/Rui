#!/bin/bash
# Préparation : simulateur d'iPhone allumé, app MFD installée, écran CarPlay ouvert, faux adaptateur OBD ; puis premiers essais.
. labo/commun.sh
RT=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; r=[x for x in json.load(sys.stdin)['runtimes'] if x['isAvailable'] and x['platform']=='iOS']; r.sort(key=lambda x:[int(n) for n in x['version'].split('.')]); print(r[-1]['identifier'])")
U=$(xcrun simctl create MFD com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$RT"); echo "$U" > /tmp/udid; echo "$RT $U"
sudo ifconfig lo0 alias 192.168.0.10 255.255.255.255; nohup node labo/adaptateur.js > /tmp/adaptateur.txt 2>&1 &
cp labo/page.html index.html
heure construction; bash labo/construire.sh; heure construite; xcrun simctl boot "$U"; swiftc -o clic labo/clic.swift
xcrun simctl bootstatus "$U" -b | tail -2; heure allumé
xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app
open -a Simulator --args -CurrentDeviceUDID "$U"; sleep 12
osascript -e 'tell application "Simulator" to activate' -e 'delay 1' -e 'tell application "System Events" to tell process "Simulator" to click menu item "CarPlay" of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1'
sleep 10; ./clic liste; heure CarPlay ouvert
# « À l'écoute » publié par l'app, avec les valeurs du faux adaptateur
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart(); setInterval(()=>document.getElementById('carCard').scrollIntoView(),1000)"; sleep 10
vue 1; tel 1; ./clic carplay 365 100; sleep 5; vue 2; mac 2; film 3-ecoute 10; vue 3; heure écoute
# Suivant (bouton de droite) : la vue change
./clic carplay 665 240; sleep 3; vue 4; tel 4; heure fini
