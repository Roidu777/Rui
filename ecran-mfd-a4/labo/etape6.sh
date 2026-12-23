#!/bin/bash
# Étape 6 : pourquoi l'écran CarPlay simulé a planté (rapports), puis « À l'écoute » par l'app de nouveau, seule.
. labo/commun.sh
R=~/Library/Logs/DiagnosticReports; ls -t $R | head; cp $R/CarPlay*.ips $R/MFD*.ips "$OUT"/ 2>/dev/null
defaults write com.apple.CrashReporter DialogType none; killall "Problem Reporter" UserNotificationCenter 2>/dev/null; sleep 1; mac 0
xcrun simctl terminate "$U" com.apple.mobilesafari
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 8; vue 1; mac 1
./clic carplay 53 452; sleep 3; vue 2; ./clic carplay 371 125; sleep 5; vue 3; sleep 2; vue 4; mac 4
ls -t $R | head -5
heure fini
