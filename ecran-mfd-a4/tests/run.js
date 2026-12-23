// Tests automatiques de l'écran MFD (index.html) avec un adaptateur ELM327 simulé (simulateur.js).
// Lancement : node run.js   (Playwright + Chromium nécessaires : npm install playwright && npx playwright install chromium)
// Option : node run.js <mot>  → ne lance que les tests dont le nom contient <mot>.
// Les tests tournent en même temps (un par processeur) ; ceux qui mesurent des temps passent ensuite, entre eux.
const { chromium } = require('playwright');
const fs = require('fs');
const os = require('os');
const path = require('path');

const PAGE = 'file://' + path.resolve(__dirname, '..', 'index.html');
const SIM = fs.readFileSync(path.join(__dirname, 'simulateur.js'), 'utf8');
const VIN = 'WAUZZZF40KA012345';   // numéro du simulateur
const only = (process.argv[2] || '').toLowerCase();
let browser;

// ------------------------------------------------------------ Outils
async function open(cfg = {}, viewport = { width: 900, height: 420 }, options = {}) {
  const ctx = await browser.newContext({ viewport, deviceScaleFactor: 1, ...options });
  try { await ctx.grantPermissions(['clipboard-read', 'clipboard-write']); } catch (e) {}
  const p = await ctx.newPage();
  p.errors = [];
  p.on('pageerror', e => p.errors.push(e.message));
  p.on('dialog', d => { p.errors.push('fenêtre du navigateur (invisible dans les apps) : ' + d.message()); d.dismiss(); });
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
const sim = (p, o) => p.evaluate(o => { Object.assign(window.__sim.cfg, o); }, o);
const dialog = p => p.evaluate(() => document.getElementById('dlg').hidden ? '' : document.getElementById('dlgMsg').textContent);
const active = p => p.evaluate(() => document.querySelector('main.active').id);
const page = (p, id) => p.click(`nav button[data-p=${id}]`);
const until = (p, fn, what, ms = 10000, arg) => p.waitForFunction(fn, arg, { timeout: ms }).catch(() => { throw new Error('jamais arrivé : ' + what); });
const waitStatus = async (p, re, ms = 10000) => {   // + 1 image d'affichage pour que les cases soient redessinées
  await until(p, r => new RegExp(r).test(document.getElementById('src').textContent), 'état ' + re, ms, re.source);
  await p.waitForTimeout(100);
};
const waitCard = (p, k, v, ms = 6000) => until(p, ([k, v]) => document.querySelector(`.card[data-k=${k}] .val`).firstChild.nodeValue === v, `${k} = ${v}`, ms, [k, v]);
async function connect(p) { await page(p, 'p-set'); await p.click('#bObd'); await waitStatus(p, /OBD/); await page(p, 'p-mon'); }

const tests = [];
const test = (name, fn, solo = false) => tests.push({ name, fn, solo });

// ------------------------------------------------------------ Connexion et valeurs
// Le plus long en premier. Certains défauts n'apparaissent qu'au rythme réel (valeurs périmées, session de diagnostic encore ouverte…).
test('Au rythme d\'un vrai adaptateur : connexion, test complet, puis reprise normale', async () => {
  const p = await open({ real: true, latency: 45 }), t0 = Date.now();
  await connect(p); await waitCard(p, 'load', '92', 8000);
  const ready = (Date.now() - t0) / 1000, t1 = Date.now();
  await page(p, 'p-diag'); await p.click('#bTest');
  await until(p, () => !document.getElementById('dlg').hidden, 'fin du test complet', 90000);
  const took = (Date.now() - t1) / 1000, t = await dialog(p);
  p.note = `huile affichée après ${ready.toFixed(1)} s, test complet en ${took.toFixed(0)} s`;
  for (const s of ['Huile : 92 °C (adresse 202F)', 'Boost demandé : disponible', 'moteur / boîte : 5', '7 ont répondu, 6 défaut(s)']) assert(t.includes(s), 'résumé : « ' + s + ' » manquant dans ' + t);
  assert(ready < 12 && took < 60, 'trop long : ' + p.note);   // la page annonce « environ 1 minute »
  await p.click('#dlgNo'); await page(p, 'p-mon');
  await waitCard(p, 'water', '90'); await waitCard(p, 'load', '92');
  await p.waitForTimeout(6000);                                // la session étendue s'est refermée entre-temps
  assert(await p.evaluate(() => performance.now() - AGE.oil < 4000), 'huile plus relue après le test');
  return p;
});

test('Mode démo : valeurs simulées, filigrane, bouton de connexion ; rien de la démo ne reste ensuite', async () => {
  const p = await open();
  await p.waitForTimeout(1500);
  assert(await p.evaluate(() => document.body.classList.contains('demo')), 'filigrane absent');
  assert((await status(p)).includes('DÉMO'), 'indicateur');
  assert(/^\d+$/.test(await card(p, 'water')), 'valeur eau absente');
  assert(await p.isVisible('#cta'), 'bouton de connexion absent');
  await p.click('#cta');
  await waitStatus(p, /OBD/); await waitCard(p, 'water', '90');
  assert(!(await p.isVisible('#cta')), 'bouton de connexion encore visible');
  await p.waitForTimeout(300);   // courbes et maximums : mis à jour 10 fois par seconde
  const r = await p.evaluate(() => ({ h: HIST.water.filter(Number.isFinite), m: MAX.water }));
  assert(r.h.length && r.h.every(v => v === 90), 'courbe : valeurs de la démo gardées');
  assert(r.m === 90, 'maximum de la démo gardé : ' + r.m);
  return p;
});

test('Bluetooth : données en direct, lecture groupée, huile (session étendue), boost demandé, tension', async () => {
  const p = await open();
  await connect(p);
  await p.waitForTimeout(1500);
  assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
  assert(await label4(p) === 'TEMP. HUILE', '4e case : ' + await label4(p));
  assert(await card(p, 'load') === '92', 'huile = ' + await card(p, 'load'));
  const c = await cmds(p);
  assert(c.includes('010B110D1') && c.includes('01050F1'), 'pas de lecture groupée rapide');
  assert(c.includes('1003'), 'pas de session étendue');
  assert((await p.textContent('#boostGauge')).includes('DEMANDÉ'), 'boost demandé absent');
  assert(/\d Hz/.test(await status(p)), 'fréquence absente : ' + await status(p));
  assert(await p.textContent('#volt') === '14.1V', 'tension : ' + await p.textContent('#volt'));
  assert(!(await p.evaluate(() => document.body.classList.contains('demo'))), 'filigrane démo resté');
  return p;
});

test('Adaptateur simple : sans lecture groupée ni réponse rapide', async () => {
  const p = await open({ multi: false, fastReply: false });
  await connect(p);
  await p.waitForTimeout(1500);
  assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
  assert(/^-?\d/.test(await p.evaluate(() => document.querySelector('#boostGauge text:nth-of-type(7)').textContent.trim())), 'boost');
  const c = await cmds(p), poll = c.slice(-40);
  assert(poll.includes('010B') && poll.includes('0111') && poll.includes('010C') && !poll.some(x => /^01/.test(x) && x.length !== 4), 'requêtes : ' + poll.join(','));
  return p;
});

test('Contact coupé puis mis : attente, reprise, sans PID perdus', async () => {
  const p = await open({ ignition: false });
  await page(p, 'p-set'); await p.click('#bObd');
  await waitStatus(p, /CONTACT/, 15000);
  await page(p, 'p-mon');
  assert(await card(p, 'water') === '--', 'eau devrait être -- : ' + await card(p, 'water'));
  assert(await p.textContent('#volt') === '12.4V', 'tension contact coupé : ' + await p.textContent('#volt'));
  await sim(p, { ignition: true });
  await waitStatus(p, /OBD/, 9000); await waitCard(p, 'water', '90');
  await sim(p, { ignition: false });
  await waitStatus(p, /CONTACT/, 9000);
  assert(await card(p, 'water') === '--', 'eau après coupure : ' + await card(p, 'water'));
  await sim(p, { ignition: true });
  await waitStatus(p, /OBD/, 9000); await waitCard(p, 'water', '90');
  return p;
});

test('Contact coupé pendant la recherche de l\'huile : elle est trouvée au retour du contact', async () => {
  const p = await open();
  await page(p, 'p-set'); await p.click('#bObd');
  await until(p, () => window.__sim.cmds.some(c => c.startsWith('22202F')), 'recherche de l\'huile');
  await sim(p, { ignition: false });
  await waitStatus(p, /CONTACT/, 12000);
  assert(await label4(p) === 'CHARGE MOTEUR', 'huile déjà trouvée : le scénario ne teste rien');
  await sim(p, { ignition: true });
  await waitStatus(p, /OBD/, 9000);
  await until(p, () => document.querySelector('.card[data-k=load] .label').textContent === 'TEMP. HUILE' && S.oil > 91 && S.oil < 93 && Number.isFinite(S.target), 'huile et boost demandé');
  return p;
});

test('Liaison perdue : « -- » (jamais de valeurs inventées), reconnexion automatique, maximums gardés', async () => {
  const p = await open();
  await connect(p); await p.waitForTimeout(1500);
  const max = await p.evaluate(() => { MAX.water = 104; return MAX.boost; });
  await p.evaluate(() => window.__sim.drop(3000));
  await waitStatus(p, /PERDUE/, 3000);
  assert(await card(p, 'water') === '--', 'eau : ' + await card(p, 'water'));
  assert(!(await p.evaluate(() => document.body.classList.contains('demo'))), 'repassé en démo');
  await waitStatus(p, /OBD/, 15000); await waitCard(p, 'water', '90');
  const m = await p.evaluate(() => [MAX.water, MAX.boost]);
  assert(m[0] === 104 && m[1] >= max, 'maximums effacés par la reconnexion : ' + m);
  return p;
});

test('Réponse en retard : pas de décalage entre questions et réponses', async () => {
  const p = await open();
  await connect(p); await p.waitForTimeout(1000);
  for (const [ms, burst] of [[2500, false], [1600, true], [1700, false]]) {   // plus long que le délai d'attente de la page (0,8 + 0,6 s)
    await p.evaluate(([ms, burst]) => { window.__sim.stall = ms; window.__sim.burst = burst; }, [ms, burst]);
    await p.waitForTimeout(ms + 700);
    assert(/OBD/.test(await status(p)), 'liaison considérée coupée : ' + await status(p));
  }
  await p.waitForTimeout(1500);
  assert(await card(p, 'water') === '90' && await card(p, 'load') === '92' && await card(p, 'iat') === '35', 'valeurs mélangées');
  const s = await p.evaluate(() => ({ late: STAT.late, out: STAT.out, speed: S.speed, log: LOG.join('\n') }));
  assert(s.late >= 1, 'réponse en retard non reconnue ' + JSON.stringify(s));
  assert(s.speed === 50, 'vitesse = ' + s.speed);
  assert(!/ne répond plus/.test(s.log), 'journal : ' + s.log);
  return p;
});

test('Bluetooth figé à la connexion : un nouvel appui relance une tentative', async () => {
  const p = await open({ hang: 1 });
  await page(p, 'p-set'); await p.click('#bObd');
  await waitStatus(p, /CONNEXION/, 3000); await p.waitForTimeout(500);
  assert(/CONNEXION/.test(await status(p)), 'état : ' + await status(p));
  await p.click('#bObd');
  await waitStatus(p, /OBD/, 6000);
  return p;
});

test('Adaptateur qui redémarre tout seul (démarrage du moteur) : réglages refaits', async () => {
  const p = await open();
  await connect(p); await page(p, 'p-mon');
  await p.waitForTimeout(8500);   // la page ignore ce message pendant les 8 premières secondes
  const n = await p.evaluate(() => { window.__sim.reboot(); return window.__sim.cmds.length; });
  await until(p, n => window.__sim.cmds.slice(n).includes('ATE0'), 'réglages refaits', 6000, n);
  await waitStatus(p, /OBD/); await waitCard(p, 'water', '90');
  return p;
});

test('Valeur que le calculateur ne donne plus : « -- » au lieu d\'une valeur figée', async () => {
  const p = await open({ oilExtOnly: false });
  await connect(p); await waitCard(p, 'load', '92');
  await p.evaluate(() => { LIFE.oil = 3000; });   // 15 s en vrai : raccourci pour le test
  await sim(p, { oil: null });
  await waitCard(p, 'load', '--', 8000);
  assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
  await sim(p, { oil: 101 });
  await waitCard(p, 'load', '101', 8000);
  return p;
});

test('Envoi Bluetooth raté sans déconnexion : renvoyé, sinon la liaison est refermée et rouverte', async () => {
  const p = await open();
  await connect(p); await waitCard(p, 'load', '92');
  await p.evaluate(() => { window.__sim.failWrites = 2; });
  await p.waitForTimeout(1500);
  assert(/OBD/.test(await status(p)) && !/econnexion/.test(await p.evaluate(() => LOG.join())), 'liaison coupée pour deux envois ratés');
  await p.evaluate(() => { window.__sim.silentDrop = true; window.__sim.failWrites = 1e6; });   // et le navigateur n'annonce rien
  await waitStatus(p, /PERDUE/, 3000);
  await waitStatus(p, /OBD/, 10000); await waitCard(p, 'water', '90');
  // Même panne pendant l'attente du contact.
  await sim(p, { ignition: false }); await waitStatus(p, /CONTACT/, 9000);
  await p.evaluate(() => { window.__sim.failWrites = 1e6; });
  await waitStatus(p, /PERDUE/, 8000);
  await sim(p, { ignition: true });
  await waitStatus(p, /OBD/, 15000); await waitCard(p, 'water', '90');
  return p;
});

test('Adaptateur connu du navigateur : reconnexion sans la liste, écran gardé allumé (Bluefy)', async () => {
  const p = await open({ known: true, bluefy: true });
  assert(await p.evaluate(() => window.__sim.dim) === false, 'commande d\'écran de Bluefy non envoyée');
  await connect(p);
  await p.reload();
  await waitStatus(p, /OBD/, 8000);
  assert(!(await p.evaluate(() => window.__sim.msgs)).includes('liste'), 'liste des adaptateurs rouverte');
  await page(p, 'p-set');
  assert((await p.textContent('#awake')).startsWith('✓'), 'texte écran allumé : ' + await p.textContent('#awake'));
  return p;
});

test('Huile en session normale, et calculateur qui refuse l\'OBD en session étendue', async () => {
  let p = await open({ oilExtOnly: false });
  await connect(p); await p.waitForTimeout(1000);
  assert(await label4(p) === 'TEMP. HUILE' && !(await cmds(p)).includes('1003'), 'huile en session normale');
  await p.context().close();
  p = await open({ obdBlockedInExt: true });
  await connect(p); await p.waitForTimeout(4000);
  assert(await card(p, 'water') === '90', 'eau = ' + await card(p, 'water'));
  assert(await card(p, 'load') === '92', 'huile = ' + await card(p, 'load'));
  assert((await cmds(p)).filter(x => x === '1001').length >= 2, 'pas d\'alternance des sessions');
  await page(p, 'p-diag'); await p.click('#bAudiRead');
  await until(p, () => /Wastegate/.test(document.getElementById('audiVals').textContent), 'valeurs Audi');
  await page(p, 'p-mon'); await waitCard(p, 'water', '90'); await p.waitForTimeout(500);
  assert(!/nouvelle préparation/.test(await p.evaluate(() => LOG.join())), 'adaptateur repréparé pour rien');
  return p;
});

test('Lecture des réponses de l\'adaptateur : formats variés, réponses en retard', async () => {
  const p = await open();
  const r = await p.evaluate(() => {
    const J = JSON.stringify, h = a => a.map(b => b.map(hx).join(''));
    return {
      simple: h(msgs('41 0B 9C \r\r>')), colle: h(msgs('410B9C110D0D32\r\r>')), echo: J(parse01('010B1\r410B9C\r\r>')),
      texte: msgs('SEARCHING...\rNO DATA\r\r>').length, cherche: h(msgs('SEARCHING...4100BE3FA813\r\r>')),
      long: h(msgs('00A\r0:430401710300\r1:03020299AAAAAA\r\r>')), coupe: msgs('00B\r0:5902FFD12300\r\r>')[0].cut,
      melange: msgsH('7E81008430301710300\r7E9 04 43 01 07 00 AA AA AA\r7E8210302AAAAAAAAAA\r\r>').map(x => x.id + ':' + x.b.map(hx).join('')),
      groupe: J(parse01('410B9C110D0D32\r\r>')), long2: J(parse01('410C1AF80455\r\r>')),
      retard: [['010B110D1', '410C1AF8\r\r>'], ['010B110D1', '410B9C\r\r>'], ['ATRV', '410B9C\r\r>'], ['ATRV', '14.1V\r\r>'], ['0100', 'OK\r\r>'], ['ATE0', 'ATE0\rOK\r\r>'],
        ['22202F1', '6239C10640\r\r>'], ['22202F1', '62202F0E42\r\r>'], ['22202F1', '7F2231\r\r>'], ['010C1', '7F2231\r\r>'], ['010C1', 'NO DATA\r\r>'], ['19028D', '5902FF\r\r>'], ['03', '4300\r\r>'], ['1003', '5003003201F4\r\r>']]
        .map(([c, x]) => isLate(c, x) ? 1 : 0).join(''),
    };
  });
  const want = { simple: ['410B9C'], colle: ['410B9C110D0D32'], echo: '{"0B":[156]}', texte: 0, cherche: ['4100BE3FA813'],
    long: ['43040171030003020299'], coupe: 11, melange: ['7E8:4303017103000302', '7E9:43010700'],
    groupe: '{"11":[13],"0B":[156],"0D":[50]}', long2: '{"0C":[26,248],"04":[85]}', retard: '10101010010000' };
  for (const k in want) assert(JSON.stringify(r[k]) === JSON.stringify(want[k]), k + ' : ' + JSON.stringify(r[k]) + ' au lieu de ' + JSON.stringify(want[k]));
  return p;
});

test('Retour à la charge moteur : choix gardé à la connexion suivante', async () => {
  const p = await open({ oilExtOnly: false });
  await connect(p); await waitCard(p, 'load', '92');
  await page(p, 'p-set'); await p.click('#bOilReset'); await page(p, 'p-mon');
  await waitCard(p, 'load', '55');
  assert(await label4(p) === 'CHARGE MOTEUR', '4e case : ' + await label4(p));
  await p.reload(); await connect(p); await waitCard(p, 'load', '55'); await p.waitForTimeout(800);
  assert(await label4(p) === 'CHARGE MOTEUR', 'choix oublié : ' + await label4(p));
  return p;
});

test('Recherche de la température d\'huile : bonne adresse proposée, choix enregistré', async () => {
  const p = await open({ latency: 1 });
  await connect(p); await page(p, 'p-set');
  await p.fill('#oilRef', '90'); await p.click('#bOilScan');
  await until(p, () => /202F → 92/.test(document.getElementById('oilResults').textContent), 'adresse 202F proposée', 60000);
  await p.click('#oilResults button:has-text("202F")');
  await page(p, 'p-mon'); await waitCard(p, 'load', '92');
  assert(await p.evaluate(() => JSON.parse(localStorage.getItem('mfd.huileAudi')).did) === '202F', 'adresse non enregistrée');
  return p;
});

// D'après les rapports de la vraie voiture : 202F, 39C0 et 39C1 refusées, 11BE répond autre chose qu'une température.
const REELLE = { latency: 1, oil: null, target: false, water: 84, did: { '39C0': null, '11BE': [0xFF, 0xF6], '1028': [0x50], '105A': [0x02, 0x9E],
  '11D4': [0x0D, 0x1B], '11D5': [0x0D, 0xF3], '11C2': [0x11, 0xD4, 0x01], '1301': [0x12, 0x34] } };          // 11D4 = 62 °C, 11D5 = 84 °C
const releve = r => (r.match(/— Adresses Audi[^]*?\n\n/) || ['(pas de relevé)'])[0].slice(0, 700);

test('Voiture réelle sans adresse connue : charge moteur affichée, recherche rapide, toutes les adresses dans le rapport', async () => {
  return (await Promise.all([{ multi22: true }, { multi22: false }, { strict22: true }].map(async cas => {
    const p = await open({ ...REELLE, ...cas }, { width: 393, height: 760 }), nom = JSON.stringify(cas), by3 = !!cas.multi22;
    await connect(p); await p.waitForTimeout(700);
    assert(await label4(p) === 'CHARGE MOTEUR', '4e case : ' + await label4(p));
    await page(p, 'p-set'); await p.fill('#oilRef', '60'); const n = (await cmds(p)).length; await p.click('#bOilScan');
    await until(p, () => /11D4 → 62 °C/.test(document.getElementById('oilResults').textContent), 'bonne adresse proposée ' + nom, 60000);
    const q = (await cmds(p)).slice(n), t = await p.textContent('#oilResults');
    assert(/^.*?11D4 → 62/.test(t.replace(/^[^]*?:/, '')), 'la plus proche de la jauge doit venir en premier : ' + t);
    assert(!/11D5/.test(t), 'valeur trop loin de la jauge : ' + t);
    assert(q.filter(c => c.startsWith('22')).length < (by3 ? 1500 : 1900), nom + ' questions : ' + q.filter(c => c.startsWith('22')).length);
    const r = await p.evaluate(() => report());
    for (const x of ['1028=50', '105A=029E', '11D4=0D1B', '11D5=0DF3', '11C2=11D401', '11BE=FFF6', 'jauge d\'huile : 60', 'Relu à', 'Combiné d\'instruments', ...(by3 ? ['3 par question', '1301=1234'] : [])])
      assert(r.includes(x), nom + ' rapport sans « ' + x + ' » : ' + releve(r));
    await p.click('#oilResults button:has-text("11D4")'); await page(p, 'p-mon'); await waitCard(p, 'load', '62');
    return p;
  }))).pop();
});

test('TEST COMPLET tant que l\'huile manque : jauge demandée, relevé joint, suivi en roulant, puis arrêt une fois l\'huile choisie', async () => {
  const p = await open({ ...REELLE, speed: 0 }, { width: 393, height: 760 });
  await connect(p); await p.waitForTimeout(500); await page(p, 'p-diag');
  await p.click('#bTest'); assert(/jauge d'huile/.test(await dialog(p)), 'jauge non demandée : ' + await dialog(p));
  await p.click('#dlgNo'); await p.waitForTimeout(300);
  assert(!/TEST/.test(await p.textContent('#src')), 'test lancé malgré ANNULER');
  await p.click('#bTest'); await p.click('#dlgPick button:has-text("60°")');
  await until(p, () => /Recherche de l'huile.* [3-6]\d %/.test(document.getElementById('testMsg').textContent), 'avancement affiché', 30000);
  assert(/interrompu, \d+ prévues/.test(await p.evaluate(() => report())), 'relevé partiel absent du rapport pendant le test');
  await until(p, () => /Test terminé/.test(document.getElementById('dlgMsg').textContent) && !document.getElementById('dlg').hidden, 'fin du test', 60000);
  const t = await dialog(p); assert(/pas encore reconnue, mais \d+ valeurs/.test(t), 'résumé : ' + t);
  await p.click('#dlgOk'); let r = await p.inputValue('#repText');
  for (const x of ['11D4=0D1B', '1301=1234', 'jauge d\'huile : 60', 'Relu à', 'water=84']) assert(r.includes(x), 'rapport sans « ' + x + ' » : ' + releve(r));
  assert(!r.includes('interrompu'), 'relevé complet dit interrompu');
  // Suivi : une ligne par tour, sans gêner l'affichage ; gardé après avoir rouvert la page.
  await until(p, () => /Suivi en roulant[^]*eau=84[^]*0D1B/.test(report()), 'suivi dans le rapport', 30000);
  await p.reload(); r = await p.evaluate(() => report());
  assert(/11D4=0D1B/.test(r) && /eau=84/.test(r), 'relevé ou suivi perdu en rouvrant la page');
  await connect(p); await page(p, 'p-set');
  assert(/valeurs possibles sont suivies/.test(await p.textContent('#oilState')), 'réglages : ' + await p.textContent('#oilState'));
  await p.evaluate(() => setOil({ did: '11D4', f: 'k10', ext: false }, 62)); await p.waitForTimeout(300);
  const n = (await cmds(p)).length; await p.waitForTimeout(4000);
  assert(!(await cmds(p)).slice(n).some(c => /^22.*11D5/.test(c)), 'suivi encore actif alors que l\'huile est trouvée');
  await page(p, 'p-mon'); await waitCard(p, 'load', '62');
  return p;
});

test('TEST COMPLET en roulant : avertissement ; liaison coupée pendant le relevé : ce qui est lu reste dans le rapport', async () => {
  const p = await open({ ...REELLE, latency: 4 }, { width: 393, height: 760 });          // la voiture simulée roule
  await connect(p); await p.waitForTimeout(500); await page(p, 'p-diag');
  await p.click('#bTest'); assert(/La voiture roule/.test(await dialog(p)), 'pas d\'avertissement : ' + await dialog(p));
  await p.click('#dlgNo'); await p.waitForTimeout(200); assert(!/TEST/.test(await p.textContent('#src')), 'test lancé malgré ANNULER');
  await p.click('#bTest'); await p.click('#dlgOk'); await p.click('#dlgOk');             // passager, puis « je ne sais pas »
  await until(p, () => /Recherche de l'huile.* [67]\d %/.test(document.getElementById('testMsg').textContent), 'relevé en cours', 60000);
  assert(/session normale/.test(releve(await p.evaluate(() => report()))), 'session étendue ouverte en roulant');
  await p.evaluate(() => window.__sim.drop(500));
  await until(p, () => /interrompu/.test(document.getElementById('testMsg').textContent), 'interruption annoncée', 20000);
  const r = await p.evaluate(() => report());
  assert(/11D4=0D1B/.test(r) && /interrompu, \d+ prévues/.test(r), 'relevé partiel perdu : ' + releve(r));
  return p;
});

// ------------------------------------------------------------ Diagnostic
test('DIAG : codes par calculateur, VIN, scan (trames multiples), effacement confirmé, reprise de la lecture', async () => {
  const p = await open();
  await connect(p);
  await page(p, 'p-diag');
  await p.click('#bDtcRead');
  await until(p, () => document.querySelectorAll('#dtcList .dtc').length > 0 && /VIN/.test(document.getElementById('vehInfo').textContent), 'codes OBD');
  const d = await p.$$eval('#dtcList .dtc', x => x.map(e => e.querySelector('b').textContent + ' ' + e.querySelector('small').textContent).sort().join(' | '));
  assert(d === 'P0171 confirmé · moteur | P0300 confirmé · moteur | P0302 confirmé · moteur | P0700 confirmé · boîte de vitesses | P2299 en attente · moteur', 'codes OBD : ' + d);
  assert((await p.textContent('#milState')).includes('ALLUMÉ'), 'voyant');
  assert((await p.textContent('#vehInfo')).includes(VIN), 'VIN');
  await p.click('#bModScan');
  await until(p, () => /calculateur\(s\) ont répondu/.test(document.getElementById('modList').textContent), 'fin du scan', 20000);
  const m = await p.textContent('#modList');
  for (const s of ['P0301 00', 'C1006 12', 'court-circuit au plus', 'U1123 00', 'B1234 13', 'circuit ouvert', 'MODULE_713', 'Infodivertissement (MMI) : pas de réponse', '131687', 'appel d\'urgence', '131830'])
    assert(m.includes(s), 'scan : « ' + s + ' » manquant');
  assert(!/Injecteur|P0202/.test(m), 'numéro interne de la passerelle pris pour un code injecteur');
  await until(p, () => { const c = window.__sim.cmds, l = c.lastIndexOf('ATSH7E0');
    return l > c.lastIndexOf('ATSH710') && c.slice(l).includes('010B110D1'); }, 'lecture en direct reprise après le scan', 5000);
  await p.click('#bDtcClear');
  assert(/Effacer/.test(await dialog(p)), 'pas de demande de confirmation');
  await p.click('#dlgNo'); await p.waitForTimeout(400);
  assert(!(await cmds(p)).includes('04'), 'effacé malgré « ANNULER »');
  await p.click('#bDtcClear'); await p.click('#dlgOk');
  await until(p, () => /Aucun code défaut/.test(document.getElementById('dtcList').textContent), 'codes effacés');
  await page(p, 'p-mon'); await waitCard(p, 'water', '90');
  return p;
});

test('TEST COMPLET : un seul bouton, rapport copié, jamais de numéro VIN dedans', async () => {
  const p = await open();
  await connect(p);
  await until(p, () => Number.isFinite(S.oil), 'huile');
  await p.evaluate(() => { LIFE.oil = 300; });   // en vrai le test dure bien plus de 15 s : la valeur affichée a expiré à la fin
  await page(p, 'p-diag');
  await p.click('#bTest'); await p.waitForTimeout(150); await p.click('#bTest');   // double appui
  await until(p, () => /Étape 5 sur 5/.test(document.getElementById('testMsg').textContent), 'dernière étape', 30000);
  await until(p, () => /Test terminé/.test(document.getElementById('dlgMsg').textContent) && !document.getElementById('dlg').hidden, 'fin du test', 30000);
  const t = await dialog(p);
  await p.evaluate(() => { delete LIFE.oil; });
  for (const s of ['Huile : 92 °C (adresse 202F)', 'Boost demandé : disponible', 'moteur / boîte : 5', '7 ont répondu, 6 défaut(s)']) assert(t.includes(s), 'résumé : « ' + s + ' » manquant dans ' + t);
  await p.click('#dlgOk');
  await until(p, () => /✓ Rapport copié/.test(document.getElementById('repMsg').textContent), 'copie du rapport');
  const r = await p.evaluate(() => navigator.clipboard.readText());
  for (const s of ['Module 03 Freins ABS / ESP (MODULE_713) : C1006 12', 'Module 09 Électronique centrale : pas de réponse', '8W0907115T · 0003 · R4 2.0l TFSI', '— Valeurs OBD brutes —', '42=3714', '62=91', '1003 →', 'Bluetooth : service 0000fff0', 'Valeurs au début du test : boost='])
    assert(r.includes(s), 'rapport : « ' + s + ' » manquant');
  assert((await p.textContent('#vehInfo')).includes(VIN), 'VIN absent de l\'écran');
  assert(!r.includes(VIN) && !r.includes('57 41 55 5A') && !r.includes('5741555A'), 'le VIN est dans le rapport');
  assert(!(await cmds(p)).includes('22F190'), 'VIN demandé aux calculateurs');
  assert((await cmds(p)).filter(c => c === 'ATFCSM1').length === 1, 'test lancé deux fois');
  assert(await p.evaluate(() => oilCfg.ext === true), 'huile : la session étendue, encore ouverte, a faussé le test');
  await p.evaluate(() => { S.oil = NaN; });
  await page(p, 'p-mon'); await waitCard(p, 'water', '90'); await waitCard(p, 'load', '92');   // huile relue après le test
  return p;
});

test('Test complet interrompu par une coupure : message clair, valeurs revenues ensuite', async () => {
  const p = await open();
  await connect(p); await page(p, 'p-diag'); await p.click('#bTest');
  await until(p, () => /Étape 5 sur 5/.test(document.getElementById('testMsg').textContent), 'dernière étape', 30000);
  await p.evaluate(() => window.__sim.drop(500));
  await until(p, () => /interrompu/.test(document.getElementById('testMsg').textContent), 'message d\'interruption', 5000);
  await waitStatus(p, /OBD/, 15000);
  const n = (await cmds(p)).length; await p.waitForTimeout(1200);
  assert(!(await cmds(p)).slice(n).some(c => /^(19|ATSH7[0-7])/.test(c)), 'l\'ancien test continue sur la nouvelle liaison');
  await page(p, 'p-mon'); await waitCard(p, 'water', '90');
  return p;
});

test('Clone qui garde le filtre du scan, ou sans contrôle de flux : la lecture reprend quand même', async () => {
  const p = await open({ stickyFilter: true, flow: false });
  await connect(p); await page(p, 'p-diag'); await p.click('#bModScan');
  await until(p, () => /calculateur\(s\) ont répondu/.test(document.getElementById('modList').textContent), 'fin du scan', 20000);
  assert((await p.textContent('#modList')).includes('(gateway) (MOD…) : 4 défaut(s), liste incomplète'), 'réponse incomplète non signalée : ' + await p.textContent('#modList'));
  await waitStatus(p, /OBD/, 15000); await page(p, 'p-mon'); await waitCard(p, 'water', '90', 15000);
  return p;
});

test('Rapport technique copiable', async () => {
  const p = await open();
  await connect(p);
  await page(p, 'p-diag');
  await p.click('#bReport');
  const r = await p.inputValue('#repText'), v = await p.evaluate(() => VERSION);
  for (const s of ['version ' + v, 'ELM327 v1.5', '1003 →', '22202F', 'Lecture groupée : oui', 'PID fournis', 'délais dépassés : 0'])
    assert(r.includes(s), 'rapport : « ' + s + ' » manquant');
  await until(p, () => document.getElementById('repMsg').textContent.length > 5, 'message de copie', 5000);   // copie asynchrone
  return p;
});

// ------------------------------------------------------------ Alertes et commandes
test('Alerte de température : bandeau, annonce vocale au choix ; moteur froid en bleu', async () => {
  const p = await open({ water: 112 });
  await page(p, 'p-set'); await p.click('#bVoice');
  await connect(p);
  await until(p, () => document.getElementById('alert').className === 'warn', 'alerte orange', 5000);
  await sim(p, { water: 121 });
  await until(p, () => document.getElementById('alert').className === 'crit', 'alerte rouge', 6000);
  assert((await p.textContent('#alert')).includes('EAU 121'), 'texte de l\'alerte');
  const said = (await p.evaluate(() => window.__sim.said)).join(' / ');
  assert(/Température d'eau : 112 degrés/.test(said) && /Attention ! Température d'eau : 121 degrés/.test(said), 'annonces : ' + said);
  await sim(p, { water: 45 });
  await until(p, () => document.querySelector('.card[data-k=water]').classList.contains('cold') && !document.getElementById('alert').className, 'moteur froid en bleu', 8000);
  return p;
});

test('Glisser le doigt change de page ; pas en faisant défiler', async () => {
  const p = await open({}, { width: 390, height: 844 }, { hasTouch: true });
  const swipe = (dx, dy = 0) => p.evaluate(([dx, dy]) => {
    const el = document.querySelector('main.active'), at = (x, y) => new Touch({ identifier: 1, target: el, clientX: x, clientY: y });
    el.dispatchEvent(new TouchEvent('touchstart', { bubbles: true, touches: [at(200, 400)], changedTouches: [at(200, 400)] }));
    el.dispatchEvent(new TouchEvent('touchend', { bubbles: true, touches: [], changedTouches: [at(200 + dx, 400 + dy)] }));
  }, [dx, dy]);
  await swipe(-120); assert(await active(p) === 'p-graph', 'glisser à gauche : ' + await active(p));
  await swipe(-120, 10); assert(await active(p) === 'p-lap', 'glisser à gauche (2) : ' + await active(p));
  await swipe(120); assert(await active(p) === 'p-graph', 'glisser à droite : ' + await active(p));
  await swipe(-80, 200); await swipe(-20); assert(await active(p) === 'p-graph', 'mouvement vertical ou trop court pris pour un glissement');
  await swipe(120); await swipe(120); assert(await active(p) === 'p-mon', 'première page dépassée');
  return p;
});

// Écran « À l'écoute » de CarPlay : la page y publie un titre et une image à la place de ceux d'une chanson.
const IPHONE = { hasTouch: true, userAgent: 'Mozilla/5.0 (iPhone; CPU iPhone OS 26_1 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 Bluefy/3.9' };
test('Écran de la voiture (CarPlay) : titre, image, vues par les boutons du volant, alerte, arrêt, reprise', async () => {
  const p = await open({}, { width: 393, height: 760 }, IPHONE);
  // Ce que l'iPhone recevrait, et les boutons de l'écran de la voiture ou du volant.
  const now = () => p.evaluate(() => { const m = navigator.mediaSession.metadata; return m && { t: m.title, a: m.artist, b: m.album, img: m.artwork.map(x => x.src) }; });
  const spy = () => p.evaluate(() => { window.__car = {}; const o = navigator.mediaSession.setActionHandler.bind(navigator.mediaSession); navigator.mediaSession.setActionHandler = (k, f) => { __car[k] = f; o(k, f); }; });
  const shows = (re, what) => until(p, r => { const m = navigator.mediaSession.metadata; return m && new RegExp(r).test(m.title + ' | ' + m.artist); }, what, 6000, re);
  await spy(); await page(p, 'p-set');
  assert(await now() === null, 'rien ne doit être envoyé avant le bouton');
  await p.click('#bCar'); await shows('^DÉMO · BOOST .* bar \\| CHARGE \\d+ % · EAU \\d+ °C$', 'mode démo annoncé');
  const snd = await p.evaluate(() => ({ on: !car.snd.paused, loop: car.snd.loop, muted: car.snd.muted, s: car.snd.duration }));
  assert(snd.on && snd.loop && !snd.muted && snd.s >= 60, 'son muet en boucle : ' + JSON.stringify(snd));   // un son coupé ou trop court n'apparaît pas dans « À l'écoute »
  await p.click('#bObd'); await shows('^BOOST -?\\d\\.\\d\\d bar \\| HUILE 92 °C · EAU 90 °C$', 'valeurs en direct');
  const a = await now(); await p.waitForTimeout(1300); const b = await now();
  assert(/^data:image\/png;base64,.{9000,}/.test(a.img[0]) && a.img[0] !== b.img[0], 'image absente ou figée');
  assert(/PIC \d\.\d\d bar · 14\.1 V/.test(b.b), '3e ligne : ' + b.b);
  await p.evaluate(() => __car.nexttrack()); await shows('^HUILE 92 °C \\| EAU 90 °C · ADM\\. 35 °C$', 'bouton suivant : températures');
  await p.evaluate(() => { __car.previoustrack(); __car.previoustrack(); });
  assert(await p.textContent('#bCarView') === 'VUE : TOUT', 'bouton précédent : ' + await p.textContent('#bCarView'));
  await shows('^-?\\d\\.\\d\\d bar · H 92° · E 90° \\| ADM\\. 35 °C$', 'vue « tout » : l\'essentiel dans le titre');   // seule ligne montrée par certaines voitures
  await sim(p, { water: 119 }); await shows('^⚠ EAU 119 °C \\| -?\\d\\.\\d\\d bar · H 92° · E 119°$', 'alerte en titre'); await sim(p, { water: 90 });
  await p.evaluate(() => __car.nexttrack());
  await p.evaluate(() => __car.pause()); await until(p, () => car.snd.paused && /En pause/.test(document.getElementById('carMsg').textContent), 'pause depuis la voiture');
  const c = await now(); await shows('^BOOST', 'fin de l\'alerte, toujours publié en pause'); assert((await now()).img[0] !== c.img[0], 'image figée en pause');
  await p.evaluate(() => __car.play()); await until(p, () => !car.snd.paused, 'lecture depuis la voiture');
  // Navigateur quitté : iOS peut arrêter la page, aucune valeur ne doit rester figée dans la voiture. Le retour remet tout en route.
  const seen = v => p.evaluate(v => { Object.defineProperty(document, 'visibilityState', { value: v, configurable: true }); document.dispatchEvent(new Event('visibilitychange')); return navigator.mediaSession.metadata.title; }, v);
  assert(await seen('hidden') === 'EN PAUSE', 'dernières valeurs laissées sur l\'écran de la voiture');
  await p.waitForTimeout(2300); assert((await now()).t === 'EN PAUSE', 'valeurs remises alors qu\'iOS peut encore geler la page');
  await p.evaluate(() => { car.hid = 15; }); await shows('^BOOST', 'page qui tourne encore après 15 s, navigateur caché'); await seen('visible');
  assert(await seen('hidden') === 'EN PAUSE', 'navigateur quitté une deuxième fois');
  await p.evaluate(() => car.snd.pause()); assert(/^BOOST/.test(await seen('visible')), 'pas de retour des valeurs');
  await until(p, () => !document.getElementById('dlg').hidden && /en pause/.test(document.getElementById('dlgMsg').textContent), 'reprise proposée au retour'); await p.click('#dlgOk'); await until(p, () => !car.snd.paused, 'son repris au retour');
  await p.evaluate(() => { S.boost = -0.62; }); await sim(p, { ignition: false }); await shows('^CONTACT \\? \\| MFD A4$', 'contact coupé annoncé');
  // Rouverte plus tard : reprise en connectant l'adaptateur, sans repasser par les réglages, mais pas en démo ; puis arrêt pour de bon.
  await p.reload(); await spy(); await p.waitForTimeout(300);
  assert(await now() === null, 'son démarré sans toucher (refusé par l\'iPhone)');
  await page(p, 'p-graph'); await page(p, 'p-mon'); await p.waitForTimeout(300);
  assert(await now() === null, 'musique coupée en mode démo');
  await p.click('#cta'); await shows('^BOOST', 'reprise à la connexion');
  await page(p, 'p-set'); await p.click('#bCar'); assert(await now() === null && await p.evaluate(() => car.snd.paused), 'encore affiché après l\'arrêt');
  await p.reload(); await page(p, 'p-mon'); await p.waitForTimeout(1200); assert(await now() === null, 'reparti alors qu\'il était arrêté');
  // Rien de tout cela sur un ordinateur ou dans l'app Android.
  const q = await open(); await page(q, 'p-set'); assert(!(await q.isVisible('#carCard')), 'visible sur un ordinateur'); await q.context().close();
  return p;
});

test('Thème de couleur mémorisé, témoin de passage de rapport, records effacés après confirmation', async () => {
  const p = await open();
  await page(p, 'p-set');
  await p.click('#themes button[data-t=rouge]');
  await p.evaluate(() => localStorage.setItem('mfd.perf', '[7120,2900]'));
  await p.reload();
  const g = await p.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--g').trim());
  assert(g === '#ff4436', 'couleur après rechargement : ' + g);
  await page(p, 'p-lap');
  assert((await p.textContent('#pfb-0')).includes('7.12'), 'record absent');
  await p.click('#perfCard'); await p.click('#dlgNo'); await p.waitForTimeout(100);
  assert((await p.textContent('#pfb-0')).includes('7.12'), 'record effacé malgré « GARDER »');
  await p.click('#perfCard'); await p.click('#dlgOk'); await p.waitForTimeout(100);
  assert(await p.textContent('#pfb-0') === '', 'record non effacé');
  await p.click('#bStart'); assert(await p.textContent('#bStart') === 'STOP', 'bouton STOP');
  await p.click('#bReset'); assert(await p.textContent('#bStart') === 'START', 'bouton START');
  await page(p, 'p-set');
  await p.fill('#shiftRpm', '2000'); await p.press('#shiftRpm', 'Enter'); await p.click('#bAlertReset');
  await connect(p);
  await until(p, () => document.body.classList.contains('shift'), 'témoin de passage de rapport', 8000);
  return p;
});

// ------------------------------------------------------------ Applications
test('App Android : transport natif, reconnexion automatique, effacement et partage', async () => {
  let p = await open({ transport: 'android' });
  await connect(p); await waitCard(p, 'water', '90');
  assert((await p.evaluate(() => window.__sim.msgs))[0] === 'ready', 'pas de message « ready »');
  await page(p, 'p-diag'); await p.click('#bShare');
  assert((await p.evaluate(() => window.__sim.msgs)).some(m => m.startsWith('share:MFD A4 B9')), 'rapport non transmis à l\'app');
  await p.click('#bDtcClear'); await p.click('#dlgOk');
  await until(p, () => /Aucun code défaut/.test(document.getElementById('dtcList').textContent), 'codes effacés dans l\'app Android');
  await page(p, 'p-set'); await p.click('#bVoice');
  assert((await p.evaluate(() => window.__sim.msgs)).includes('say:Annonce vocale activée.'), 'annonce vocale non transmise à l\'app');
  await page(p, 'p-mon'); await waitCard(p, 'water', '90');
  await p.evaluate(() => window.__sim.drop(1500));
  await waitStatus(p, /PERDUE/, 3000);
  assert(await card(p, 'water') === '--', 'eau pendant la coupure');
  await waitStatus(p, /OBD/, 10000);
  await p.context().close();
  p = await open({ transport: 'android', androidAuto: true });
  await waitStatus(p, /OBD/, 10000);
  return p;
});

test('App Android : recherche visible, rien trouvé → message et nouvel essai, ouverture au démarrage', async () => {
  const p = await open({ transport: 'android', found: false }), msgs = () => p.evaluate(() => window.__sim.msgs);
  await p.click('#cta');
  await until(p, () => /RECHERCHE/.test(document.getElementById('cta').textContent) && /RECHERCHE/.test(document.getElementById('src').textContent), 'recherche visible', 1000);
  await p.click('#cta');                                       // un second appui ne relance pas une recherche en cours
  await until(p, () => !document.getElementById('dlg').hidden, 'message « rien trouvé »', 2000);
  assert((await dialog(p)).startsWith('Aucun adaptateur OBD trouvé.'), 'message : ' + await dialog(p));
  assert((await msgs()).filter(m => m === 'connect').length === 1, 'recherche lancée deux fois');
  assert(/CONNECTER/.test(await p.textContent('#cta')) && /DÉMO/.test(await status(p)), 'écran resté sur « recherche »');
  await sim(p, { found: true }); await p.click('#dlgOk');      // RÉESSAYER
  await waitStatus(p, /OBD/, 5000); await waitCard(p, 'water', '90');
  assert(await p.evaluate(() => document.getElementById('bAuto').hidden), 'bouton d\'ouverture au démarrage sans l\'app');
  await p.evaluate(() => window.MFD.autoStart(false)); await page(p, 'p-set');
  assert((await p.textContent('#bAuto')).endsWith('NON'), 'ouverture au démarrage : NON');
  await p.click('#bAuto'); assert((await msgs()).includes('autostart'), 'réglage non demandé à l\'app');
  await p.evaluate(() => window.MFD.autoStart(true)); assert((await p.textContent('#bAuto')).endsWith('OUI'), 'ouverture au démarrage : OUI');
  return p;
});

test('App Android : affichage de secours sans la puce graphique, valeurs toujours à jour', async () => {
  const p = await open({ transport: 'android' }); await p.evaluate(() => MFD.light());
  await connect(p); await waitCard(p, 'water', '90');
  await p.evaluate(() => { __sim.cfg.water = 97; }); await waitCard(p, 'water', '97', 12000);
  const s = await p.evaluate(() => [getComputedStyle(document.querySelector('.card[data-k=water] .val')).textShadow, getComputedStyle(document.body, '::after').display, LOG.join(' ')]);
  assert(s[0] === 'none' && s[1] === 'none', 'lueurs ou balayage encore dessinés : ' + s.slice(0, 2));
  assert(/Affichage de secours/.test(s[2]), 'mode non signalé dans le journal');
  return p;
});

test('Appareil lent : les effets coûteux sont enlevés tout seuls, pas sur un appareil normal', async () => {
  const slow = await open({ slowFrames: 70 }), p = await open(), light = q => q.evaluate(() => document.body.classList.contains('light'));
  await until(slow, () => document.body.classList.contains('light'), 'affichage allégé', 14000);
  assert(/Appareil lent \(1\d images/.test(await slow.evaluate(() => LOG.join(' '))), 'mode non signalé dans le journal');
  await slow.evaluate(() => { __sim.cfg.slowFrames = 16; });          // l'appareil n'était lent qu'au démarrage : les effets reviennent
  await until(slow, () => !document.body.classList.contains('light'), 'retour des effets', 5000);
  await slow.evaluate(() => { __sim.cfg.slowFrames = 70; });          // toujours lent : allégé pour de bon
  await until(slow, () => document.body.classList.contains('light'), 'affichage allégé de nouveau', 14000);
  await connect(slow); await waitCard(slow, 'water', '90'); await slow.waitForTimeout(2500);
  assert(await light(slow), 'effets revenus sur un appareil toujours lent'); assert(!slow.errors.length, slow.errors.join(' | '));
  const ips = await p.evaluate(() => new Promise(r => { let n = 0, t = performance.now(); (function f() { n++; const d = performance.now() - t; if (d < 1000) requestAnimationFrame(f); else r(n * 1000 / d); })(); }));
  assert(ips < 25 || !await light(p), `affichage allégé sans raison à ${Math.round(ips)} images par seconde`);
  await slow.context().close(); return p;
}, true);

test('App Android : clavier ouvert, le champ à remplir reste visible', async () => {
  const bars = (p, on, what) => until(p, on => !!document.querySelector('nav').offsetHeight === on, what, 1500, on);
  let p;
  for (const [w, h, kw, kh] of [[1024, 600, 1024, 300], [866, 412, 824, 183]]) {
    if (p) { assert(!p.errors.length, p.errors.join(' | ')); await p.context().close(); }
    p = await open({ transport: 'android' }, { width: w, height: h }); await page(p, 'p-set');
    for (const id of ['oilRef', 'th-water-0', 'th-iat-1', 'shiftRpm']) {
      await p.setViewportSize({ width: w, height: h }); await p.focus('#' + id); await bars(p, true, `barres visibles sans clavier en ${w}×${h}`);
      await p.setViewportSize({ width: kw, height: kh });        // le clavier d'Android réduit la page, parfois avec une barre sur le côté
      await until(p, i => { const r = document.getElementById(i).getBoundingClientRect(), m = document.querySelector('main.active').getBoundingClientRect();
        return !document.querySelector('nav').offsetHeight && r.top >= m.top && r.bottom <= Math.min(m.bottom, innerHeight); }, `${id} visible au-dessus du clavier en ${w}×${h}`, 1500, id);
    }
    await p.evaluate(() => document.activeElement.blur()); await bars(p, true, 'barres de retour, saisie finie');
    await p.focus('#oilRef'); await bars(p, false, 'barres masquées, champ suivant'); await p.setViewportSize({ width: w, height: h }); await bars(p, true, 'barres de retour, clavier fermé');
  }
  return p;
});

test('App iPhone : valeurs envoyées par l\'app, contact coupé, perte de liaison', async () => {
  const p = await open({ transport: 'ios' });
  const values = { boost: 0.8, rpm: 3000, water: 95, iat: 30, thr: 50, load: 40, speed: 60, volt: 14.2, oil: null, target: null };
  await p.evaluate(() => window.MFD.state('connecting', null));
  await waitStatus(p, /CONNEXION/, 2000);
  assert(await card(p, 'water') === '--', 'eau pendant la connexion');
  await p.evaluate(v => window.MFD.set(v), values);
  await waitStatus(p, /OBD/, 2000); await waitCard(p, 'water', '95');
  assert(await label4(p) === 'CHARGE MOTEUR', 'huile absente : charge affichée');
  await p.evaluate(v => window.MFD.set({ ...v, water: null }), values);
  await waitCard(p, 'water', '--', 2000);
  await p.evaluate(v => window.MFD.set({ ...v, oil: 97 }), values); await waitCard(p, 'load', '97', 2000);
  assert(await label4(p) === 'TEMP. HUILE', 'huile lue par l\'app non affichée');
  await page(p, 'p-set'); await p.click('#bOilReset'); await page(p, 'p-mon');
  await p.evaluate(v => window.MFD.set({ ...v, oil: 97 }), values); await waitCard(p, 'load', '40', 2000);
  assert(await label4(p) === 'CHARGE MOTEUR', 'choix « charge moteur » non gardé');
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
  assert((await dialog(p)).includes('page web'), 'message diagnostic iPhone'); await p.click('#dlgOk');
  // Seuils d'alerte transmis à l'app (carte en direct), écran de la voiture.
  const seuils = () => p.evaluate(() => __sim.msgs.filter(m => /^seuils:/.test(m)).pop());
  assert(await seuils() === 'seuils:{"water":[110,118],"oil":[125,135],"iat":[60,70]}', 'seuils au démarrage : ' + await seuils());
  await page(p, 'p-set'); await p.fill('#th-oil-0', '120'); await p.keyboard.press('Tab');
  assert(/"oil":\[120,135\]/.test(await seuils()), 'seuil modifié : ' + await seuils());
  await p.click('#bCar'); await until(p, () => car.on && /verrouiller/.test(document.getElementById('carMsg').textContent), 'écran de la voiture dans l\'app');
  await p.click('#bCarView'); assert(await p.evaluate(() => __sim.vue) === 1, 'vue choisie sur l\'iPhone non transmise à l\'app');
  await p.evaluate(() => MFD.carPlaying(false, 2));                       // boutons de la voiture : l'app change de vue et met en pause
  assert(await p.textContent('#bCarView') === 'VUE : TOUT' && /En pause/.test(await p.textContent('#carMsg')), 'vue ou pause choisie dans la voiture : ' + await p.textContent('#carMsg'));
  // Au lancement suivant, c'est l'app qui reprend l'affichage, en voiture seulement : la page ne lance rien et suit ce que dit l'app.
  await p.reload(); await p.evaluate(v => window.MFD.set(v), values); await page(p, 'p-set'); await p.waitForTimeout(1500);
  assert(await p.evaluate(() => !car.on && !__sim.msgs.includes('ecoute:jouer')), 'affichage relancé par la page');
  await p.evaluate(() => MFD.carPlaying(true, 1));
  assert(/^ARRÊTER/.test(await p.textContent('#bCar')) && await p.textContent('#bCarView') === 'VUE : TEMPÉRATURES' && /verrouiller/.test(await p.textContent('#carMsg')),
    'reprise par l\'app non montrée : ' + await p.textContent('#carMsg'));
  await p.click('#bCar'); assert(await p.evaluate(() => !car.on && __sim.msgs.includes('ecoute:stop')), 'arrêt non transmis à l\'app');
  return p;
});

// ------------------------------------------------------------ Affichage
const PAGES = ['p-mon', 'p-graph', 'p-lap', 'p-diag', 'p-set'];
const SIZES = [[667, 331], [844, 340], [932, 390], [390, 664], [320, 500], [430, 850], [1024, 600], [1540, 720], [768, 1024], [1024, 768]];
// Liste des défauts d'affichage, pour chaque taille d'écran et chaque page.
async function layout(p, etat) {
  const bad = [];
  for (const [w, h] of SIZES) {
    await p.setViewportSize({ width: w, height: h });
    for (const id of PAGES) {
      await page(p, id); await p.waitForTimeout(120);
      const r = await p.evaluate(() => {
        const out = [], m = document.querySelector('main.active'), W = innerWidth, seen = e => e.getClientRects().length > 0;
        const nom = e => (e.id || e.className || e.tagName) + ' « ' + (e.textContent || e.placeholder || '').trim().slice(0, 24) + ' »';
        for (const e of [...document.querySelectorAll('header, header *, nav, nav *'), ...m.querySelectorAll('*')]) {
          if (!seen(e) || e.closest('svg') || e.id === 'log') continue;
          const b = e.getBoundingClientRect(), s = getComputedStyle(e);
          if (b.right > W + 1 || b.left < -1) out.push('hors écran : ' + nom(e));
          else if (s.overflowX !== 'visible' && e.scrollWidth > e.clientWidth + 1) out.push('coupé : ' + nom(e));
          else if (e.classList.contains('card') && e.scrollWidth > e.clientWidth + 1) out.push('déborde de sa case : ' + nom(e));
        }
        for (const e of [...m.querySelectorAll('button'), ...document.querySelectorAll('nav button')]) {   // texte des boutons à l'aise
          if (!seen(e)) continue;
          const q = document.createRange(); q.selectNodeContents(e);
          const t = q.getBoundingClientRect(), b = e.getBoundingClientRect(), room = e.closest('nav') ? 0 : 3;
          if (t.left < b.left + room || t.right > b.right - room || t.top < b.top || t.bottom > b.bottom) out.push('bouton trop serré : ' + nom(e));
        }
        for (const e of m.querySelectorAll('input[placeholder]')) {   // texte d'exemple entièrement visible
          const c = document.createElement('canvas').getContext('2d'), s = getComputedStyle(e); c.font = s.fontSize + ' ' + s.fontFamily;
          if (c.measureText(e.placeholder).width > e.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight) + 1) out.push('exemple coupé : ' + e.id);
        }
        if (['p-mon', 'p-graph', 'p-lap'].includes(m.id)) {            // pages à lire en roulant : tout doit tenir en hauteur
          if (getComputedStyle(m).overflowY === 'visible' && m.scrollHeight > m.clientHeight + 1) out.push('page trop haute : ' + m.scrollHeight + ' > ' + m.clientHeight);
          for (const c of m.querySelectorAll('.card')) if (seen(c) && c.scrollHeight > c.clientHeight + 1) out.push('case trop haute : ' + nom(c) + ' ' + c.scrollHeight + ' > ' + c.clientHeight);
        }
        return out;
      });
      r.forEach(x => bad.push(`${etat} ${w}×${h} ${id} ${x}`));
    }
    // Fenêtre de question avec le texte le plus long : boutons entiers et toujours à l'écran.
    (await p.evaluate(() => {
      ask('Effacer les codes défaut ? '.repeat(16), 'COPIER LE RAPPORT', 'FERMER');
      const out = [], q = document.querySelector('#dlg .box'), B = q.getBoundingClientRect();
      if (B.left < 0 || B.right > innerWidth || B.top < 0 || B.bottom > innerHeight) out.push('fenêtre hors écran');
      if (q.scrollWidth > q.clientWidth + 1) out.push('fenêtre trop large');
      for (const id of ['dlgOk', 'dlgNo']) {
        const e = document.getElementById(id), r = document.createRange(); r.selectNodeContents(e);
        const t = r.getBoundingClientRect(), b = e.getBoundingClientRect();
        if (t.left < b.left + 4 || t.right > b.right - 4 || r.getClientRects().length > 1) out.push('bouton trop serré : ' + e.textContent);
      }
      dlgEnd(false);
      return out;
    })).forEach(x => bad.push(`${etat} ${w}×${h} question ${x}`));
  }
  return bad;
}
const clean = bad => assert(!bad.length, bad.length + ' défaut(s) :\n     ' + bad.slice(0, 30).join('\n     '));

test('Affichage : rien de coupé ni hors écran, sur les 5 pages, couché et debout', async () => {
  const p = await open({}, { width: 750, height: 320 }, IPHONE), bad = await layout(p, 'démo');
  await p.setViewportSize({ width: 900, height: 420 }); await connect(p); await p.evaluate(() => carStart()); await p.waitForTimeout(1200);
  await p.evaluate(() => { S.boost = MAX.boost = -1; });
  clean(bad.concat(await layout(p, 'direct')));
  return p;
});

// Boîtier ou tablette Android jamais mis à jour : pas de clamp(), min(), max(), ni d'espacement dans les rangées.
test('Moteur web ancien : même affichage que sur un appareil récent, sinon message clair', async () => {
  const p = await open({ old: true }), ref = await open();
  await connect(p); await connect(ref); await p.waitForTimeout(800);
  assert(await p.evaluate(() => document.documentElement.classList.contains('old')), 'moteur ancien non reconnu');
  const sizes = q => q.evaluate(() => {
    const o = {};
    for (const s of ['header', '#src', 'nav button', 'main.active .card', 'main.active .label', 'main.active .val', 'main.active .bar', '#gtabs button', '#lapNow', '#spdRpm', '.btns button', '#p-diag button', '#p-set button'])
      [...document.querySelectorAll(s)].filter(e => e.getClientRects().length).forEach((e, i) => { const b = e.getBoundingClientRect(); o[s + ' ' + i] = [b.left, b.top, b.width, b.height, parseFloat(getComputedStyle(e).fontSize)]; });
    return o;
  });
  const diff = [];
  for (const [w, h] of SIZES) for (const q of [p, ref]) await q.setViewportSize({ width: w, height: h }).then(async () => {
    for (const id of PAGES) {
      await page(q, id);
      const s = await sizes(q); (q.seen = q.seen || {})[w + '×' + h + ' ' + id] = s;
    }
  });
  for (const k in ref.seen) for (const e in ref.seen[k]) {
    const a = ref.seen[k][e], b = (p.seen[k] || {})[e];
    if (!b) diff.push(`${k} ${e} absent`);
    else if (e !== '#src 0' && a.some((v, i) => Math.abs(v - b[i]) > 3)) diff.push(`${k} ${e} : ${a.map(Math.round)} → ${b.map(Math.round)}`);
  }
  await ref.context().close();
  assert(!diff.length, diff.length + ' écart(s) :\n     ' + diff.slice(0, 30).join('\n     '));
  clean(await layout(p, 'ancien'));
  // Encore plus vieux : le programme ne se charge pas du tout.
  const n = await p.context().newPage();
  await n.setContent(fs.readFileSync(path.resolve(__dirname, '..', 'index.html'), 'utf8').replace('const VERSION=', 'const VERSION=@'));
  await until(n, () => { const e = document.getElementById('tooOld'); return e && getComputedStyle(e).visibility === 'visible'; }, 'message « trop ancien »', 5000);
  return p;
});

// ------------------------------------------------------------ Mesures de temps (lancées à part)
test('Chrono 0-100 et 80-120 km/h', async () => {
  const p = await open({ accelAt: 4 });
  await connect(p);
  await page(p, 'p-lap');
  await until(p, () => /^\d+\.\d\d s$/.test(document.getElementById('pf-1').textContent), 'temps 80-120', 15000);
  const t0 = parseFloat(await p.textContent('#pf-0')), t1 = parseFloat(await p.textContent('#pf-1'));
  assert(t0 > 6.8 && t0 < 7.5, '0-100 = ' + t0 + ' s (attendu ~7,1)');
  assert(t1 > 2.6 && t1 < 3.15, '80-120 = ' + t1 + ' s (attendu ~2,9)');
  assert((await p.textContent('#pfb-0')).includes('record'), 'record non enregistré');
  return p;
}, true);

test('Lecture prioritaire : la valeur de la page affichée est lue le plus souvent', async () => {
  const p = await open({ latency: 45, wait: 60 });   // vitesse d'un adaptateur Bluetooth courant
  await connect(p); await p.waitForTimeout(2500);
  const share = async (id, re, act) => {
    await page(p, id); if (act) await p.click(act);
    const n = (await cmds(p)).length; await p.waitForTimeout(3000);
    const c = (await cmds(p)).slice(n), k = c.filter(x => re.test(x)).length;
    return { hz: k / 3, part: k / c.length };
  };
  const mon = await share('p-mon', /^010B/), rpm = await share('p-graph', /^010C/, '#gtabs [data-g=rpm]'), lap = await share('p-lap', /0D1?$/);
  p.note = `boost ${mon.hz.toFixed(1)}/s, régime ${rpm.hz.toFixed(1)}/s, vitesse ${lap.hz.toFixed(1)}/s`;
  assert(mon.part > .5, 'MONITEUR : boost lu ' + Math.round(mon.part * 100) + ' % du temps');
  assert(rpm.part > .5, 'GRAPHE : régime lu ' + Math.round(rpm.part * 100) + ' % du temps');
  assert(lap.part > .5, 'CHRONO : vitesse lue ' + Math.round(lap.part * 100) + ' % du temps');
  for (const k of ['water', 'iat', 'oil', 'volt', 'speed', 'rpm', 'thr', 'target']) assert(await p.evaluate(k => Number.isFinite(S[k]), k), k + ' n\'est plus lu');
  return p;
}, true);

// ------------------------------------------------------------ Lancement
async function runOne({ name, fn }) {
  const t = Date.now(); let p, ok = false;
  try {
    p = await fn();
    if (p.errors.length) throw new Error('erreur JavaScript : ' + p.errors.join(' | '));
    ok = true; console.log(`✓ ${name} (${((Date.now() - t) / 1000).toFixed(1)} s)${p.note ? ' — ' + p.note : ''}`);
  } catch (e) { console.log(`✗ ${name} — ${e.message.split('\nCall log')[0]}`); }
  if (p) await p.context().close();
  return ok;
}
(async () => {
  browser = await chromium.launch();
  const t0 = Date.now(), list = tests.filter(t => t.name.toLowerCase().includes(only)), many = list.filter(t => !t.solo), results = [];
  let i = 0;
  await Promise.all(Array.from({ length: Math.max(2, os.cpus().length) }, async () => { while (i < many.length) results.push(await runOne(many[i++])); }));
  results.push(...await Promise.all(list.filter(t => t.solo).map(runOne)));
  await browser.close();
  const ok = results.filter(Boolean).length;
  console.log(`\n${ok}/${results.length} tests réussis en ${((Date.now() - t0) / 1000).toFixed(0)} s`);
  process.exit(ok === results.length && ok ? 0 : 1);
})();
