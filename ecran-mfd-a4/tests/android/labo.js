// Laboratoire (temporaire) : quel effet de la page fait planter les vieux composants web ? node labo.js <dossier>
const { execFile } = require('child_process'), fs = require('fs'), http = require('http'), path = require('path');
const OUT = process.argv[2] || '.', sleep = ms => new Promise(r => setTimeout(r, ms)); fs.mkdirSync(OUT, { recursive: true });
const run = (a, enc = 'utf8') => new Promise(ok => execFile('adb', a, { encoding: enc, timeout: 60000, maxBuffer: 1 << 26 }, (e, o) => ok(o || '')));
const sh = c => run(['shell', c]);
const src = fs.readFileSync(path.join(__dirname, '..', '..', 'index.html'), 'utf8');
const css = s => src.replace('</head>', `<style>${s}</style></head>`);
const V = {
  'telle quelle': src,
  'sans lueur': css('*,*::before,*::after{text-shadow:none!important;box-shadow:none!important}'),
  'sans lueur de texte': css('*,*::before,*::after{text-shadow:none!important}'),
  'sans espacement': css('*{letter-spacing:0!important}'),
  'police sans': css('*{font-family:sans-serif!important}'),
  'police serif': css('*{font-family:serif!important}'),
  'sans balayage': css('body::after{display:none!important}'),
  'sans animation': css('*{animation:none!important;transition:none!important}'),
  'sans rotation': css('*{transform:none!important}'),
  'sans canvas ni svg': css('canvas,svg{display:none!important}'),
  'sans calque': css('*,*::before,*::after{will-change:auto!important;backface-visibility:visible!important}'),
  'sans texte': css('*{color:transparent!important;text-shadow:none!important;font-size:0!important}'),
  'texte simple': '<!DOCTYPE html><body style="background:#020604;color:#3dff9a;font:40px monospace">BOOST 1.12 bar<p>TEMP. EAU 90 °C</p></body>',
  'texte simple avec lueur': '<!DOCTYPE html><body style="background:#020604;color:#3dff9a;font:40px monospace;text-shadow:0 0 12px #3dff9a">BOOST 1.12 bar<p>TEMP. EAU 90 °C</p></body>',
  'texte qui change': '<!DOCTYPE html><body style="background:#020604;color:#3dff9a;font:40px monospace;text-shadow:0 0 12px #3dff9a"><p id=a></p><script>setInterval(()=>a.textContent=(Math.random()*9).toFixed(2)+" bar",50)</script></body>',
};
const names = Object.keys(V);
http.createServer((q, r) => { const n = names[+q.url.slice(2)]; r.writeHead(n ? 200 : 404, { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store' }); r.end(n ? V[n] : ''); }).listen(8099, '0.0.0.0');
(async () => {
  console.log('Android', (await sh('getprop ro.build.version.release')).trim(), (await sh('dumpsys webviewupdate | grep -i "current webview"')).trim());
  const shell = (await sh('pm list packages')).match(/package:(\S*webview_shell\S*)/); if (!shell) { console.log('pas d\'app de test web'); process.exit(0); }
  await sh('settings put secure immersive_mode_confirmations confirmed');
  for (let i = 0; i < names.length; i++) {
    await sh(`am force-stop ${shell[1]}; logcat -c`);
    await sh(`am start -W -a android.intent.action.VIEW -d http://10.0.2.2:8099/v${i} -p ${shell[1]}`); await sleep(7000);
    const log = await sh('logcat -d -b main -b crash'), n = (log.match(/Invalid font buffer/g) || []).length, dead = /Fatal signal/.test(log);
    const other = [...new Set((log.match(/(?:E|F) chromium: .*|SkGlyph.*fatal.*/g) || []).filter(x => !/font buffer|filesystem_posix/.test(x)).map(x => x.slice(0, 150)))].slice(0, 2);
    console.log(`${dead ? '✗ PLANTE' : '✓ tient '}  ${names[i]}  (polices refusées : ${n})`, other.join(' | '));
    if (i < 5 || dead) fs.writeFileSync(path.join(OUT, `v${i}.png`), await run(['exec-out', 'screencap', '-p'], null));
  }
  process.exit(0);
})();
