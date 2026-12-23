# Outils communs des essais : captures de l'écran CarPlay (vue), du téléphone (tel), du Mac (mac), film de l'écran CarPlay, lancement de l'app.
OUT="$PWD/captures$ETAPE"; mkdir -p "$OUT"; U=$(cat /tmp/udid 2>/dev/null)
heure(){ echo "--- $(date +%T) $*"; }
vue(){ xcrun simctl io "$U" screenshot --display=external "$OUT/$1.png" >/dev/null 2>&1; }
tel(){ xcrun simctl io "$U" screenshot "$OUT/$1-tel.png" >/dev/null 2>&1; }
mac(){ screencapture -x "$OUT/$1-mac.png"; }
film(){ xcrun simctl io "$U" recordVideo --display=external --codec=h264 --force "$OUT/$1.mov" >/dev/null 2>&1 & local p=$!; sleep "$2"; kill -INT $p; wait $p; }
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
