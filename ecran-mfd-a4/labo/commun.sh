# Outils communs des essais : captures de l'écran CarPlay (vue), du téléphone (tel), du Mac (mac), film de l'écran CarPlay, lancement de l'app.
OUT="$PWD/captures$ETAPE"; mkdir -p "$OUT"; U=$(cat /tmp/udid 2>/dev/null)
heure(){ echo "--- $(date +%T) $*"; }
vue(){ xcrun simctl io "$U" screenshot --display=external "$OUT/$1.png" >/dev/null 2>&1; }
tel(){ xcrun simctl io "$U" screenshot "$OUT/$1-tel.png" >/dev/null 2>&1; }
mac(){ screencapture -x "$OUT/$1-mac.png"; }
film(){ set -m; xcrun simctl io "$U" recordVideo --display=external --codec=h264 --force "$OUT/$1.mov" >/dev/null 2>&1 & local p=$!; set +m      # set -m : sinon bash fait ignorer l'arrêt (SIGINT) au film
  sleep "$2"; kill -INT $p; for i in $(seq 1 16); do kill -0 $p 2>/dev/null || return 0; sleep .5; done; echo "film $1 bloqué"; kill -9 $p; }
lance(){ SIMCTL_CHILD_MFD_JS="$1" xcrun simctl launch --terminate-running-process "$U" fr.perso.mfd; }
# Éléments visibles d'une fenêtre du simulateur (nom, rôle, position, taille).
ax(){ osascript -l JavaScript - "$1" <<'J'
function run(a){ const p=Application('System Events').processes.byName('Simulator'), out=[];
  const w=p.windows().find(w=>{ try{ return w.name().includes(a[0]); }catch(e){ return false; } }); if(!w) return 'fenêtre absente : '+p.windows().map(w=>w.name()).join(' | ');
  (function f(e,d){ if(d>12||out.length>150) return; let l=[]; try{ l=e.uiElements(); }catch(x){}
    for(const c of l){ let s='  '.repeat(d); for(const k of ['role','description','title','value']) try{ const v=c[k](); if(v) s+=String(v).slice(0,60)+' | '; }catch(x){}
      try{ s+=c.position()+' '+c.size(); }catch(x){} out.push(s); f(c,d+1); } })(w,0);
  return out.join('\n'); }
J
}
# Menu du simulateur : menu <menu> <élément>, et écran externe : ecran <CarPlay|Disabled>.
menu(){ osascript -e 'tell application "Simulator" to activate' -e "tell application \"System Events\" to tell process \"Simulator\" to click menu item \"$2\" of menu 1 of menu bar item \"$1\" of menu bar 1"; }
ecran(){ osascript -e 'tell application "Simulator" to activate' -e "tell application \"System Events\" to tell process \"Simulator\" to click (first menu item of menu 1 of menu item \"External Displays\" of menu 1 of menu bar item \"I/O\" of menu bar 1 whose name starts with \"$1\")"; }
# Écarte les deux fenêtres du simulateur : l'une cachait l'autre et recevait les touchers.
ranger(){ osascript -e 'tell application "Simulator" to activate' -e 'tell application "System Events" to tell process "Simulator"' -e 'set position of (first window whose name contains "CarPlay") to {'${CARX:-470}', 60}' -e 'set position of (first window whose name does not contain "CarPlay") to {60, 31}' -e 'end tell'; ./clic liste; }
