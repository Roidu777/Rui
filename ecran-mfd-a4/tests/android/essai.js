// Essai de l'app Android dans un vrai Android (émulateur), avec un faux adaptateur OBD Wi-Fi.
// Lancé par .github/workflows/android-mfd.yml : node essai.js <app-debug.apk> <app-release.apk> <dossier des captures>
//
// L'adaptateur est celui de ../simulateur.js, branché sur une prise réseau : l'ordinateur doit avoir l'adresse 192.168.0.10
// (sudo ip addr add 192.168.0.10/32 dev lo), l'émulateur y accède comme à un adaptateur Wi-Fi. La page est pilotée par le
// protocole de débogage du composant web, ouvert seulement dans la version d'essai (debug) de l'app.
const { execFile } = require('child_process');
const fs = require('fs'), net = require('net'), path = require('path'), vm = require('vm');
const [, , DEBUG, RELEASE, OUT = '.'] = process.argv;
const APP = 'fr.perso.mfd', sleep = ms => new Promise(r => setTimeout(r, ms));
// Commandes vers Android, sans bloquer : le faux adaptateur doit continuer à répondre pendant ce temps.
const run = (args, encoding = 'utf8') => new Promise((ok, ko) => execFile('adb', args, { encoding, timeout: 180000, maxBuffer: 1 << 26 },
  (e, out, err) => e ? ko(new Error(`adb ${args.join(' ')} : ${String(out)}${String(err)}`.slice(0, 600))) : ok(encoding ? out.trim() : out)));
const adb = (...a) => run(a), sh = c => run(['shell', c]).catch(e => e.message);
const key = k => sh('input keyevent KEYCODE_' + k);
const assert = (c, m) => { if (!c) throw new Error(m); };
async function until(what, ms, fn) {
  let v; const end = Date.now() + ms;
  while (Date.now() < end) { try { v = await fn(); if (v) return v; } catch (e) { v = e.message; } await sleep(300); }
  throw new Error('jamais arrivé : ' + what + (v ? ' (' + v + ')' : ''));
}
let API = 0;
fs.mkdirSync(OUT, { recursive: true });
const shot = async n => fs.writeFileSync(path.join(OUT, `android${API}-${n}.png`), await run(['exec-out', 'screencap', '-p'], null));

// ------------------------------------------------------------ Faux adaptateur Wi-Fi (port 35000)
const box = { __SIM_CFG: { transport: 'flux', latency: 15 } };
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '..', 'simulateur.js'), 'utf8'), { window: box, performance, setTimeout, console });
const elm = box.__sim, socks = new Set(); let powered = true, links = 0;
elm.out = t => socks.forEach(s => s.write(t, 'latin1'));
net.createServer(s => {
  if (!powered) return s.destroy();
  links++; socks.add(s); s.setNoDelay(true);
  s.on('data', d => elm.input(d.toString('latin1'))); s.on('error', () => {}); s.on('close', () => socks.delete(s));
}).listen(35000, '0.0.0.0');
const power = on => { powered = on; if (!on) socks.forEach(s => s.destroy()); };

// ------------------------------------------------------------ Page de l'app
let ws, wait = {}, seq = 0, errors = [];
async function attach() {   // se raccorde à la page de l'app (à refaire quand l'app ou la page redémarre)
  if (ws) ws.close();
  const target = await until('page de l\'app', 60000, async () => {
    const pid = (await sh('pidof ' + APP)).split(/\s+/)[0]; if (!/^\d+$/.test(pid)) throw new Error('app non lancée');
    await adb('forward', 'tcp:9222', 'localabstract:webview_devtools_remote_' + pid);
    return (await (await fetch('http://127.0.0.1:9222/json')).json()).find(t => /index\.html/.test(t.url));
  });
  ws = new WebSocket(target.webSocketDebuggerUrl.replace(/^ws:\/\/[^/]*/, 'ws://127.0.0.1:9222'));
  await new Promise((ok, ko) => { ws.onopen = ok; ws.onerror = e => ko(new Error('débogage refusé ' + (e.message || ''))); });
  ws.onmessage = e => { const m = JSON.parse(e.data);
    if (m.id) { const w = wait[m.id]; delete wait[m.id]; if (w) w(m); }
    else if (m.method === 'Runtime.exceptionThrown') { const d = m.params.exceptionDetails; errors.push((d.exception && d.exception.description || d.text) + ' (ligne ' + d.lineNumber + ')'); } };
  await cdp('Runtime.enable');
}
const cdp = (method, params = {}) => new Promise((ok, ko) => {
  const id = ++seq, t = setTimeout(() => { delete wait[id]; ko(new Error(method + ' sans réponse')); }, 15000);
  wait[id] = m => { clearTimeout(t); ok(m); }; ws.send(JSON.stringify({ id, method, params })); });
async function ev(expression) {
  const r = await cdp('Runtime.evaluate', { expression, returnByValue: true, userGesture: true });
  if (r.error || r.result.exceptionDetails) throw new Error(JSON.stringify(r.error || r.result.exceptionDetails.exception || r.result.exceptionDetails.text).slice(0, 300));
  return r.result.result.value;
}
const text = id => ev(`document.getElementById('${id}').textContent`);
const click = id => ev(`document.getElementById('${id}').click()`);
const page = id => ev(`document.querySelector('nav button[data-p=${id}]').click()`);
const val = k => ev(`document.querySelector('.card[data-k=${k}] .val').firstChild.nodeValue`);
const dlg = () => ev(`document.getElementById('dlg').hidden ? '' : document.getElementById('dlgMsg').textContent`);
const live = (ms = 30000) => until('données en direct', ms, async () => /^OBD/.test(await text('src')) && await val('water') === '90');
const front = async () => (await sh('dumpsys activity activities')).split('\n').filter(l => /ResumedActivity.*ActivityRecord/.test(l)).join(' ');
const inFront = async () => (await front()).includes(APP);
const behind = async () => { const f = await front(); return /ActivityRecord/.test(f) && !f.includes(APP); };   // un autre écran est devant
const start = () => adb('shell', 'am', 'start', '-W', '-n', APP + '/.MainActivity');
const crashes = async () => (await sh('logcat -d')).split('\n').filter(l => /FATAL EXCEPTION|ANR in fr\.perso|Process: fr\.perso/.test(l)).join('\n');

// ------------------------------------------------------------ Déroulé
let done = 0;
async function step(name, fn) {
  const t = Date.now(), note = await fn(); done++;
  console.log(`✓ ${name} (${((Date.now() - t) / 1000).toFixed(1)} s)${note ? ' — ' + note : ''}`);
}
async function finish() {
  await step('Version livrée (release) : installée par-dessus, elle s\'ouvre', async () => {
    await adb('install', '-r', '-g', RELEASE); await start(); await sleep(9000); await shot('release');
    assert(/^\d+/.test(await sh('pidof ' + APP)) && await inFront(), 'app non affichée');
  });
  const c = await crashes(); assert(!c, 'plantage :\n' + c);
  console.log(`\n${done} étapes réussies, aucun plantage`);
  process.exit(0);
}
(async () => {
  API = +await sh('getprop ro.build.version.sdk');
  await sh('logcat -c; settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0');
  await key('WAKEUP'); await sh('wm dismiss-keyguard');

  await step('Installation et premier lancement', async () => {
    await adb('install', '-r', '-g', DEBUG); await start(); await attach();
    return 'Android ' + await sh('getprop ro.build.version.release') + ', composant web ' + ((await ev('navigator.userAgent')).match(/Chrome\/(\d+)/) || [])[1];
  });
  if (!await ev('!!window.MFD')) {      // composant web d'avant 2017 : le programme ne peut pas démarrer, un message doit le dire
    await step('Composant web trop ancien : message clair', async () => {
      await until('message', 8000, () => ev(`getComputedStyle(document.getElementById('tooOld')).visibility === 'visible'`)); await shot('trop-ancien'); });
    return finish();
  }
  await step('Page affichée en plein écran', async () => {
    assert(await ev(`!document.getElementById('tooOld')`), 'message « trop ancien » affiché à tort');
    const [w, h, old] = await ev('[innerWidth, innerHeight, document.documentElement.classList.contains("old")]'); await shot('demo');
    assert(w > h, `écran non couché : ${w}×${h}`);
    return `${w}×${h}${old ? ', tailles calculées par la page' : ''}, ouverture au démarrage : ${(await text('bAuto')).split(': ')[1]}`;
  });
  await step('Bouton « connecter » sans adaptateur Bluetooth : message clair', async () => {
    await sh('svc bluetooth enable'); await sleep(3000);
    await click('cta');
    const m = await until('message', 25000, async () => { if (await behind()) { await key('BACK'); await sleep(1000); } return dlg(); });   // « allumer le Bluetooth ? » : non
    await shot('rien-trouve'); await click('dlgNo');
    return m.split('\n')[0];
  });
  await step('Connexion Wi-Fi, valeurs en direct', async () => {
    await page('p-set'); await click('bWifi'); await page('p-mon'); await live();
    await until('huile', 15000, async () => await val('load') === '92'); await sleep(2500); await shot('moniteur');
    return text('src');
  });
  await step('Les autres pages', async () => { for (const p of ['p-graph', 'p-lap', 'p-diag', 'p-set']) { await page(p); await sleep(700); await shot(p.slice(2)); } });
  await step('Test complet', async () => {
    await page('p-diag'); await click('bTest');
    const m = await until('résumé', 60000, dlg); await shot('test-complet'); await click('dlgNo');
    for (const s of ['Huile : 92 °C', 'Boost demandé : disponible', '7 ont répondu, 4 défaut(s)']) assert(m.includes(s), 'résumé : ' + m);
  });
  await step('Partage du rapport', async () => {
    await click('bShare'); await until('fenêtre de partage', 15000, behind); await sleep(1500); await shot('partage');
    await key('BACK'); await until('retour à l\'app', 15000, inFront);
  });
  await step('Annonce vocale sans plantage', async () => { await page('p-set'); await click('bVoice'); await sleep(3000); await click('bVoice'); await page('p-mon'); });
  await step('Bouton retour puis réouverture : la liaison est gardée', async () => {
    const n = links; await key('BACK'); await until('app en arrière-plan', 10000, behind);
    await sleep(2000); await start(); await live(); assert(links === n, 'l\'app s\'est reconnectée au lieu de garder la liaison');
  });
  await step('Adaptateur coupé puis rallumé : reconnexion toute seule', async () => {
    power(false); await until('liaison perdue', 15000, async () => /PERDUE/.test(await text('src')) && await val('water') === '--'); await shot('perdue');
    await sleep(4000); power(true); await live(40000);
  });
  await step('Page arrêtée par Android (mémoire) : relancée, liaison gardée', async () => {
    if (API < 26) return 'non géré avant Android 8';
    const n = links; cdp('Page.crash').catch(() => {}); await sleep(3000); await attach(); await live();
    assert(links === n, 'l\'app s\'est reconnectée au lieu de garder la liaison');
  });
  await step('App fermée puis rouverte : connexion sans rien toucher', async () => { await sh('am force-stop ' + APP); await sleep(1000); await start(); await attach(); await live(); });
  await step('Ouverture au démarrage du boîtier', async () => {
    try { await adb('root'); await sleep(1500); await adb('wait-for-device'); await sleep(1500); } catch (e) { return 'non essayé (Android sans accès « root »)'; }
    if (!/uid=0/.test(await sh('id'))) return 'non essayé (Android sans accès « root »)';
    await sh(`am force-stop ${APP}; appops set ${APP} SYSTEM_ALERT_WINDOW allow`); await sleep(1000);
    await sh(`am broadcast -a android.intent.action.BOOT_COMPLETED -n ${APP}/.BootReceiver -f 0x20`);   // 0x20 : même si l'app est arrêtée
    await until('app ouverte', 20000, inFront); await attach(); await live();
    assert((await text('bAuto')).endsWith('OUI'), 'ouverture au démarrage : ' + await text('bAuto'));
  });
  assert(!errors.length, 'erreurs dans la page : ' + errors.join(' | '));
  await finish();
})().catch(async e => {
  console.log('✗ ' + e.message); try { await shot('echec'); } catch (x) {}
  try { console.log('page :', await ev(`JSON.stringify({ link, src: document.getElementById('src').textContent, log: LOG.slice(0, 12) })`)); } catch (x) {}
  console.log('devant :', await front(), '\n' + await crashes() + '\n' + await sh(`logcat -d -t 400 | grep -i "mfd\\|AndroidRuntime\\|chromium" | tail -40`));
  process.exit(1);
});
