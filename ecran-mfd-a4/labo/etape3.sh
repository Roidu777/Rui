#!/bin/bash
# Étape 3 : écran CarPlay à la taille de celui de l'Audi (1540 × 720), réglages avancés du simulateur.
. labo/commun.sh
defaults write com.apple.iphonesimulator CarPlayExtraOptions -bool YES
ecran Disabled; sleep 3; ecran CarPlay; sleep 4; mac 1; ax "" > "$OUT/1-elements.txt"; ./clic liste
osascript -e 'tell application "System Events" to tell process "Simulator" to get {name, role, subrole, position, size} of every window'
osascript -e 'tell application "System Events" to tell process "Simulator" to get entire contents of window 1' | tr ',' '\n' | head -80
heure fini
