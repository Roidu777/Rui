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
const still = src.replace(/<script>[\s\S]*<\/script>/, '');          // page sans programme
const VP = '<meta name="viewport" content="width=device-width, initial-scale=1">';
const TXT = 'MULTI FUNCTION DISPLAY 14.2V 01:12<p>BOOST 1.12 bar<p>TEMP. EAU 90 °C';
const pg = (style, head = VP, html = '', body = TXT) => `<!DOCTYPE html><html ${html}><head><meta charset="utf-8">${head}<style>body{margin:0;background:#020604;color:#3dff9a;font:20px monospace;${style}}</style></head><body>${body}</body></html>`;
const V = {
  'page sans programme': still,
  'sans échelle fixe (viewport)': still.replace(/<meta name="viewport"[^>]*>/, ''),
  'viewport simple': still.replace(/<meta name="viewport"[^>]*>/, VP),
  'sans langue': still.replace('<html lang="fr">', '<html>'),
  'échelle 1,02': still.replace('initial-scale=1', 'initial-scale=1.02'),
  'échelle 1,25': still.replace('initial-scale=1', 'initial-scale=1.25'),
  'texte géométrique': still.replace('</head>', '<style>*{text-rendering:geometricPrecision!important}</style></head>'),
  'texte lisible': still.replace('</head>', '<style>*{text-rendering:optimizeLegibility!important}</style></head>'),
  'sans fixe': still.replace('</head>', '<style>*,*::before,*::after{position:static!important;transform:none!important}</style></head>'),
  'sans fond de carte': still.replace('</head>', '<style>*{background:none!important}</style></head>'),
  'fond opaque partout': still.replace('</head>', '<style>*{background:#020604!important}</style></head>'),
  'sans opacité': still.replace('</head>', '<style>*{opacity:1!important}</style></head>'),
  'sans débordement masqué': still.replace('</head>', '<style>*{overflow:visible!important}</style></head>'),
  'simple, échelle fixe': pg(''),
  'simple, sans échelle': pg('', ''),
  'simple, langue fr': pg('', VP, 'lang="fr"'),
  'simple, espacement': pg('letter-spacing:.15em'),
  'simple, lueur': pg('text-shadow:0 0 8px #3dff9a'),
  'simple, calque dessus': pg('', VP + '<style>body::after{content:"";position:fixed;top:0;right:0;bottom:0;left:0;background:rgba(0,0,0,.1);transform:translateZ(0)}</style>'),
  'simple, trois calques de texte': pg('', VP, '', ['MULTI 14.2V', 'BOOST 1.12', 'EAU 90 °C'].map(x => `<div style="transform:translateZ(0);margin:20px">${x}</div>`).join('')),
  'simple, dix tailles': pg('', VP, '', sizes(9, 60, 5, 'BOOST 1.12')),
  'simple, dix tailles décimales': pg('', VP, '', sizes(9.4, 60, 5.3, 'BOOST 1.12')),
  'simple, taille 12,36': pg('font-size:12.36px'),
  'simple, gras': pg('font-weight:bold'),
  'simple, beaucoup de lettres': pg('', VP, '', 'ABCDEFGHIJKLMNOPQRSTUVWXYZ abcdefghijklmnopqrstuvwxyz 0123456789 .,;:!?%°()/-+ '.repeat(12)),
};
const names = Object.keys(V);
http.createServer((q, r) => { const n = names[+q.url.slice(2)]; r.writeHead(n ? 200 : 404, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }); r.end(n ? V[n] : ''); }).listen(8099, '0.0.0.0');
(async () => {
  console.log('Android', (await sh('getprop ro.build.version.release')).trim(), (await sh('dumpsys webviewupdate | grep -i "current webview"')).trim());
  const shell = (await sh('pm list packages')).match(/package:(\S*webview_shell\S*)/); if (!shell) { console.log('pas d\'app de test web'); process.exit(0); }
  await sh('settings put secure immersive_mode_confirmations confirmed');
  for (let i = 0; i < names.length; i++) {
    await sh(`am force-stop ${shell[1]}; logcat -c`);
    await sh(`am start -W -a android.intent.action.VIEW -d http://10.0.2.2:8099/v${i} -p ${shell[1]}`); await sleep(4500);
    const log = await sh('logcat -d -b main -b crash'), n = (log.match(/Invalid font buffer/g) || []).length, dead = /Fatal signal/.test(log);
    const other = [...new Set((log.match(/(?:E|F) chromium: .*|SkGlyph.*fatal.*/g) || []).filter(x => !/font buffer|filesystem_posix/.test(x)).map(x => x.slice(0, 150)))].slice(0, 2);
    console.log(`${dead ? '✗ PLANTE' : '✓ tient '}  ${names[i]}  (polices refusées : ${n})`, other.join(' | '));
    if (!dead) fs.writeFileSync(path.join(OUT, `v${i}.png`), await run(['exec-out', 'screencap', '-p'], null));
  }
  process.exit(0);
})();
