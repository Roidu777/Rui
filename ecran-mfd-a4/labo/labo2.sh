#!/bin/bash
# labo2.sh <page|nav|navlarge|app|app2|large> : un essai par Mac, en parallèle. Captures dans captures-<essai>.
E=$1; ETAPE=-$E; . labo/commun.sh
borne(){ local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }                       # arrêt au bout de s secondes
nul(){ ps ax | grep '[m]ediaremoted' | grep -i simruntime | awk '{print $1}' | xargs kill -9; sleep 3; }
# Touche une icône de l'écran CarPlay, au besoin plusieurs fois : le premier toucher peut ne faire que réveiller la fenêtre.
icone(){ local p i; for i in 1 2 3 4 5 6; do vue tmp; p=$(./ou "$OUT/tmp.png" "$1") || { [ $i = 1 ] && echo "pas vu : $1"; return 0; }; ./clic carplay ${p% *} $((${p#* }-60)); sleep 6; done; echo "« $1 » ne s'ouvre pas"; }
doigt(){ local p; tel tmp; p=$(./ou "$OUT/tmp-tel.png" "$1") || { echo "pas vu sur l'iPhone : $1"; return 1; }; ./clic tel $((${p% *}/3)) $((${p#* }/3)); }
bas(){ local h; vue tmp; h=$(sips -g pixelHeight "$OUT/tmp.png" | awk '/pixelHeight/{print $2}'); ./clic carplay 53 $((h-50)); sleep 2; }
accueil(){ local i; for i in 1 2 3; do vue tmp; ./ou "$OUT/tmp.png" Calendar >/dev/null && return 0; bas; done; echo "accueil introuvable"; }
images(){ xcrun simctl spawn "$U" log show --last "$1" --style compact --predicate 'eventMessage CONTAINS[c] "artwork" AND (process CONTAINS[c] "mediaremoted" OR process CONTAINS[c] "webkit" OR process CONTAINS[c] "carplay")' 2>/dev/null \
  | grep -iE "title|mime|width|height|identifier" | cut -c1-160 | tail -200 > "$OUT/$2.txt"; }
journal(){ xcrun simctl spawn "$U" log show --last "$1" --style compact --predicate 'eventMessage CONTAINS "MFDLOG" OR (process == "mediaremoted" AND eventMessage CONTAINS[c] "command" AND eventMessage CONTAINS[c] "mfd")' 2>/dev/null | cut -c1-330 | tail -400 > "$OUT/$2.txt"; }
defaults write com.apple.CrashReporter DialogType none
case $E in *large) defaults write com.apple.iphonesimulator CarPlayExtraOptions -bool YES; export CARW=1540 CARH=720 CARX=250 ;; esac       # écran de la taille de celui de l'Audi
RT=$(xcrun simctl list runtimes | grep -oE 'com.apple.CoreSimulator.SimRuntime.iOS-26-[0-9-]+' | sort -V | tail -1)
case $RT in *26-2) Y=280 ;; *) Y=266 ;; esac              # hauteur des boutons « suivant » et « lecture » : elle dépend d'iOS
U=$(xcrun simctl create MFD com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$RT"); echo "$U" > /tmp/udid; heure "$RT"
xcrun simctl boot "$U"; swiftc -o clic labo/clic.swift; swiftc -o ou labo/ou.swift
if [ ${E#nav} != $E ]; then
  mkdir -p Nav.app /tmp/web; xcrun -sdk iphonesimulator swiftc -parse-as-library -target arm64-apple-ios17.0-simulator -o Nav.app/Nav labo/navigateur.swift
  cat > Nav.app/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>fr.perso.nav</string><key>CFBundleName</key><string>Nav</string><key>CFBundleExecutable</key><string>Nav</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string><key>UILaunchScreen</key><dict/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict></dict></plist>
P
  codesign -s - Nav.app; heure "navigateur construit"
  { cat labo/page.html; echo "<script>addEventListener('load',()=>setTimeout(()=>{showPage('p-set');document.querySelector('#carCard').scrollIntoView({block:'center'})},1500));
  // L'état de la page, chaque seconde, dans le journal du serveur.
  setInterval(()=>fetch('/etat?on='+car.on+'&pause='+(car.snd?car.snd.paused:'-')+'&vis='+document.visibilityState+'&vue='+car.view+'&titre='+encodeURIComponent((navigator.mediaSession.metadata||{}).title||'')).catch(()=>{}),1000)</script>"; } > /tmp/web/nav.html
  (cd /tmp/web && nohup python3 -u -m http.server 8123 >/tmp/serveur.txt 2>&1 &)
elif [ $E != page ]; then
  sudo ifconfig lo0 alias 192.168.0.10 255.255.255.255; nohup node labo/adaptateur.js > /tmp/adaptateur.txt 2>&1 &
  cp labo/page.html index.html; bash labo/construire.sh $([ $E = app2 ] && echo sans || echo sans-scene); heure construite
fi
borne 400 xcrun simctl bootstatus "$U" -b | tail -1; heure allumé
case $E in page) ;; nav*) xcrun simctl install "$U" Nav.app ;; *) xcrun simctl install "$U" carplay/build/Debug-iphonesimulator/MFD.app ;; esac
open -a Simulator --args -CurrentDeviceUDID "$U"; sleep 12
borne 40 osascript -e 'tell application "Simulator" to activate' -e 'delay 1' -e 'tell application "System Events" to tell process "Simulator" to get name of every menu item of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1'
borne 40 osascript -e 'tell application "Simulator" to activate' -e 'delay 1' -e 'tell application "System Events" to tell process "Simulator" to click (first menu item of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1 whose name starts with "CarPlay")'
sleep 5
if [ ${E%large} != $E ]; then
  mac 1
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
  mac 2; borne 20 osascript -e 'tell application "System Events" to tell process "Simulator" to click button "Run" of (first window whose name does not start with "MFD")'
fi
sleep 8; ranger; mac 0; vue 0; heure "écran CarPlay ouvert"
case $E in
nav*)
  xcrun simctl launch "$U" fr.perso.nav; sleep 12; tel 1
  # Le bouton AFFICHER SUR L'ÉCRAN DE LA VOITURE (centre de la carte), jusqu'à ce que la page dise que l'affichage est en marche.
  for i in 1 2 3 4 5 6; do tail -3 /tmp/serveur.txt | grep -q 'on=true' && break; doigt "AFFICHER SUR" || ./clic tel 196 381; sleep 4; done; tel 2; heure "bouton touché ($i)"
  icone "Now Playing"; sleep 3; vue 2; mac 2; sleep 2; vue 3; sleep 2; vue 31; images 30s journal-nav; heure écoute
  if [ $E = nav ]; then ./clic carplay 665 $Y; sleep 3; vue 4; ./clic carplay 449 $Y; sleep 3; vue 5; tel 5; ./clic carplay 449 $Y; sleep 3; vue 6; heure boutons; fi
  menu Device Home; sleep 6; vue 7; heure "navigateur quitté"
  xcrun simctl launch "$U" fr.perso.nav; sleep 6; vue 8; tel 8; heure "navigateur revenu"
  menu Device Lock; sleep 6; vue 9; heure "iPhone verrouillé"; sleep 5; sed -E 's/.*\[([^]]*)\].*GET ([^ ]*).*/\1 \2/' /tmp/serveur.txt | grep etat > "$OUT/journal-page.txt" ;;
page)
  mkdir -p /tmp/web; cp labo/pochette.html /tmp/web/; { echo "<script>localStorage.setItem('mfd.voiture','true')</script>"; cat labo/page.html; } > /tmp/web/index.html
  (cd /tmp/web && nohup python3 -m http.server 8123 >/dev/null 2>&1 &)
  python3 - <<'P'
import zlib,struct
w=512; raw=b''.join(b'\0'+b'\xff\xff\xff'*w for _ in range(w))
def ch(t,d): return struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d))
open('/tmp/web/carre.png','wb').write(b'\x89PNG\r\n\x1a\n'+ch(b'IHDR',struct.pack('>IIBBBBB',w,w,8,2,0,0,0))+ch(b'IDAT',zlib.compress(raw))+ch(b'IEND',b''))
P
  # Le premier toucher ferme la bulle d'aide de Safari, le second démarre le son.
  xcrun simctl openurl "$U" "http://localhost:8123/pochette.html"; sleep 30; ./clic tel 200 400; sleep 3; tel 1; ./clic tel 200 300; sleep 3; tel 2
  icone "Now Playing"; sleep 4; for i in 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25; do vue $i; sleep 2; done; tel 25; images 100s journal-images; heure images
  # La vraie page : le bouton CONNECTER L'ADAPTATEUR relance l'affichage (Safari dit ensuite qu'il ne connaît pas le Bluetooth).
  xcrun simctl openurl "$U" "http://localhost:8123/index.html"; sleep 12; ./clic tel 200 666; sleep 4; tel 3; vue 3; mac 3; sleep 2; vue 4; images 20s journal-page
  ./clic carplay 665 $Y; sleep 3; vue 5; tel 5; ./clic carplay 449 $Y; sleep 3; vue 6; sleep 3; vue 61; tel 6; ./clic carplay 449 $Y; sleep 3; vue 62 ;;
app|app2|large)
  lance "webkit.messageHandlers.mfd.postMessage('connectWifi'); showPage('p-set'); carStart()"; sleep 12; tel 1
  icone "Now Playing"; sleep 5; vue 2; mac 2; sleep 2; vue 3; sleep 2; vue 30; heure écoute
  if [ $E != large ]; then ./clic carplay 665 $Y; sleep 3; vue 31; ./clic carplay 449 $Y; sleep 3; vue 32; ./clic carplay 449 $Y; sleep 3; vue 33; tel 33; fi
  accueil; bas; sleep 3; vue 4; mac 4; bas; sleep 2; vue 5; heure "tableau de bord"
  accueil; icone "Now Playing"; menu Device "App Switcher"; sleep 4; tel 6; ./clic glisse 200 430 200 40; sleep 5; tel 7; vue 7; mac 7; heure "app balayée"
  # Lecture depuis la voiture, app fermée : iOS la rouvre en arrière-plan.
  if [ $E != large ]; then ./clic carplay 449 $Y; sleep 15; vue 8; mac 8; sleep 3; vue 81; journal 60s journal-relance1; xcrun simctl spawn "$U" launchctl list | grep -i perso
    xcrun simctl terminate "$U" fr.perso.mfd; sleep 3; vue 9; ./clic carplay 449 $Y; sleep 15; vue 91; mac 91; sleep 20; vue 92; journal 90s journal-relance2; ./clic carplay 449 $Y; sleep 3; vue 93; heure relancée
    # App rouverte ailleurs qu'en voiture (le simulateur n'a pas de sortie son CarPlay) : elle ne doit rien jouer d'elle-même.
    xcrun simctl terminate "$U" fr.perso.mfd; sleep 2; xcrun simctl launch "$U" fr.perso.mfd; sleep 20; vue 94; tel 94; journal 22s journal-ouverture; heure rouverte; fi
  menu Device Home ;;
esac
rm -f "$OUT/tmp.png" "$OUT/tmp-tel.png"; ls ~/Library/Logs/DiagnosticReports | grep -iE "mfd|carplay" | head; cp ~/Library/Logs/DiagnosticReports/MFD*.ips "$OUT"/ 2>/dev/null; heure fini
