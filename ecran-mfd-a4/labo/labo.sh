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
# Page de la voiture (« À l'écoute ») avec les valeurs du faux adaptateur
lance "showPage('p-set'); document.getElementById('carCard').hidden=false; carStart(); webkit.messageHandlers.mfd.postMessage('connectWifi'); setInterval(()=>{ if(document.getElementById('carCard')) document.getElementById('carCard').scrollIntoView(); },1000)"
sleep 9; vue 1-accueil; tel 1
./clic carplay 365 100; sleep 3; vue 2-ecoute; mac 2; heure écoute
film 3-ecoute 12
ax CarPlay > "$OUT/2-elements.txt"
./clic carplay 53 426; sleep 2; vue 4-touche-accueil
./clic carplay 53 426; sleep 2; vue 5-touche-accueil-2; mac 5
./clic carplay 202 282; sleep 5; vue 6-apres-mfd; tel 6; mac 6; heure fini
