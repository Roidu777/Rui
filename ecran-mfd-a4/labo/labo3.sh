#!/bin/bash
# labo3.sh <petit|large> : l'app, puis la page dans un navigateur du genre de Bluefy, sur un écran CarPlay de 800 × 480 (petit)
# ou de la taille de celui de l'Audi, 1540 × 720 (large). Captures dans captures-<essai> : a… pour l'app, n… pour la page.
E=$1; ETAPE=-$E; . labo/commun.sh; P=
vue(){ xcrun simctl io "$U" screenshot --display=external "$OUT/$P$1.png" >/dev/null 2>&1; }
tel(){ xcrun simctl io "$U" screenshot "$OUT/$P$1-tel.png" >/dev/null 2>&1; }
mac(){ screencapture -x "$OUT/$P$1-mac.png"; }
borne(){ local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }                       # arrêt au bout de s secondes
# Touche une icône de l'écran CarPlay, au besoin plusieurs fois : le premier toucher peut ne faire que réveiller la fenêtre.
icone(){ local p i; for i in 1 2 3 4 5 6; do vue tmp; p=$(./ou "$OUT/${P}tmp.png" "$1" 2>/dev/null) || { [ $i = 1 ] && echo "pas vu : $1"; return 0; }; ./clic carplay ${p% *} $((${p#* }-60)); sleep 6; done; echo "« $1 » ne s'ouvre pas"; }
bas(){ local h; vue tmp; h=$(sips -g pixelHeight "$OUT/${P}tmp.png" | awk '/pixelHeight/{print $2}'); ./clic carplay 53 $((h-50)); sleep 2; }
accueil(){ local i; for i in 1 2 3; do vue tmp; ./ou "$OUT/${P}tmp.png" Calendar >/dev/null 2>&1 && return 0; bas; done; echo "accueil introuvable"; }
images(){ xcrun simctl spawn "$U" log show --last "$1" --style compact --predicate 'eventMessage CONTAINS[c] "artwork" AND (process CONTAINS[c] "mediaremoted" OR process CONTAINS[c] "webkit" OR process CONTAINS[c] "carplay")' 2>/dev/null \
  | grep -iE "title|mime|width|height|identifier" | cut -c1-160 | tail -200 > "$OUT/$P$2.txt"; }
journal(){ xcrun simctl spawn "$U" log show --last "$1" --style compact --predicate 'eventMessage CONTAINS "MFDLOG"' 2>/dev/null | cut -c1-260 | tail -400 > "$OUT/$P$2.txt"; }
fenetres(){ osascript -l JavaScript -e 'Application("System Events").processes.byName("Simulator").windows().map(w=>w.name()+" "+w.position()+" "+w.size()).join(" ; ")'; }

defaults write com.apple.CrashReporter DialogType none
[ $E = large ] && { defaults write com.apple.iphonesimulator CarPlayExtraOptions -bool YES; export CARW=1540 CARH=720 CARX=${CARX:-250}; }
RT=$(xcrun simctl list runtimes | grep -oE 'com.apple.CoreSimulator.SimRuntime.iOS-26-[0-9-]+' | sort -V | tail -1)
case $RT in *26-2) Y=280 ;; *) Y=266 ;; esac              # hauteur des boutons « suivant » et « lecture » du petit écran : elle dépend d'iOS
U=$(xcrun simctl create MFD com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$RT"); echo "$U" > /tmp/udid; heure "$RT"
xcrun simctl boot "$U"; swiftc -o clic labo/clic.swift; swiftc -o ou labo/ou.swift

# La page, servie par ce Mac, et le navigateur minimal. L'état de la page, chaque seconde, va dans le journal du serveur.
mkdir -p Nav.app /tmp/web; xcrun -sdk iphonesimulator swiftc -parse-as-library -target arm64-apple-ios17.0-simulator -o Nav.app/Nav labo/navigateur.swift
cat > Nav.app/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>fr.perso.nav</string><key>CFBundleName</key><string>Nav</string><key>CFBundleExecutable</key><string>Nav</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string><key>UILaunchScreen</key><dict/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict></dict></plist>
P
codesign -s - Nav.app
{ cat labo/page.html; echo "<script>addEventListener('load',()=>setTimeout(()=>{showPage('p-set');document.querySelector('#carCard').scrollIntoView({block:'center'})},1500));
setInterval(()=>fetch('/etat?on='+car.on+'&pause='+(car.snd?car.snd.paused:'-')+'&vis='+document.visibilityState+'&vue='+car.view+'&titre='+encodeURIComponent((navigator.mediaSession.metadata||{}).title||'')).catch(()=>{}),1000)</script>"; } > /tmp/web/nav.html
(cd /tmp/web && nohup python3 -u -m http.server 8123 >/tmp/serveur.txt 2>&1 &)
# L'app, sans l'accord d'Apple, et son faux adaptateur Wi-Fi.
sudo ifconfig lo0 alias 192.168.0.10 255.255.255.255; nohup node labo/adaptateur.js > /tmp/adaptateur.txt 2>&1 &
cp labo/page.html index.html; bash labo/construire.sh sans-scene; heure construite
borne 400 xcrun simctl bootstatus "$U" -b | tail -1; heure allumé
xcrun simctl install "$U" Nav.app; xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app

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
    mac dialogue$i; borne 20 osascript -e 'tell application "System Events" to tell process "Simulator" to click button "Run" of (first window whose name does not start with "MFD")'
    sleep 6; fenetres | grep -q CarPlay && break
  done
fi
sleep 8; ranger; fenetres; mac 0; vue 0; heure "écran CarPlay ouvert"

# ---------------------------------------------------------------- L'app
P=a
lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 12; tel 1
icone "Now Playing"; sleep 5; vue 2; mac 2; sleep 2; vue 3; sleep 2; vue 4; heure "app : écoute"
if [ $E = petit ]; then
  ./clic carplay 665 $Y; sleep 3; vue 5; ./clic carplay 449 $Y; sleep 3; vue 6; ./clic carplay 449 $Y; sleep 3; vue 7; heure "app : boutons"
  # App fermée, puis lecture depuis la voiture : iOS la rouvre en arrière-plan.
  xcrun simctl terminate "$U" fr.perso.mfd; sleep 3; vue 8; ./clic carplay 449 $Y; sleep 25; vue 9; journal 40s relance; heure "app : relancée par la voiture"
fi
# App rouverte ailleurs qu'en voiture (le simulateur n'a pas de sortie son CarPlay) : elle ne doit rien jouer d'elle-même.
xcrun simctl terminate "$U" fr.perso.mfd; sleep 2; xcrun simctl launch "$U" fr.perso.mfd; sleep 15; vue 10; tel 10; journal 17s ouverture; heure "app : rouverte"
xcrun simctl terminate "$U" fr.perso.mfd; accueil

# ---------------------------------------------------------------- La page, dans le navigateur
P=n
xcrun simctl launch "$U" fr.perso.nav; sleep 12; tel 1
# Le bouton AFFICHER SUR L'ÉCRAN DE LA VOITURE (centre de la carte), jusqu'à ce que la page dise que l'affichage est en marche.
for i in 1 2 3 4 5 6; do tail -3 /tmp/serveur.txt | grep -q 'on=true' && break; tel tmp; p=$(./ou "$OUT/${P}tmp-tel.png" "AFFICHER SUR" 2>/dev/null) || p="589 1143"; ./clic tel $((${p% *}/3)) $((${p#* }/3)); sleep 4; done; tel 2; heure "page : bouton touché ($i)"
icone "Now Playing"; sleep 3; vue 2; mac 2; sleep 2; vue 3; sleep 2; vue 4; images 30s images; heure "page : écoute"
if [ $E = petit ]; then ./clic carplay 665 $Y; sleep 3; vue 5; ./clic carplay 449 $Y; sleep 3; vue 6; tel 6; ./clic carplay 449 $Y; sleep 3; vue 7; heure "page : boutons"; fi
menu Device Home; sleep 6; vue 8; heure "page : navigateur quitté"
xcrun simctl launch "$U" fr.perso.nav; sleep 6; vue 9; tel 9; heure "page : navigateur revenu"
menu Device Lock; sleep 6; vue 10; heure "page : iPhone verrouillé"; sleep 5
sed -E 's/.*\[([^]]*)\].*GET ([^ ]*).*/\1 \2/' /tmp/serveur.txt | grep etat > "$OUT/njournal.txt"
rm -f "$OUT"/*tmp.png "$OUT"/*tmp-tel.png; ls ~/Library/Logs/DiagnosticReports | grep -iE "mfd|nav|carplay" | head; cp ~/Library/Logs/DiagnosticReports/MFD*.ips "$OUT"/ 2>/dev/null; heure fini
