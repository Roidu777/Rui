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
const V = {
  'telle quelle': src,
  'sans filigrane DÉMO': css('#wm{display:none!important}'),
  'sans en-tête': css('header{display:none!important}'),
  'sans onglets': css('nav{display:none!important}'),
  'sans bouton connecter': css('#cta{display:none!important}'),
  'sans cartes': css('main{display:none!important}'),
  'seulement filigrane': only('body #wm{display:block!important}'),
  'seulement en-tête': only('body header{display:flex!important}'),
  'seulement onglets': only('body nav{display:flex!important}'),
  'seulement bouton connecter': only('body #cta{display:block!important}'),
  'seulement cartes': only('body main.active{display:grid!important}'),
  'une seule taille de texte': css('*{font-size:16px!important}'),
  'chiffres ordinaires': css('*{font-variant-numeric:normal!important}'),
  'sans gras': css('*{font-weight:normal!important}'),
  'sans accents ni symboles': src.replace(/<\/head>[\s\S]*?<script>/, m => m.replace(/[^\x00-\x7f]/g, 'x')),
  'image fixe': before('window.requestAnimationFrame=()=>0;'),
  'cinq images par seconde': before('window.requestAnimationFrame=f=>setTimeout(()=>f(performance.now()),200);'),
  'sans programme': src.replace(/<script>[\s\S]*<\/script>/, ''),
  'symboles': plain('font-size:40px', '▲ ✓ ⚠ • … » « É ° — ● ■ → ◀'),
  'symbole attention': plain('font-size:40px', '⚠ ⚠ 90'),
  'très grand texte': plain('', '<div style="font-size:300px">DÉMO</div>'),
  'très grand texte tourné': plain('', '<div style="font-size:200px;transform:rotate(-10deg);opacity:.1">DÉMO</div>'),
  'beaucoup de tailles': plain('', sizes(8, 90, 2, 'BOOST 1.12 bar')),
  'beaucoup de lettres': plain('font-size:18px', 'ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz 0123456789 .,;:!?%°()/-+ '.repeat(12)),
  'texte en svg': plain('', '<svg viewBox="0 0 300 260" width="600"><text x="20" y="80" fill="#3dff9a" font-size="40">1.12</text><text x="20" y="140" fill="#3dff9a" font-size="12">DEMANDÉ 1.21</text></svg>'),
};
const names = Object.keys(V);
http.createServer((q, r) => { const n = names[+q.url.slice(2)]; r.writeHead(n ? 200 : 404, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }); r.end(n ? V[n] : ''); }).listen(8099, '0.0.0.0');
(async () => {
  console.log('Android', (await sh('getprop ro.build.version.release')).trim(), (await sh('dumpsys webviewupdate | grep -i "current webview"')).trim());
  const shell = (await sh('pm list packages')).match(/package:(\S*webview_shell\S*)/); if (!shell) { console.log('pas d\'app de test web'); process.exit(0); }
  await sh('settings put secure immersive_mode_confirmations confirmed');
  for (let i = 0; i < names.length; i++) {
    await sh(`am force-stop ${shell[1]}; logcat -c`);
    await sh(`am start -W -a android.intent.action.VIEW -d http://10.0.2.2:8099/v${i} -p ${shell[1]}`); await sleep(6000);
    const log = await sh('logcat -d -b main -b crash'), n = (log.match(/Invalid font buffer/g) || []).length, dead = /Fatal signal/.test(log);
    const other = [...new Set((log.match(/(?:E|F) chromium: .*|SkGlyph.*fatal.*/g) || []).filter(x => !/font buffer|filesystem_posix/.test(x)).map(x => x.slice(0, 150)))].slice(0, 2);
    console.log(`${dead ? '✗ PLANTE' : '✓ tient '}  ${names[i]}  (polices refusées : ${n})`, other.join(' | '));
    if (!dead) fs.writeFileSync(path.join(OUT, `v${i}.png`), await run(['exec-out', 'screencap', '-p'], null));
  }
  process.exit(0);
})();
