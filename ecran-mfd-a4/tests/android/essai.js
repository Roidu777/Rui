// Essai de l'app Android dans un vrai Android (émulateur), avec un faux adaptateur OBD Wi-Fi.
// Lancé par .github/workflows/android-mfd.yml : node essai.js <app-debug.apk> <app-release.apk> <dossier des captures>
//
// L'adaptateur est celui de ../simulateur.js, branché sur une prise réseau : l'ordinateur doit avoir l'adresse 192.168.0.10
// (sudo ip addr add 192.168.0.10/32 dev lo), l'émulateur y accède comme à un adaptateur Wi-Fi. La page est pilotée par le
// protocole de débogage du composant web, ouvert seulement dans la version d'essai (debug) de l'app.
// Avec BLE=<python où Bumble est installé>, l'app est aussi essayée avec un faux adaptateur Bluetooth LE (adaptateur_ble.py) :
// l'émulateur a une puce Bluetooth à partir d'Android 12.
const { execFile, spawn } = require('child_process');
const fs = require('fs'), net = require('net'), path = require('path'), vm = require('vm'), zlib = require('zlib');
const [, , DEBUG, RELEASE, OUT = '.'] = process.argv, BLE = process.env.BLE;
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
const keep = (n, data) => fs.writeFileSync(path.join(OUT, `android${API}-${n}`), data);
const screen = () => run(['exec-out', 'screencap', '-p'], null);
const shot = async n => keep(n + '.png', await screen());

// Zone de l'écran où le repère rose (#f0f) est visible, lue dans une capture : vérifie ce que l'on voit vraiment.
async function pink() {
  const b = await screen(); let w, h, bpp, z = [];
  for (let p = 8; p < b.length;) {
    const n = b.readUInt32BE(p), t = b.toString('latin1', p + 4, p + 8), d = b.subarray(p + 8, p + 8 + n); p += 12 + n;
    if (t === 'IHDR') { w = d.readUInt32BE(0); h = d.readUInt32BE(4); bpp = d[9] === 6 ? 4 : 3; }
    if (t === 'IDAT') z.push(d);
  }
  const raw = zlib.inflateSync(Buffer.concat(z)), st = w * bpp; let prev = Buffer.alloc(st), box = null;
  for (let y = 0, o = 0; y < h; y++) {
    const f = raw[o++], l = Buffer.from(raw.subarray(o, o += st));
    for (let i = 0; i < st; i++) {
      const a = i < bpp ? 0 : l[i - bpp], u = prev[i], c = i < bpp ? 0 : prev[i - bpp];
      if (f === 1) l[i] += a; else if (f === 2) l[i] += u; else if (f === 3) l[i] += (a + u) >> 1;
      else if (f === 4) { const e = a + u - c, pa = Math.abs(e - a), pb = Math.abs(e - u), pc = Math.abs(e - c); l[i] += pa <= pb && pa <= pc ? a : pb <= pc ? u : c; }
    }
    for (let x = 0; x < w; x++) {
      const r = l[x * bpp], g = l[x * bpp + 1], v = l[x * bpp + 2];
      if (r > 60 && v > 60 && g < 40 && Math.abs(r - v) < 40) {
        if (!box) box = { l: x, r: x, t: y, b: y, w, h };
        if (x < box.l) box.l = x; if (x > box.r) box.r = x; box.b = y;
      }
    }
    prev = l;
  }
  return box;
}
// La page est-elle visible jusqu'à ses quatre bords ?
async function edges() {
  await ev(`(() => { const d = document.createElement('div'); d.id = 'cadre'; d.style.cssText = 'position:fixed;top:0;right:0;bottom:0;left:0;border:8px solid #f0f;z-index:9999;pointer-events:none'; document.body.appendChild(d); })()`);
  await sleep(800);
  const p = await pink(); await ev(`document.getElementById('cadre').remove()`);
  const [w, h] = await ev('[innerWidth * devicePixelRatio, innerHeight * devicePixelRatio]');
  assert(p, 'page invisible');
  const s = `page de ${Math.round(w)}×${Math.round(h)}, visible de ${p.l},${p.t} à ${p.r + 1},${p.b + 1} sur un écran de ${p.w}×${p.h}`;
  assert(Math.abs(p.r + 1 - p.l - w) < 6 && Math.abs(p.b + 1 - p.t - h) < 6, 'page coupée : ' + s);
  return s;
}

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
let adapter = power, ble;      // adaptateur essayé : Wi-Fi, puis Bluetooth LE
const fakes = [], quit = code => { fakes.forEach(p => p.kill()); process.exit(code); };
async function fake(name, address) {      // faux adaptateur Bluetooth LE, relié au même simulateur
  let said = ''; const p = spawn(BLE, [path.join(__dirname, 'adaptateur_ble.py'), 'android-netsim', '35000', name, address], { stdio: ['pipe', 'pipe', 'inherit'] });
  fakes.push(p); p.stdout.on('data', d => { said += d; }); p.on('exit', c => { said += `arrêté (${c})`; });
  await until(`faux adaptateur Bluetooth « ${name} »`, 20000, () => { if (/arrêté/.test(said)) throw new Error(said); return /allumé/.test(said); });
  return p;
}

// ------------------------------------------------------------ Page de l'app
let ws, wait = {}, seq = 0, errors = [], stale = false;
async function attach() {   // se raccorde à la page de l'app (à refaire quand l'app ou la page redémarre)
  if (ws) { ws.onclose = null; ws.close(); }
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
  ws.onclose = () => { for (const id in wait) { wait[id]({ error: 'app ou page arrêtée' }); delete wait[id]; } };
  await cdp('Runtime.enable');
}
const cdp = (method, params = {}) => new Promise((ok, ko) => {
  const id = ++seq, t = setTimeout(() => { delete wait[id]; stale = true; ko(new Error(method + ' sans réponse')); }, 15000);
  wait[id] = m => { clearTimeout(t); ok(m); }; ws.send(JSON.stringify({ id, method, params })); });
async function ev(expression) {
  if (stale) { stale = false; await attach(); }           // liaison de débogage perdue (Android vient de redémarrer)
  const r = await cdp('Runtime.evaluate', { expression, returnByValue: true, userGesture: true });
  if (r.error || r.result.exceptionDetails) throw new Error(JSON.stringify(r.error || r.result.exceptionDetails.exception || r.result.exceptionDetails.text).slice(0, 300));
  return r.result.result.value;
}
// Fluidité : images affichées par seconde.
const fps = async () => { await ev(`(() => { let n = 0, t = performance.now(); window.__ips = 0; (function f() { const d = performance.now() - t; if (d < 3000) { n++; requestAnimationFrame(f); } else window.__ips = n / d * 1000; })(); })()`);
  return Math.round(await until('mesure de fluidité', 8000, () => ev('window.__ips'))) + ' images/s'; };
const text = id => ev(`document.getElementById('${id}').textContent`);
const click = id => ev(`document.getElementById('${id}').click()`);
const page = id => ev(`document.querySelector('nav button[data-p=${id}]').click()`);
const val = k => ev(`document.querySelector('.card[data-k=${k}] .val').firstChild.nodeValue`);
const dlg = () => ev(`document.getElementById('dlg').hidden ? '' : document.getElementById('dlgMsg').textContent`);
const live = (ms = 30000) => until('données en direct', ms, async () => /^OBD/.test(await text('src')) && await val('water') === '90');
const light = () => ev('every === 4');      // affichage de secours ?
const dead = async () => !/^\d/.test(await sh('pidof ' + APP));
// Fenêtres dessinées par Android (liste des adaptateurs) : textes affichés, et appui sur l'un d'eux.
async function ui() {
  await ev(`document.body.style.visibility = 'hidden'`);        // Android attend un écran immobile pour le lire
  try { await sh('uiautomator dump /data/local/tmp/ui.xml'); const x = await sh('cat /data/local/tmp/ui.xml');
    return [...x.matchAll(/ text="([^"]+)"[^>]*? bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/g)].map(m => ({ text: m[1], x: (+m[2] + +m[4]) >> 1, y: (+m[3] + +m[5]) >> 1 }));
  } finally { await ev(`document.body.style.visibility = ''`); }
}
const tap = async (list, re) => { const n = list.find(n => re.test(n.text)); assert(n, `« ${re.source} » absent de l'écran : ` + list.map(n => n.text).join(' | ')); await sh(`input tap ${n.x} ${n.y}`); };
const front = async () => (await sh('dumpsys activity activities')).split('\n').filter(l => /ResumedActivity.*ActivityRecord/.test(l)).join(' ');
const inFront = async () => (await front()).includes(APP);
const behind = async () => { const f = await front(); return /ActivityRecord/.test(f) && !f.includes(APP); };   // un autre écran est devant
let opened = 0;
const start = () => { opened = Date.now(); return adb('shell', 'am', 'start', '-W', '-n', APP + '/.MainActivity'); };
// Journal d'Android, gardé avec les captures ; renvoie les plantages de l'app.
const expected = new Set();      // plantages voulus par l'essai (numéros des processus)
const pidOf = l => l.trim().split(/\s+/)[2];
async function crashes() {
  const log = await sh('logcat -d -b main -b system -b crash'); keep('journal.txt', log);
  return log.split('\n').filter(l => /FATAL EXCEPTION|Fatal signal.*perso|ANR in fr\.perso|Process: fr\.perso/.test(l) && !expected.has(pidOf(l))).join('\n');
}

// ------------------------------------------------------------ Déroulé
let done = 0, failed = 0;
async function step(name, fn) {
  const t = Date.now(), time = () => `(${((Date.now() - t) / 1000).toFixed(1)} s)`;
  try { const note = await fn(); done++; console.log(`✓ ${name} ${time()}${note ? ' — ' + note : ''}`); }
  catch (e) {          // on note l'échec et on continue : les étapes suivantes ont souvent aussi quelque chose à apprendre
    failed++; console.log(`✗ ${name} ${time()} : ${e.message}`);
    if (!ws) throw new Error('la page de l\'app ne répond pas : essai arrêté');
    await state('echec-' + failed);
    if (await dead()) await start(); await attach();
  }
}
// Pour comprendre un échec : ce qu'affichent l'écran et la page à ce moment-là.
async function state(name) {
  try { await shot(name); } catch (e) {}
  try { console.log('  page :', await ev(`JSON.stringify({ link, src: document.getElementById('src').textContent, log: LOG.slice(0, 12) })`)); } catch (e) {}
  console.log('  devant :', await front());
}
async function finish() {
  await step('Version livrée (release) : installée par-dessus, elle s\'ouvre', async () => {
    await adb('install', '-r', '-g', RELEASE); await start(); await sleep(9000); await shot('release');
    assert(/^\d+/.test(await sh('pidof ' + APP)) && await inFront(), 'app non affichée');
  });
  const c = await crashes(); assert(!c, 'plantage :\n' + c); assert(!failed, `${failed} étape(s) en échec`);
  console.log(`\n${done} étapes réussies, aucun plantage`);
  quit(0);
}
(async () => {
  API = +await sh('getprop ro.build.version.sdk');
  await sh('logcat -c; settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0; settings put global hide_error_dialogs 1');
  await key('WAKEUP'); await sh('wm dismiss-keyguard; settings put secure show_ime_with_hard_keyboard 1');

  let broken = false;
  await step('Installation et premier lancement', async () => {
    await adb('install', '-r', '-g', DEBUG); await start(); await sleep(6000); broken = await dead();
    if (broken) {       // composant web 74 : il plante en dessinant la page ; au lancement suivant, l'app doit s'en passer
      const log = await sh('logcat -d -b main -b crash'); keep('plantage.txt', log);
      assert(/SkGlyph|Invalid font buffer/.test(log), 'plantage inconnu :\n' + await crashes());
      (await crashes()).split('\n').forEach(l => expected.add(pidOf(l)));
      await start(); await attach(); await until('affichage de secours', 8000, light); await sleep(6000);
      assert(!await dead(), 'plantage malgré l\'affichage de secours');
    }
    await attach();
    return 'Android ' + await sh('getprop ro.build.version.release') + ', composant web ' + ((await ev('navigator.userAgent')).match(/Chrome\/(\d+)/) || [])[1]
      + (broken ? ' : plantage du composant web, puis affichage de secours stable' : '');
  });
  if (!await ev('!!window.MFD')) {      // composant web d'avant 2017 : le programme ne peut pas démarrer, un message doit le dire
    await step('Composant web trop ancien : message clair', async () => {
      await until('message', 8000, () => ev(`getComputedStyle(document.getElementById('tooOld')).visibility === 'visible'`)); await shot('trop-ancien'); });
    return finish();
  }
  await step('Page affichée en plein écran', async () => {
    assert(await ev(`!document.getElementById('tooOld')`), 'message « trop ancien » affiché à tort');
    await sleep(2500);
    const [w, h, old] = await ev('[innerWidth, innerHeight, document.documentElement.classList.contains("old")]'); await shot('demo');
    keep('fenetres.txt', await sh('dumpsys window displays; dumpsys window windows'));
    assert(w > h, `écran non couché : ${w}×${h}`);
    return `${await edges()}${old ? ', tailles calculées par la page' : ''}, ouverture au démarrage : ${(await text('bAuto')).split(': ')[1]}`;
  });
  // Fenêtre d'aide d'Android « Affichage en plein écran » (premier lancement) : fermée pour la suite.
  await sh(`settings put secure immersive_mode_confirmations confirmed; am force-stop ${APP}`); await sleep(1000); await start(); await attach();
  await step('Autorisation refusée pour de bon : expliquée, puis fiche de l\'app', async () => {
    if (API < 31) return 'non essayé avant Android 12';
    const perms = ['BLUETOOTH_SCAN', 'BLUETOOTH_CONNECT'].map(p => `${APP} android.permission.${p}`);
    for (const p of perms) await sh(`pm revoke ${p}; pm set-permission-flags ${p} user-fixed`);
    await sleep(1000); await start(); await attach(); await until('page prête', 10000, () => ev('NATIVE && !!window.MFD'));
    await sleep(1000); await click('cta'); const m = await until('explication', 10000, dlg); await shot('autorisation');
    assert(/Appareils à proximité/.test(m), 'message : ' + m);
    await click('dlgOk'); await until('fiche de l\'app', 10000, behind); await sleep(1500); await shot('fiche');
    for (const p of perms) await sh(`pm clear-permission-flags ${p} user-fixed; pm grant ${p}`);
    await key('BACK'); await until('retour à l\'app', 15000, inFront);
    await until('recherche lancée toute seule', 15000, async () => /RECHERCHE/.test(await text('src')) || await dlg());
    await until('fin de la recherche', 15000, dlg); await click('dlgNo');
  });
  await step('Bouton « connecter » sans adaptateur Bluetooth : message clair', async () => {
    await sh('svc bluetooth enable'); await sleep(3000);
    await click('cta'); let others = '';
    const m = await until('message', 60000, async () => {
      if (await behind()) { await key('BACK'); await sleep(1000); }       // « allumer le Bluetooth ? » : non
      if (await dlg() || await ev('scanning')) return dlg();
      const l = await ui();       // des appareils sans rapport sont en vue (l'émulateur Android 11 en imite) : l'app le dit et les montre
      if (l.some(n => /Aucun adaptateur OBD reconnu/.test(n.text))) { await shot('autres-appareils'); others = `, autres appareils montrés : ${l.length - 2}`; await tap(l, /^non$/i); await sleep(800); }
    });
    await shot('rien-trouve'); await click('dlgNo');
    return m.split('\n')[0] + others;
  });
  await step('Connexion Wi-Fi, valeurs en direct', async () => {
    await page('p-set'); await click('bWifi'); await page('p-mon'); await live();
    await until('huile', 15000, async () => await val('load') === '92'); await sleep(2500); await shot('moniteur');
    const s = await fps(); await sleep(6000); const less = await ev(`document.body.classList.contains('light')`);     // appareil lent : les effets s'en vont tout seuls
    return `${s}${less ? ', affichage allégé tout seul : ' + await fps() : ''}, ${await text('src')}`;
  });
  await step('Les autres pages', async () => { for (const p of ['p-graph', 'p-lap', 'p-diag', 'p-set']) { await page(p); await sleep(700); await shot(p.slice(2)); } });
  await step('Test complet', async () => {
    await page('p-diag'); await click('bTest');
    const m = await until('résumé', 60000, dlg); await shot('test-complet'); await click('dlgNo');
    for (const s of ['Huile : 92 °C', 'Boost demandé : disponible', '7 ont répondu, 6 défaut(s)']) assert(m.includes(s), 'résumé : ' + m);
  });
  await step('Partage du rapport', async () => {
    await click('bShare'); await until('fenêtre de partage', 15000, behind); await sleep(2500); await shot('partage');
    await until('retour à l\'app', 20000, async () => { if (await inFront()) return true; await key('BACK'); await sleep(2000); return inFront(); });
  });
  await step('Clavier : le champ à remplir reste visible', async () => {
    await page('p-set');
    await ev(`(() => { const i = document.getElementById('th-iat-1'); i.scrollIntoView({ block: 'end' }); i.style.background = '#f0f'; i.style.color = '#f0f'; })()`);
    await sleep(800);
    const a = await pink(); assert(a, 'champ introuvable à l\'écran');
    await sh(`input tap ${(a.l + a.r) >> 1} ${(a.t + a.b) >> 1}`);
    await until('clavier', 10000, async () => /mInputShown=true/.test(await sh('dumpsys input_method'))); await sleep(2000);
    const b = await pink(), bars = await ev(`document.querySelector('nav').offsetHeight`); await shot('clavier');
    await key('MOVE_END'); await sh('input text 5'); await sleep(500);
    const v = await ev(`document.getElementById('th-iat-1').value`);
    await key('BACK'); await sleep(1500);
    assert(await inFront(), 'le bouton retour a fermé l\'app au lieu du clavier');
    await ev(`(() => { const i = document.getElementById('th-iat-1'); i.style.background = i.style.color = ''; i.value = 70; i.dispatchEvent(new Event('change')); i.blur(); })()`);
    assert(/5/.test(v), 'saisie non reçue : ' + v);
    assert(b && b.b - b.t > (a.b - a.t) * .7, 'champ caché par le clavier : ' + JSON.stringify([a, b]));
    assert(!bars, 'les barres prennent la place du champ pendant la saisie');
    assert(await ev(`document.querySelector('nav').offsetHeight > 0`), 'barres toujours masquées, clavier fermé');
    return `clavier fermé : ${await edges()}`;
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
  await step('Plantage en dessinant la page : affichage de secours, puis retour à l\'affichage normal', async () => {
    if (broken) return assert(await light(), 'affichage de secours perdu') || 'déjà en affichage de secours';
    assert(!await light(), 'affichage de secours sans raison');
    await sh('am force-stop ' + APP); await start(); await sleep(3000); expected.add(await sh('pidof ' + APP)); await sh(`run-as ${APP} sh -c 'kill -ABRT $(pidof ${APP})'`);
    await until('app plantée', 15000, dead); await sleep(1500);
    await start(); await attach(); await live(); assert(await light(), 'pas d\'affichage de secours après un plantage');
    const s = await fps(); await sleep(1000); await shot('secours'); await edges();
    await sh('am force-stop ' + APP); await sh(`run-as ${APP} sed -i /rescue/d shared_prefs/mfd.xml`);
    await start(); await attach(); await live(); assert(!await light(), 'toujours en affichage de secours');
    await sh('am force-stop ' + APP); await start(); await attach(); await live(); assert(!await light(), 'affichage de secours après un simple arrêt');
    return s;
  });
  if (BLE) {
    ble = await fake('OBD BLE', 'F0:0B:DB:1E:35:27'); adapter = on => ble.stdin.write(on ? 'on\n' : 'off\n');
    const lost = () => until('liaison perdue', 20000, async () => /PERDUE/.test(await text('src')) && await val('water') === '--');
    const back = async ms => { const t = Date.now(); await live(ms); return `retrouvé en ${((Date.now() - t) / 1000).toFixed(1)} s`; };
    await step('Bluetooth LE : adaptateur trouvé et connecté, valeurs en direct', async () => {
      await page('p-set'); await click('bDemo'); await page('p-mon'); await until('mode démo', 5000, async () => /DÉMO/.test(await text('src')));
      await click('cta'); const s = await back(25000); await until('huile', 15000, async () => await val('load') === '92'); await sleep(2500); await shot('bluetooth');
      return `${s}, ${await text('src')}`;
    });
    await step('Bluetooth LE : test complet', async () => {
      await page('p-diag'); await click('bTest'); const m = await until('résumé', 90000, dlg); await click('dlgNo'); await page('p-mon');
      for (const s of ['Huile : 92 °C', 'Boost demandé : disponible', '7 ont répondu, 6 défaut(s)']) assert(m.includes(s), 'résumé : ' + m);
      return m.split('\n')[0];
    });
    await step('Bluetooth LE : adaptateur éteint puis rallumé', async () => { adapter(false); await lost(); await sleep(12000); adapter(true); return back(40000); });
    await step('Bluetooth LE : Bluetooth d\'Android coupé puis remis', async () => {
      await sh('svc bluetooth disable'); await lost(); await sleep(4000); await sh('svc bluetooth enable'); return back(40000); });
    await step('Bluetooth LE : app fermée puis rouverte', async () => { await sh('am force-stop ' + APP); await sleep(1500); await start(); await attach(); return back(40000); });
  }
  if (BLE) await step('Bluetooth LE : deux adaptateurs en vue, choix dans la liste', async () => {
    const other = await fake('OBDII', 'F0:0B:DB:1E:35:28');
    await page('p-set'); await click('bDemo'); await page('p-mon'); await until('mode démo', 5000, async () => /DÉMO/.test(await text('src'))); await sleep(1500);
    await click('cta'); await until('fin de la recherche', 15000, async () => { await sleep(1000); return !await ev('scanning'); });
    const l = await ui(); await shot('liste'); assert(l.some(n => n.text === 'OBDII'), 'liste : ' + l.map(n => n.text).join(' | '));
    await tap(l, /^OBD BLE$/); await live(); const s = await ev(`LOG.find(m => /Connexion à/.test(m))`); other.kill();
    assert(/OBD BLE/.test(s), s); return l.map(n => n.text).join(' | ');
  });
  await step('Boîtier redémarré : l\'app s\'ouvre et retrouve l\'adaptateur sans rien toucher', async () => {
    await sh(`appops set ${APP} SYSTEM_ALERT_WINDOW allow`);         // ce que fait le bouton « S'ouvrir au démarrage »
    const c = await crashes(); assert(!c, 'plantage :\n' + c);
    // Android met 10 s à enregistrer que l'app a été rouverte : redémarré avant, il la croit encore arrêtée de force et ne la prévient pas.
    await sleep(Math.max(0, opened + 12000 - Date.now()));
    adapter(false); await adb('reboot'); await until('arrêt d\'Android', 90000, async () => await sh('getprop sys.boot_completed') !== '1');
    await until('Android redémarré', 240000, async () => await sh('getprop sys.boot_completed') === '1'); const t = Date.now();
    await sh('wm dismiss-keyguard'); adapter(true);
    // Large : l'interface d'Android elle-même se bloque parfois une minute au démarrage de l'émulateur.
    await until('app ouverte', 150000, inFront).catch(async e => { throw new Error(e.message + ' (' + await sh(`dumpsys package ${APP} | grep -m1 -o 'stopped=[a-z]*'`) + ')'); });
    const s = ((Date.now() - t) / 1000).toFixed(0);
    await attach(); await live(60000); await edges(); await shot('demarrage');
    assert((await text('bAuto')).endsWith('OUI'), 'ouverture au démarrage : ' + await text('bAuto'));
    return `ouverte ${s} s après le démarrage d'Android, valeurs ${((Date.now() - t) / 1000).toFixed(0)} s après`;
  });
  assert(!errors.length, 'erreurs dans la page : ' + errors.join(' | '));
  await finish();
})().catch(async e => {
  console.log('✗ ' + e.message + '\n' + await crashes());
  keep('fenetres-echec.txt', await sh('dumpsys window displays; dumpsys window windows'));
  const log = fs.readFileSync(path.join(OUT, `android${API}-journal.txt`), 'utf8').split('\n');
  console.log(log.filter(l => /perso|chromium|AndroidRuntime|DEBUG  |libc  |Fatal signal/i.test(l)).slice(-70).join('\n'));
  quit(1);
});
