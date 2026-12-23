#!/bin/bash
# labo5.sh <essai…> : quelles apps CarPlay accepte-t-il dans « À l'écoute » ? Un iPhone simulé tout neuf à chaque essai.
#   nav : navigateur sans son en arrière-plan    navfond : le même, avec    son, sonfond : app native, pareil    safari
ETAPE=-valide; . labo/commun.sh
vue(){ xcrun simctl io "$U" screenshot --display=external "$OUT/$P$1.png" >/dev/null 2>&1; }
tel(){ xcrun simctl io "$U" screenshot "$OUT/$P$1-tel.png" >/dev/null 2>&1; }
borne(){ local s=$1; shift; perl -e 'alarm shift; exec @ARGV' "$s" "$@"; }                       # arrêt au bout de s secondes
lit(){ ./ou "$OUT/$P$1.png" tout | cut -d' ' -f3- | paste -sd'|' - | sed "s/^/$P$1 : /"; }        # tout le texte d'une capture
icone(){ local p i; for i in 1 2 3 4; do vue tmp; p=$(./ou "$OUT/${P}tmp.png" "$1" 2>/dev/null) || return 0; ./clic carplay ${p% *} $((${p#* }-60)); sleep 8; done; echo "« $1 » ne s'ouvre pas"; }
accueil(){ local i; for i in 1 2 3; do vue tmp; ./ou "$OUT/${P}tmp.png" Calendar >/dev/null 2>&1 && return 0; ./clic carplay 53 430; sleep 3; done; echo "accueil introuvable"; }
journal(){ borne 90 xcrun simctl spawn "$U" log show --start "$1" --info --debug --style compact --predicate "$2" 2>/dev/null | cut -c12-420 | head -"$3" > "$OUT/$P$4.txt"; }

defaults write com.apple.CrashReporter DialogType none
RT=$(xcrun simctl list runtimes | grep -oE 'com.apple.CoreSimulator.SimRuntime.iOS-26-[0-9-]+' | sort -V | tail -1); heure "$RT"
swiftc -o clic labo/clic.swift & swiftc -o ou labo/ou.swift & 
app(){ # app <dossier> <source> <identifiant> [clés de plus]
  mkdir -p "$1.app"; xcrun -sdk iphonesimulator swiftc -parse-as-library -target arm64-apple-ios17.0-simulator -o "$1.app/$1" "labo/$2"
  cat > "$1.app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>$3</string><key>CFBundleName</key><string>$1</string><key>CFBundleExecutable</key><string>$1</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string><key>UILaunchScreen</key><dict/>
<key>MFDAuto</key><true/><key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>$4</dict></plist>
P
  codesign -s - "$1.app"; }
FOND='<key>UIBackgroundModes</key><array><string>audio</string></array>'
app nav navigateur.swift fr.perso.nav; app navfond navigateur.swift fr.perso.navfond "$FOND"; app son son.swift fr.perso.son; app sonfond son.swift fr.perso.sonfond "$FOND"; wait; heure compilé
mkdir -p /tmp/web; { echo '<script>'; cat tests/simulateur.js; echo '</script>'; cat index.html; echo "<script>const auto=/Safari\\//.test(navigator.userAgent);
addEventListener('load',()=>setTimeout(()=>{document.querySelector('#bObd').click();setTimeout(()=>{ if(!auto) carStart(); },3000)},1000)); if(auto) addEventListener('click',()=>carStart());
setInterval(()=>fetch('/etat?on='+car.on+'&pause='+(car.snd?car.snd.paused:'-')+'&vis='+document.visibilityState+'&titre='+encodeURIComponent((navigator.mediaSession.metadata||{}).title||'')).catch(()=>{}),1000)</script>"; } > /tmp/web/nav.html
(cd /tmp/web && nohup python3 -u -m http.server 8123 >/tmp/serveur.txt 2>&1 &)

for E in "$@"; do
  P=$E-; U=$(xcrun simctl create MFD com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$RT"); heure "== $E"; xcrun simctl boot "$U"; borne 400 xcrun simctl bootstatus "$U" -b | tail -1
  for s in com.apple.CarPlayApp com.apple.carplayui com.apple.carplaysupport; do xcrun simctl spawn "$U" log config --mode "level:debug" --subsystem $s; done
  [ $E = safari ] || xcrun simctl install "$U" "$E.app"
  open -a Simulator --args -CurrentDeviceUDID "$U"; sleep 10
  borne 60 osascript -e 'tell application "Simulator" to activate' -e 'delay 1' -e 'tell application "System Events" to tell process "Simulator" to click (first menu item of menu 1 of menu item "External Displays" of menu 1 of menu bar item "I/O" of menu bar 1 whose name starts with "CarPlay")'
  sleep 10; ranger; : > /tmp/serveur.txt
  if [ $E = safari ]; then xcrun simctl openurl "$U" http://localhost:8123/nav.html; sleep 20; for i in 1 2 3 4; do ./clic tel 200 $((250+i*40)); sleep 3; tail -3 /tmp/serveur.txt | grep -q 'on=true' && break; done
  else xcrun simctl launch "$U" "fr.perso.$E"; sleep 16; fi
  tel 1; tail -1 /tmp/serveur.txt | cut -c1-200; vue 1; heure "son lancé"
  T=$(date '+%Y-%m-%d %H:%M:%S'); icone "Now Playing"; sleep 3; vue 2; lit 2; sleep 3; vue 3; lit 3
  journal "$T" 'process == "CarPlay" OR process == "CarPlayTemplateUIHost"' 4000 carplay; journal "$T" 'process == "mediaremoted"' 1500 media
  accueil; icone "Now Playing"; sleep 3; vue 4; lit 4; heure "rouvert"
  [ $E = safari ] && xcrun simctl spawn "$U" launchctl list | grep -iE "carplay|news|media" | head
  osascript -e 'quit app "Simulator"'; xcrun simctl shutdown "$U"; sleep 3; xcrun simctl delete "$U"; rm -f "$OUT"/*tmp.png
done
# Comment CarPlay choisit l'app : ses messages, tels qu'ils sont écrits dans le programme du simulateur.
R=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; print([r['runtimeRoot'] for r in json.load(sys.stdin)['runtimes'] if r['identifier']=='$RT'][0])")
find "$R" -path '*CarPlay*' -type f -perm +111 -maxdepth 8 2>/dev/null | head -40 > "$OUT/programmes.txt"
while read -r f; do echo "== $f"; strings -a "$f" | grep -iE "now ?playing|valid for carplay" | sort -u | head -150; done < "$OUT/programmes.txt" > "$OUT/messages.txt"
heure fini
