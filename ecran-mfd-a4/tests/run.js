// Tests automatiques de l'écran MFD (index.html) avec un adaptateur ELM327 simulé (simulateur.js).
// Lancement : node run.js   (Playwright + Chromium nécessaires : npm install playwright && npx playwright install chromium)
// Option : node run.js <mot>  → ne lance que les tests dont le nom contient <mot>.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const PAGE = 'file://' + path.resolve(__dirname, '..', 'index.html');
const SIM = fs.readFileSync(path.join(__dirname, 'simulateur.js'), 'utf8');
const only = process.argv[2] || '';
let browser;
const results = [];

async function open(cfg = {}, viewport = { width: 900, height: 420 }) {
  const ctx = await browser.newContext({ viewport, deviceScaleFactor: 1 });
  try { await ctx.grantPermissions(['clipboard-read', 'clipboard-write']); } catch (e) {}
  const p = await ctx.newPage();
  p.errors = []; p.dialogs = [];
  p.on('pageerror', e => p.errors.push(e.message));
  p.on('dialog', d => { p.dialogs.push(d.message()); d.accept(); });
  await p.addInitScript(c => { window.__SIM_CFG = c; }, cfg);
  await p.addInitScript(SIM);
  await p.goto(PAGE);
  return p;
}
const assert = (c, m) => { if (!c) throw new Error(m); };
const status = p => p.textContent('#src');
const card = (p, k) => p.evaluate(k => document.querySelector(`.card[data-k=${k}] .val`).firstChild.nodeValue, k);
const label4 = p => p.textContent('.card[data-k=load] .label');
const cmds = p => p.evaluate(() => window.__sim.cmds);
const waitStatus = async (p, re, ms = 10000) => {   // + 1 image d'affichage pour que les cases soient redessinées
  await p.waitForFunction(r => new RegExp(r).test(document.getElementById('src').textContent), re.source, { timeout: ms });
  await p.waitForTimeout(100);
};
const page = (p, id) => p.click(`nav button[data-p=${id}]`);
async function connect(p) { await page(p, 'p-set'); await p.click('#bObd'); await waitStatus(p, /OBD/); await page(p, 'p-mon'); }

async function test(name, fn) {
  if (only && !name.toLowerCase().includes(only.toLowerCase())) return;
  const t = Date.now(); let p;
  try {
    p = await fn();
    if (p && p.errors.length) throw new Error('erreur JavaScript : ' + p.errors.join(' | '));
    results.push(true); console.log(`✓ ${name} (${((Date.now() - t) / 1000).toFixed(1)} s)`);
  } catch (e) {
    results.push(false); console.log(`✗ ${name} — ${e.message.split('\n')[0]}`);
    if (p) { try { console.log('   journal :', (await p.textContent('#log')).split('\n').slice(0, 8).join(' / ')); } catch (_) {} }
  } finally { if (p) await p.context().close(); }
}

(async () => {
  browser = await chromium.launch();

  await test('Mode démo : valeurs simulées, filigrane DÉMO', async () => {
    const p = await open();
    await p.waitForTimeout(800);
    assert(await p.evaluate(() => document.body.classList.contains('demo')), 'filigrane absent');
    assert((await status(p)).includes('DÉMO'), 'indicateur');
    assert(/^\d+$/.test(await card(p, 'water')), 'valeur eau absente');
    return p;
  });

  await test('Bluetooth : données en direct, lecture groupée, huile (session étendue), boost demandé, tension', async () => {
    const p = await open();
    await connect(p);
    await p.waitForTimeout(1500);
    assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
    assert(await label4(p) === 'TEMP. HUILE', '4e case : ' + await label4(p));
    assert(await card(p, 'load') === '92', 'huile = ' + await card(p, 'load'));
    const c = await cmds(p);
    assert(c.includes('010B0C1') && c.includes('01110D1'), 'pas de lecture groupée rapide');
    assert(c.includes('1003'), 'pas de session étendue');
    assert((await p.textContent('#boostGauge')).includes('DEMANDÉ'), 'boost demandé absent');
    assert(/\d Hz/.test(await status(p)), 'fréquence absente : ' + await status(p));
    assert(await p.textContent('#volt') === '14.1V', 'tension : ' + await p.textContent('#volt'));
    assert(!(await p.evaluate(() => document.body.classList.contains('demo'))), 'filigrane démo resté');
    return p;
  });

  await test('Adaptateur simple : sans lecture groupée ni réponse rapide', async () => {
    const p = await open({ multi: false, fastReply: false });
    await connect(p);
    await p.waitForTimeout(1500);
    assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
    assert(/^-?\d/.test(await p.evaluate(() => document.querySelector('#boostGauge text:nth-of-type(7)').textContent.trim())), 'boost');
    const c = await cmds(p), poll = c.slice(-30);
    assert(poll.includes('010C') && poll.includes('0111') && !poll.some(x => x === '010B0C1' || x === '010C1'), 'requêtes : ' + poll.join(','));
    return p;
  });

  await test('Contact coupé puis mis : attente, reprise, sans PID perdus', async () => {
    const p = await open({ ignition: false });
    await page(p, 'p-set'); await p.click('#bObd');
    await waitStatus(p, /CONTACT/, 15000);
    await page(p, 'p-mon');
    assert(await card(p, 'water') === '--', 'eau devrait être -- : ' + await card(p, 'water'));
    await p.evaluate(() => { window.__sim.cfg.ignition = true; });
    await waitStatus(p, /OBD/, 9000);
    await p.waitForTimeout(800);
    assert(await card(p, 'water') === '90', 'eau après contact');
    await p.evaluate(() => { window.__sim.cfg.ignition = false; });
    await waitStatus(p, /CONTACT/, 9000);
    assert(await card(p, 'water') === '--', 'eau après coupure : ' + await card(p, 'water'));
    await p.evaluate(() => { window.__sim.cfg.ignition = true; });
    await waitStatus(p, /OBD/, 9000);
    await p.waitForTimeout(800);
    assert(await card(p, 'water') === '90', 'eau après redémarrage : ' + await card(p, 'water'));
    return p;
  });

  await test('Liaison perdue : « -- » (jamais de valeurs inventées) puis reconnexion automatique', async () => {
    const p = await open();
    await connect(p);
    await p.evaluate(() => window.__sim.drop(3000));
    await waitStatus(p, /PERDUE/, 3000);
    assert(await card(p, 'water') === '--', 'eau : ' + await card(p, 'water'));
    assert(!(await p.evaluate(() => document.body.classList.contains('demo'))), 'repassé en démo');
    await waitStatus(p, /OBD/, 15000);
    await p.waitForTimeout(800);
    assert(await card(p, 'water') === '90', 'eau après reconnexion');
    return p;
  });

  await test('Chrono 0-100 et 80-120 km/h', async () => {
    const p = await open({ accelAt: 4 });
    await connect(p);
    await page(p, 'p-lap');
    await p.waitForFunction(() => /^\d+\.\d\d s$/.test(document.getElementById('pf-1').textContent), null, { timeout: 15000 });
    const t0 = parseFloat(await p.textContent('#pf-0')), t1 = parseFloat(await p.textContent('#pf-1'));
    assert(t0 > 6.8 && t0 < 7.5, '0-100 = ' + t0 + ' s (attendu ~7,1)');
    assert(t1 > 2.6 && t1 < 3.15, '80-120 = ' + t1 + ' s (attendu ~2,9)');
    assert((await p.textContent('#pfb-0')).includes('record'), 'record non enregistré');
    return p;
  });

  await test('DIAG : codes OBD, VIN, scan des calculateurs (trames multiples), effacement, reprise de la lecture', async () => {
    const p = await open();
    await connect(p);
    await page(p, 'p-diag');
    await p.click('#bDtcRead');
    await p.waitForFunction(() => document.querySelectorAll('#dtcList .dtc').length > 0 && /VIN/.test(document.getElementById('vehInfo').textContent), null, { timeout: 10000 });
    const d = await p.$$eval('#dtcList .dtc b', x => x.map(e => e.textContent).sort().join(' '));
    assert(d === 'P0171 P0300 P0302 P0700 P2299', 'codes OBD : ' + d);
    assert((await p.textContent('#milState')).includes('ALLUMÉ'), 'voyant');
    assert((await p.textContent('#vehInfo')).includes('WAUZZZF40KA012345'), 'VIN');
    await p.click('#bModScan');
    await p.waitForFunction(() => /calculateur\(s\) ont répondu/.test(document.getElementById('modList').textContent), null, { timeout: 20000 });
    const m = await p.textContent('#modList');
    for (const s of ['P0301 00', 'C1006 12', 'court-circuit au plus', 'U1123 00', 'B1234 13', 'circuit ouvert', 'Infodivertissement (MMI) : pas de réponse'])
      assert(m.includes(s), 'scan : « ' + s + ' » manquant');
    await p.waitForFunction(() => { const c = window.__sim.cmds, l = c.lastIndexOf('ATSH7E0');
      return l > c.lastIndexOf('ATSH710') && c.slice(l).includes('010B0C1'); }, null, { timeout: 5000 })
      .catch(() => { throw new Error('lecture en direct non reprise après le scan'); });
    await p.click('#bDtcClear');
    await p.waitForFunction(() => /Aucun code défaut/.test(document.getElementById('dtcList').textContent), null, { timeout: 10000 });
    await page(p, 'p-mon'); await p.waitForTimeout(500);
    assert(await card(p, 'water') === '90', 'valeurs figées après le diagnostic');
    return p;
  });

  await test('Rapport technique copiable', async () => {
    const p = await open();
    await connect(p);
    await page(p, 'p-diag');
    await p.click('#bReport');
    const r = await p.inputValue('#repText');
    for (const s of ['version 2.0', 'ELM327 v1.5', '1003 →', '22202F', 'Lecture groupée : oui', 'PID fournis'])
      assert(r.includes(s), 'rapport : « ' + s + ' » manquant');
    await p.waitForFunction(() => document.getElementById('repMsg').textContent.length > 5, null, { timeout: 5000 });   // copie asynchrone
    return p;
  });

  await test('Alerte température d\'eau (rouge)', async () => {
    const p = await open({ water: 121 });
    await connect(p);
    await p.waitForFunction(() => document.getElementById('alert').className === 'crit', null, { timeout: 5000 });
    assert((await p.textContent('#alert')).includes('EAU 121'), 'texte de l\'alerte');
    return p;
  });

  await test('Huile en session normale, et calculateur qui refuse l\'OBD en session étendue', async () => {
    let p = await open({ oilExtOnly: false });
    await connect(p); await p.waitForTimeout(1000);
    assert(await label4(p) === 'TEMP. HUILE' && !(await cmds(p)).includes('1003'), 'huile en session normale');
    await p.context().close();
    p = await open({ obdBlockedInExt: true });
    await connect(p); await p.waitForTimeout(2500);
    assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
    assert(await card(p, 'load') === '92', 'huile = ' + await card(p, 'load'));
    assert((await cmds(p)).filter(x => x === '1001').length > 2, 'pas d\'alternance des sessions');
    return p;
  });

  await test('App Android : transport natif, reconnexion automatique', async () => {
    let p = await open({ transport: 'android' });
    await connect(p);
    await p.waitForTimeout(800);
    assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
    assert((await p.evaluate(() => window.__sim.msgs))[0] === 'ready', 'pas de message « ready »');
    await p.evaluate(() => window.__sim.drop(1500));
    await waitStatus(p, /PERDUE/, 3000);
    assert(await card(p, 'water') === '--', 'eau pendant la coupure');
    await waitStatus(p, /OBD/, 10000);
    await p.context().close();
    p = await open({ transport: 'android', androidAuto: true });
    await waitStatus(p, /OBD/, 10000);
    return p;
  });

  await test('App iPhone : valeurs envoyées par l\'app, contact coupé, perte de liaison', async () => {
    const p = await open({ transport: 'ios' });
    await p.evaluate(() => window.MFD.state('connecting', null));
    await waitStatus(p, /CONNEXION/, 2000);
    assert(await card(p, 'water') === '--', 'eau pendant la connexion');
    await p.evaluate(() => window.MFD.set({ boost: 0.8, rpm: 3000, water: 95, iat: 30, thr: 50, load: 40, speed: 60, volt: 14.2, oil: null, target: null }));
    await waitStatus(p, /OBD/, 2000);
    await p.waitForTimeout(1500);
    assert(await card(p, 'water') === '95', 'eau = ' + await card(p, 'water'));
    assert(await label4(p) === 'CHARGE MOTEUR', 'huile absente : charge affichée');
    await p.evaluate(() => window.MFD.set({ boost: 0.8, rpm: 3000, water: null, iat: 30, thr: 50, load: 40, speed: 60, volt: 14.2 }));
    await p.waitForTimeout(300);
    assert(await card(p, 'water') === '--', 'valeur trop ancienne → « -- »');
    await p.evaluate(() => window.MFD.state('wait', 12.31));
    await waitStatus(p, /CONTACT/, 2000);
    assert(await p.textContent('#volt') === '12.3V', 'tension contact coupé : ' + await p.textContent('#volt'));
    assert(await card(p, 'thr') === '--', 'papillon contact coupé');
    await p.evaluate(() => window.MFD.state('lost', null));
    await waitStatus(p, /PERDUE/, 2000);
    assert(await card(p, 'water') === '--', 'eau après perte');
    await p.evaluate(() => window.MFD.state('idle', null));
    await waitStatus(p, /DÉMO/, 2000);
    await page(p, 'p-diag'); await p.click('#bDtcRead');
    assert(p.dialogs.some(d => d.includes('page web')), 'message diagnostic iPhone');
    return p;
  });

  await test('Thème de couleur mémorisé, témoin de passage de rapport', async () => {
    const p = await open();
    await page(p, 'p-set');
    await p.click('#themes button[data-t=rouge]');
    await p.reload();
    const g = await p.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--g').trim());
    assert(g === '#ff4436', 'couleur après rechargement : ' + g);
    await page(p, 'p-set');
    await p.fill('#shiftRpm', '2000'); await p.press('#shiftRpm', 'Enter'); await p.click('#bAlertReset');
    await connect(p);
    await p.waitForFunction(() => document.body.classList.contains('shift'), null, { timeout: 8000 });
    return p;
  });

  await test('Affichage téléphone en portrait', async () => {
    const p = await open({}, { width: 390, height: 844 });
    await p.waitForFunction(() => [...document.querySelectorAll('.mx')].filter(e => e.textContent).length >= 2);   // « MAX » affichés
    const over = await p.evaluate(() => document.documentElement.scrollWidth > innerWidth || document.body.scrollWidth > innerWidth);
    assert(!over, 'débordement horizontal');
    return p;
  });

  await browser.close();
  const ok = results.filter(Boolean).length;
  console.log(`\n${ok}/${results.length} tests réussis`);
  process.exit(ok === results.length ? 0 : 1);
})();
