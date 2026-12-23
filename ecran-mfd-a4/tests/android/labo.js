// Laboratoire (temporaire) : quel effet de la page fait planter les vieux composants web ? node labo.js <dossier>
const { execFile } = require('child_process'), fs = require('fs'), http = require('http'), path = require('path');
const OUT = process.argv[2] || '.', sleep = ms => new Promise(r => setTimeout(r, ms)); fs.mkdirSync(OUT, { recursive: true });
const run = (a, enc = 'utf8') => new Promise(ok => execFile('adb', a, { encoding: enc, timeout: 60000, maxBuffer: 1 << 26 }, (e, o) => ok(o || '')));
const sh = c => run(['shell', c]);
const src = fs.readFileSync(path.join(__dirname, '..', '..', 'index.html'), 'utf8');
const css = s => src.replace('</head>', `<style>${s}</style></head>`);
const only = s => css('header,nav,main,#cta,#wm,#alert,#shift{display:none!important}' + s);
const before = js => src.replace('<script>', `<script>${js}</script><script>`);
const plain = (style, body) => `<!DOCTYPE html><meta charset="utf-8"><body style="margin:0;background:#020604;color:#3dff9a;font-family:monospace;${style}">${body}</body>`;
const sizes = (a, b, pas, txt) => { let s = ''; for (let i = a; i <= b; i += pas) s += `<span style="font-size:${i}px">${txt} </span>`; return s; };
const probe = `<script>setTimeout(()=>{ let n=0,t=performance.now(); (function f(){ const d=performance.now()-t; if(d<3000){ n++; requestAnimationFrame(f); } else console.log('MESURE '+innerWidth+'x'+innerHeight+' dpr '+devicePixelRatio+' '+Math.round(n/d*1000)+' images/s, cartes '+Math.round(document.querySelector('main.active').getBoundingClientRect().width)); })(); },3000)</script>`;
const vp = c => src.replace(/<meta name="viewport"[^>]*>/, `<meta name="viewport" content="${c}">`).replace('</html>', probe + '</html>').replace(/$/, m => src.includes('</html>') ? '' : probe);
const ORIG = 'width=device-width, initial-scale=1, viewport-fit=cover';
const V = {
  'telle quelle': vp(ORIG),
  'largeur 1024, échelle 1': vp('width=1024, initial-scale=1'),
  'largeur 1024': vp('width=1024'),
  'largeur appareil sans échelle': vp('width=device-width'),
  'échelle 1 sans largeur': vp('initial-scale=1'),
  'échelle minimale 0,5': vp('width=device-width, initial-scale=1, minimum-scale=0.5'),
  'échelle minimale et maximale 1': vp('width=device-width, initial-scale=1, minimum-scale=1, maximum-scale=1, user-scalable=no'),
  'largeur calculée par la page': vp(ORIG).replace(/(<meta name="viewport"[^>]*>)/, `$1<script>document.querySelector('meta[name=viewport]').content='width='+(innerWidth||screen.width)+', initial-scale=1, viewport-fit=cover'</script>`),
  'telle quelle, densité 240 @240': vp(ORIG),
  'largeur calculée par la page @240': vp(ORIG).replace(/(<meta name="viewport"[^>]*>)/, `$1<script>document.querySelector('meta[name=viewport]').content='width='+(innerWidth||screen.width)+', initial-scale=1, viewport-fit=cover'</script>`),
  'telle quelle, densité 120 @120': vp(ORIG),
  'telle quelle, densité 320 @320': vp(ORIG),
};
const names = Object.keys(V);
http.createServer((q, r) => { const n = names[+q.url.slice(2)]; r.writeHead(n ? 200 : 404, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }); r.end(n ? V[n] : ''); }).listen(8099, '0.0.0.0');
(async () => {
  console.log('Android', (await sh('getprop ro.build.version.release')).trim(), (await sh('dumpsys webviewupdate | grep -i "current webview"')).trim());
  const shell = (await sh('pm list packages')).match(/package:(\S*webview_shell\S*)/); if (!shell) { console.log('pas d\'app de test web'); process.exit(0); }
  await sh('settings put secure immersive_mode_confirmations confirmed');
  for (let i = 0; i < names.length; i++) {
    const dens = (names[i].match(/@(\d+)/) || [])[1]; await sh(dens ? `wm density ${dens}` : 'wm density reset');
    await sh(`am force-stop ${shell[1]}; logcat -c`); await sleep(500);
    await sh(`am start -W -a android.intent.action.VIEW -d http://10.0.2.2:8099/v${i} -p ${shell[1]}`); await sleep(9000);
    const log = await sh('logcat -d -b main -b crash'), n = (log.match(/Invalid font buffer/g) || []).length, dead = /Fatal signal/.test(log);
    const other = [...new Set((log.match(/(?:E|F) chromium: .*|SkGlyph.*fatal.*/g) || []).filter(x => !/font buffer|filesystem_posix/.test(x)).map(x => x.slice(0, 150)))].slice(0, 2);
    console.log(`${dead ? '✗ PLANTE' : '✓ tient '}  ${names[i]}  (polices refusées : ${n}) ${(log.match(/MESURE [^"]*/) || [''])[0]}`);
    if (!dead) fs.writeFileSync(path.join(OUT, `v${i}.png`), await run(['exec-out', 'screencap', '-p'], null));
  }
  process.exit(0);
})();
