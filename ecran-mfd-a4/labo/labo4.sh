#!/bin/bash
# labo4.sh <petit|large|ancien> : la page seule, dans un navigateur du genre de Bluefy relié à un faux adaptateur, sur un iPhone
# simulé tout neuf : l'écran CarPlay simulé reste accroché à la première app qui a joué du son. Puis l'option « pochettes » de CarPlay.
# petit : écran de 800 × 480 ; large : celui de l'Audi, 1540 × 720 ; ancien : petit écran, plus ancien iOS présent sur le Mac.
E=$1; ETAPE=-$E; . labo/commun.sh; P=n
vue(){ xcrun simctl io "$U" screenshot --display=external "$OUT/$P$1.png" >/dev/null 2>&1; }
tel(){ xcrun simctl io "$U" screenshot "$OUT/$P$1-tel.png" >/dev/null 2>&1; }
mac(){ screencapture -x "$OUT/$P$1-mac.png"; }
borne(){ local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }                       # arrêt au bout de s secondes
icone(){ local p i; for i in 1 2 3 4 5 6; do vue tmp; p=$(./ou "$OUT/${P}tmp.png" "$1" 2>/dev/null) || { [ $i = 1 ] && echo "pas vu : $1"; return 0; }; ./clic carplay ${p% *} $((${p#* }-60)); sleep 6; done; echo "« $1 » ne s'ouvre pas"; }
bas(){ ./clic carplay 53 $((H-50)); sleep 2; }
accueil(){ local i; for i in 1 2 3; do vue tmp; ./ou "$OUT/${P}tmp.png" Calendar >/dev/null 2>&1 && return 0; bas; done; echo "accueil introuvable"; }
lit(){ ./ou "$OUT/$P$1.png" tout | cut -d' ' -f3- | paste -sd'|' - | sed "s/^/$P$1 : /"; }        # tout le texte d'une capture
journal(){ xcrun simctl spawn "$U" log show --last "$1" --style compact --predicate "$2" 2>/dev/null | cut -c1-300 | tail -"$3" > "$OUT/$4.txt"; }
fenetres(){ osascript -l JavaScript -e 'Application("System Events").processes.byName("Simulator").windows().map(w=>w.name()+" "+w.position()+" "+w.size()).join(" ; ")'; }

W=800; H=480; defaults write com.apple.CrashReporter DialogType none
[ $E = large ] && { defaults write com.apple.iphonesimulator CarPlayExtraOptions -bool YES; W=1540; H=720; export CARW=$W CARH=$H CARX=${CARX:-250}; }
xcrun simctl list runtimes; L=$(xcrun simctl list runtimes | grep -oE 'com.apple.CoreSimulator.SimRuntime.iOS-[0-9-]+' | sort -Vu)
RT=$(echo "$L" | tail -1); [ $E = ancien ] && RT=$(echo "$L" | head -1)
U=$(xcrun simctl create MFD com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$RT"); echo "$U" > /tmp/udid; heure "$RT"
xcrun simctl boot "$U"; swiftc -o clic labo/clic.swift & swiftc -o ou labo/ou.swift &
mkdir -p Nav.app /tmp/web; xcrun -sdk iphonesimulator swiftc -parse-as-library -target arm64-apple-ios17.0-simulator -o Nav.app/Nav labo/navigateur.swift; wait %1 %2 2>/dev/null
cat > Nav.app/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>fr.perso.nav</string><key>CFBundleName</key><string>Nav</string><key>CFBundleExecutable</key><string>Nav</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string><key>UILaunchScreen</key><dict/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict></dict></plist>
P
codesign -s - Nav.app
# La page et son faux adaptateur (celui des tests), servis par ce Mac. Son état, chaque seconde, va dans le journal du serveur.
{ echo '<script>'; cat tests/simulateur.js; echo '</script>'; cat index.html; echo "<script>addEventListener('load',()=>setTimeout(()=>{document.querySelector('#bObd').click();showPage('p-set');document.querySelector('#carCard').scrollIntoView({block:'center'})},1500));
setInterval(()=>fetch('/etat?on='+car.on+'&pause='+(car.snd?car.snd.paused:'-')+'&vis='+document.visibilityState+'&vue='+car.view+'&titre='+encodeURIComponent((navigator.mediaSession.metadata||{}).title||'')).catch(()=>{}),1000)</script>"; } > /tmp/web/nav.html
(cd /tmp/web && nohup python3 -u -m http.server 8123 >/tmp/serveur.txt 2>&1 &)
borne 400 xcrun simctl bootstatus "$U" -b | tail -1; heure allumé; xcrun simctl install "$U" Nav.app

open -a Simulator --args -CurrentDeviceUDID "$U"; sleep 12
borne 60 osascript -e 'tell application "Simulator" to activate' -e 'delay 1' -e 'tell application "System Events" to tell process "Simulator" to click (first menu item of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1 whose name starts with "CarPlay")'
if [ $E = large ]; then      # fenêtre « TV Out Extended Setup » : largeur et hauteur de l'écran, puis Run
  for i in 1 2 3 4; do
    for k in $(seq 1 15); do n=$(borne 20 osascript -e 'tell application "System Events" to tell process "Simulator" to count text fields of (first window whose name does not start with "MFD")' 2>/dev/null); [ "$n" = 2 ] && break; sleep 2; done
    echo "champs : $n"
    borne 40 osascript <<'A'
tell application "Simulator" to activate
tell application "System Events" to tell process "Simulator"
  set w to first window whose name does not start with "MFD"
  repeat with i from 1 to 2
    set f to text field i of w
    set focused of f to true
    delay 0.3
    keystroke "a" using command down
    keystroke (item i of {"1540", "720"})
    key code 48
    delay 0.3
  end repeat
end tell
A
    borne 20 osascript -e 'tell application "System Events" to tell process "Simulator" to click button "Run" of (first window whose name does not start with "MFD")'
    sleep 6; fenetres | grep -q CarPlay && break
  done
fi
sleep 8; ranger; fenetres; vue 0; heure "écran CarPlay ouvert"

xcrun simctl launch "$U" fr.perso.nav; sleep 12; tel 1
# Écran « À l'écoute » ouvert avant le bouton de la page : se remplit-il tout seul ?
[ $E = large ] || { icone "Now Playing"; sleep 2; vue 1; lit 1; }
# Le bouton AFFICHER SUR L'ÉCRAN DE LA VOITURE (centre de la carte), jusqu'à ce que la page dise que l'affichage est en marche.
for i in 1 2 3 4 5 6; do tail -3 /tmp/serveur.txt | grep -q 'on=true' && break; tel tmp; p=$(./ou "$OUT/${P}tmp-tel.png" "AFFICHER SUR" 2>/dev/null) || p="589 1143"; ./clic tel $((${p% *}/3)) $((${p#* }/3)); sleep 4; done; tel 2; heure "page : bouton touché ($i)"
[ $E = large ] || { vue 11; lit 11; sleep 4; vue 12; lit 12; }
accueil; icone "Now Playing"; sleep 3; vue 2; lit 2; mac 2; sleep 2; vue 3; lit 3; sleep 2; vue 4; lit 4; heure "page : écoute"
journal 60s 'process == "mediaremoted" AND (eventMessage CONTAINS[c] "elect" OR eventMessage CONTAINS[c] "active player" OR eventMessage CONTAINS[c] "NowPlayingApplication" OR eventMessage CONTAINS[c] "playbackState")' 120 nelection
journal 20s 'process CONTAINS[c] "carplay" AND (eventMessage CONTAINS[c] "playing" OR eventMessage CONTAINS[c] "artwork")' 120 ncarplay
if [ $E = large ]; then X1=1134 X2=818 Y=480; else X1=665 X2=449 Y=266; fi                      # boutons « suivant » et « lecture »
./clic carplay $X1 $Y; sleep 3; vue 5; lit 5; ./clic carplay $X1 $Y; sleep 3; vue 51; lit 51; ./clic carplay $X1 $Y; sleep 2
./clic carplay $X2 $Y; sleep 3; vue 6; lit 6; tel 6; ./clic carplay $X2 $Y; sleep 3; vue 7; lit 7; heure "page : boutons"

# Réglages de CarPlay → Display → « Show Album Art in Now Playing » : texte de chaque écran, puis l'option touchée.
P=r; n=1; accueil; icone "Settings"; sleep 2; vue 1; lit 1
cherche(){ local i; for i in 1 2 3 4; do p=$(./ou "$OUT/r$n.png" "$1") && return 0; ./clic glissecar $((W/2)) $((H*3/4)) $((W/2)) $((H/4)); sleep 3; n=$((n+1)); vue $n; lit $n; done; return 1; }
for t in Display Appearance; do ./ou "$OUT/r$n.png" Album >/dev/null && break; cherche $t || continue; ./clic carplay ${p% *} ${p#* }; sleep 3; n=$((n+1)); vue $n; lit $n; break; done
if cherche Album; then ./clic carplay ${p% *} ${p#* }; sleep 3; vue 80; lit 80; heure "pochettes : touché en $p"; else heure "pochettes : option introuvable"; fi
accueil; icone "Now Playing"; sleep 3; vue 90; lit 90; sleep 2; vue 91; lit 91; mac 90; heure "écoute avec pochette"

# Navigateur quitté pour une autre app, puis rouvert, puis iPhone verrouillé.
P=n; xcrun simctl launch "$U" com.apple.Preferences; sleep 5; vue 8; lit 8; tel 8; sleep 17; vue 81; lit 81; heure "page : navigateur quitté"
xcrun simctl launch "$U" fr.perso.nav; sleep 6; vue 9; lit 9; tel 9; heure "page : navigateur revenu"
osascript -e 'tell application "System Events" to tell process "Simulator" to perform action "AXRaise" of (first window whose name does not contain "CarPlay")'; menu Device Lock; sleep 5; vue 10; lit 10; tel 10; heure "page : iPhone verrouillé"
sed -E 's/.*\[([^]]*)\].*GET ([^ ]*).*/\1 \2/' /tmp/serveur.txt | grep etat > "$OUT/njournal.txt"
rm -f "$OUT"/*tmp.png "$OUT"/*tmp-tel.png; heure fini
