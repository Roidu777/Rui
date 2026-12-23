// Simulateur d'adaptateur ELM327 branché sur une Audi A4 B9 (calculateur moteur Simos 18), pour les tests.
// Injecté dans la page avant son chargement. Réglages : window.__SIM_CFG (voir « cfg » ci-dessous).
// Il imite aussi les liaisons : Bluetooth du navigateur (Bluefy / Chrome), app Android (MFDAndroid), app iPhone.
(() => {
  const cfg = Object.assign({
    transport: 'ble',      // 'ble' | 'android' | 'ios' | 'flux' (hors navigateur : essai dans un vrai Android, android/essai.js)
    multi: true,           // le calculateur accepte plusieurs PID par requête
    fastReply: true,       // l'adaptateur accepte le suffixe « 1 » (réponse immédiate)
    ignition: true,        // contact mis
    oilExtOnly: true,      // température d'huile 202F seulement en session étendue (10 03)
    obdBlockedInExt: false,// le calculateur refuse le mode 01 en session étendue
    target: true,          // boost demandé (22 39C1) disponible
    multi22: true,         // le calculateur accepte plusieurs adresses par question (service 22)
    speed: null,           // vitesse fixe (km/h) ; null : 50, ou l'accélération simulée
    strict22: false,       // … mais refuse toute la question si une seule des adresses n'existe pas
    did: {},               // autres adresses du calculateur moteur : { '11D4': [0x0D, 0x1B] }
    water: 90,             // température d'eau (°C)
    oil: 92,               // température d'huile (°C), null = le calculateur ne la donne plus
    accelAt: null,         // secondes : 0 km/h jusque-là, puis +14 km/h par seconde (0-100 en 7,14 s)
    latency: 12,           // délai de réponse (ms)
    wait: 0,               // attente supplémentaire (ms) quand la question n'a pas le suffixe « 1 », comme un vrai ELM327
    real: false,           // rythme d'un vrai adaptateur : ATZ lent, silence jusqu'au délai ATST quand personne ne répond
    mtu: 20,               // taille des paquets Bluetooth
    flow: true,            // l'adaptateur connaît le contrôle de flux manuel (ATFCSM1)
    stickyFilter: false,   // clone qui ignore ATAR et « ATCRA » sans adresse : le filtre reste jusqu'à ATZ
    hang: 0,               // nombre de connexions Bluetooth qui ne se terminent jamais
    known: false,          // le navigateur garde l'autorisation de l'adaptateur (getDevices)
    bluefy: false,         // commande de Bluefy pour garder l'écran allumé (setScreenDimEnabled)
    androidAuto: false,    // app Android : reconnexion automatique au lancement
    found: true,           // app Android : un adaptateur est trouvé par la recherche
    slowFrames: 0,         // appareil lent : durée d'une image (ms) ; les attentes d'une minute sont alors raccourcies à 2 s
    old: false,            // moteur web ancien : la page doit calculer elle-même ses tailles
    elm: 'ELM327 v1.5',
  }, window.__SIM_CFG || {});
  if (cfg.old) CSS.supports = () => false;
  if (cfg.slowFrames) {
    const later = setTimeout;
    window.requestAnimationFrame = f => later(() => f(performance.now()), cfg.slowFrames);
    window.setTimeout = (f, ms, ...a) => later(f, ms === 60000 ? 2000 : ms, ...a);
  }
  const t0 = performance.now();
  const sim = window.__sim = { cfg, cmds: [], msgs: [], said: [], dim: null, searched: false, ext: -1e9, cleared: false,
    gattUp: false, refuseUntil: 0, andUp: false, hang: cfg.hang, stall: 0, failWrites: 0, silentDrop: false };
  const H = n => n.toString(16).toUpperCase().padStart(2, '0');
  const txt = s => [...s].map(ch => ch.charCodeAt(0));
  const VIN = 'WAUZZZF40KA012345';

  // ------------------------------------------------------------ La voiture
  const SUP = ['01', '04', '05', '0B', '0C', '0D', '0F', '11', '1F', '20', '21', '31', '33', '40', '42', '60', '62'];
  function bitmap(base) {
    const b = [0, 0, 0, 0];
    for (const p of SUP) { const n = parseInt(p, 16) - base - 1; if (n >= 0 && n < 32) b[n >> 3] |= 0x80 >> (n & 7); }
    return b;
  }
  function car() {
    const s = (performance.now() - t0) / 1000;
    const speed = cfg.speed != null ? cfg.speed : cfg.accelAt == null ? 50 : (s < cfg.accelAt ? 0 : Math.min(130, Math.floor((s - cfg.accelAt) * 14)));
    return { rpm: 2500 + 1200 * Math.sin(s * 0.8), map: 161 + 50 * Math.sin(s * 0.8), thr: 45 + 35 * Math.sin(s * 0.8),
      speed, water: cfg.water, iat: 35, load: 55, baro: 101, oil: cfg.oil };
  }
  function pid(p) {
    const c = car();
    switch (p) {
      case '00': return bitmap(0);
      case '20': return bitmap(0x20);
      case '40': return bitmap(0x40);
      case '60': return bitmap(0x60);
      case '42': return [0x37, 0x14];
      case '62': return [0x91];
      case '01': return sim.cleared ? [0x00, 0x07, 0x65, 0x00] : [0x83, 0x07, 0x65, 0x21];
      case '04': return [Math.round(c.load * 255 / 100)];
      case '05': return [c.water + 40];
      case '0B': return [Math.round(c.map)];
      case '0C': { const v = Math.round(c.rpm * 4); return [v >> 8, v & 255]; }
      case '0D': return [c.speed];
      case '0F': return [c.iat + 40];
      case '11': return [Math.round(c.thr * 255 / 100)];
      case '1F': return [0x02, 0x58];
      case '21': return [0x00, 0x2A];
      case '31': return [0x04, 0xD2];
      case '33': return [c.baro];
    }
    return null;
  }
  function engine(req) {
    const c = car(), now = performance.now(), extOn = now - sim.ext < 5000, svc = req.slice(0, 2);
    if (svc === '01') {
      if (cfg.obdBlockedInExt && extOn) return [0x7F, 0x01, 0x7F];
      let ps = req.slice(2).match(/../g) || [];
      if (!cfg.multi) ps = ps.slice(0, 1);
      const out = [0x41];
      for (const p of ps) { const d = pid(p); if (d && (SUP.includes(p) || p === '00')) out.push(parseInt(p, 16), ...d); }
      return out.length > 1 ? out : null;
    }
    if (svc === '22') {
      const ids = req.slice(2).match(/.{4}/g) || [], oil = Math.round((c.oil + 273.1) * 10), map = Math.round(c.map * 10);
      const D = {
        '202F': c.oil != null && (!cfg.oilExtOnly || extOn) ? [oil >> 8, oil & 255] : null,
        '2030': [1, 2, 3, 4, 5, 6, 7, 8, 9, 10],   // réponse longue (plusieurs trames) au milieu de la recherche d'huile
        'F187': txt('8W0907115T '), 'F189': txt('0003'), 'F197': txt('R4 2.0l TFSI '), 'F190': txt(VIN),
        '39C0': [map >> 8, map & 255], '39C1': cfg.target ? [(map + 100) >> 8, (map + 100) & 255] : null,
        '200A': [0, 0], '200B': [0xFF, 0x9C], '200C': [0xFE, 0xD4], '200D': [0, 0], '2004': [0x03, 0xE8], '39A2': [0x1F, 0x40], ...cfg.did,
      };
      if (ids.length > 1 && !cfg.multi22) return [0x7F, 0x22, 0x13];
      if (cfg.strict22 && ids.some(i => !D[i])) return [0x7F, 0x22, 0x31];
      const out = [0x62];
      for (const i of ids) if (D[i]) out.push(parseInt(i.slice(0, 2), 16), parseInt(i.slice(2), 16), ...D[i]);
      return out.length > 1 ? out : [0x7F, 0x22, 0x31];
    }
    if (req === '1003') { sim.ext = now; return [0x50, 0x03, 0x00, 0x32, 0x01, 0xF4]; }
    if (req === '1001') { sim.ext = -1e9; return [0x50, 0x01, 0x00, 0x32, 0x01, 0xF4]; }
    if (req === '03') return sim.cleared ? [0x43, 0x00] : [0x43, 0x03, 0x01, 0x71, 0x03, 0x00, 0x03, 0x02];   // P0171 P0300 P0302
    if (req === '07') return sim.cleared ? [0x47, 0x00] : [0x47, 0x01, 0x22, 0x99];                           // P2299
    if (req === '0A') return [0x4A, 0x00];
    if (req === '04') { sim.cleared = true; return [0x44]; }
    if (req === '0902') return [0x49, 0x02, 0x01, ...txt(VIN)];
    if (req.startsWith('1902')) return sim.cleared ? [0x59, 0x02, 0xFF] : [0x59, 0x02, 0xFF, 0x03, 0x01, 0x00, 0x09];   // P0301 00
    return [0x7F, parseInt(svc, 16), 0x11];
  }
  function gearbox(req) {   // boîte de vitesses : répond aussi aux requêtes OBD « à tous » (7DF)
    if (req === '0100') return [0x41, 0x00, 0x98, 0x18, 0x80, 0x01];
    if (req === '03') return sim.cleared ? [0x43, 0x00] : [0x43, 0x01, 0x07, 0x00];   // P0700
    if (req === '07') return [0x47, 0x00];
    if (req === '0A') return [0x4A, 0x00];
    if (req === '04') return [0x44];
    return null;
  }
  const dtc = (s, ftb, st) => [({ P: 0, C: 1, B: 2, U: 3 }[s[0]] << 6) | (parseInt(s[1], 16) << 4) | parseInt(s[2], 16), parseInt(s.slice(3), 16), ftb, st];
  const MODULES = { '7E1': [], '713': dtc('C1006', 0x12, 0x08), '710': [...dtc('U1123', 0x00, 0x08), ...dtc('B1234', 0x13, 0x09), 0x02, 0x02, 0x67, 0x08, 0x02, 0x02, 0xF6, 0x08], '715': [], '714': [], '746': [] };
  function module(hdr, req) {
    const d = MODULES[hdr]; if (!d) return null;
    if (req.startsWith('1902')) return [0x59, 0x02, 0xFF, ...d];
    if (req === '22F197') return [0x62, 0xF1, 0x97, ...txt('MODULE_' + hdr + '  ')];
    if (req === '22F190') return [0x62, 0xF1, 0x90, ...txt(VIN)];
    return [0x7F, parseInt(req.slice(0, 2), 16), 0x11];
  }

  // ------------------------------------------------------------ L'adaptateur ELM327
  // Comportement d'après la documentation de l'ELM327 : écho et espaces au démarrage, en-têtes masqués, réponses de plusieurs
  // calculateurs mélangées, et ATFCSM1 refusé (« ? ») tant que ATFCSH et ATFCSD n'ont pas été donnés.
  function reset() { Object.assign(sim, { header: '7DF', auto: false, echo: true, spaces: true, headers: false, filter: null, fc: 0, fcsh: '', fcsd: '', st: 0x32, adapt: 1 }); }
  reset();
  const rid = h => (parseInt(h, 16) + (h.startsWith('7E') ? 8 : 0x6A)).toString(16).toUpperCase();   // adresse de réponse d'un calculateur
  function frames(b) {   // trames CAN : une seule jusqu'à 7 octets, sinon ISO-TP (10 LL…, 21…, 22…)
    if (b.length <= 7) return [[b.length, ...b]];
    const f = [[0x10 | b.length >> 8, b.length & 255, ...b.slice(0, 6)]];
    for (let i = 6, n = 1; i < b.length; i += 7, n++) { const p = b.slice(i, i + 7); while (p.length < 7) p.push(0xAA); f.push([0x20 | n & 15, ...p]); }
    return f;
  }
  function line(id, f) {
    const sp = sim.spaces ? ' ' : '', hex = a => a.map(H).join(sp);
    if (sim.headers) { const p = f.slice(); while (p.length < 8) p.push(0xAA); return id + sp + hex(p); }
    const t = f[0] >> 4;
    if (t === 0) return hex(f.slice(1));
    if (t === 1) return ((f[0] & 15) * 256 + f[1]).toString(16).toUpperCase().padStart(3, '0') + '\r0:' + sp + hex(f.slice(2));
    return (f[0] & 15).toString(16).toUpperCase() + ':' + sp + hex(f.slice(1));
  }
  function show(list, count) {   // les trames des calculateurs arrivent entremêlées ; « count » : nombre de trames attendues
    const q = [], out = [];
    for (const { id, b } of list) {
      if (sim.filter && sim.filter !== id) continue;
      const f = frames(b), ok = sim.fc ? sim.fcsh === sim.header && /^30/.test(sim.fcsd) : id.startsWith('7E');
      q.push({ id, f: ok ? f : f.slice(0, 1) });      // sans accusé de réception correct, le calculateur n'envoie pas la suite
    }
    while (q.some(x => x.f.length)) for (const x of q) if (x.f.length) out.push(line(x.id, x.f.shift()));
    return (count ? out.slice(0, count) : out).join('\r') || 'NO DATA';
  }
  function at(a) {
    if (a === 'Z') { reset(); return '\r' + cfg.elm; }
    if (a === 'I') return cfg.elm;
    if (a === '@1') return 'OBDII to RS232 Interpreter';
    if (a === 'RV') return (cfg.ignition ? 14.1 : 12.4).toFixed(1) + 'V';
    if (a === 'DPN') return 'A6';
    if (a.startsWith('SP')) { sim.auto = a === 'SP0'; sim.searched = false; return 'OK'; }
    if (/^SH[0-9A-F]{3}$/.test(a)) { sim.header = a.slice(2); return 'OK'; }
    if (/^E[01]$/.test(a)) { sim.echo = a === 'E1'; return 'OK'; }
    if (/^S[01]$/.test(a)) { sim.spaces = a === 'S1'; return 'OK'; }
    if (/^H[01]$/.test(a)) { sim.headers = a === 'H1'; return 'OK'; }
    if (/^CRA[0-9A-F]{3}$/.test(a)) { sim.filter = a.slice(3); return 'OK'; }
    if (a === 'AR' || a === 'CRA') { if (cfg.stickyFilter) return '?'; sim.filter = null; return 'OK'; }
    if (a.startsWith('FC') && !cfg.flow) return '?';
    if (/^FCSH[0-9A-F]{3}$/.test(a)) { sim.fcsh = a.slice(4); return 'OK'; }
    if (/^FCSD[0-9A-F]{2,10}$/.test(a)) { sim.fcsd = a.slice(4); return 'OK'; }
    if (a === 'FCSM1') { if (!sim.fcsh || !sim.fcsd) return '?'; sim.fc = 1; return 'OK'; }
    if (a === 'FCSM0') { sim.fc = 0; return 'OK'; }
    if (/^ST[0-9A-F]{2}$/.test(a)) sim.st = parseInt(a.slice(2), 16) || 0x32;
    if (/^AT[012]$/.test(a)) sim.adapt = +a[2];
    return /^(L[01]|AT[012]|ST[0-9A-F]{2})$/.test(a) ? 'OK' : '?';
  }
  function answer(c) {
    c = c.replace(/\s+/g, '').toUpperCase(); sim.cmds.push(c);
    const echo = sim.echo ? c + '\r' : '';
    if (c.startsWith('AT')) { if (cfg.real && c === 'ATZ') sim.slow = 700; return echo + at(c.slice(2)); }
    if (!/^[0-9A-F]+$/.test(c)) return echo + '?';
    let req = c, count = 0;
    if (req.length % 2) { if (!cfg.fastReply) return echo + '?'; count = parseInt(req.slice(-1), 16); req = req.slice(0, -1); }
    sim.slow = count ? 0 : cfg.wait;
    let pre = echo;
    if (sim.auto && !sim.searched) { pre += 'SEARCHING...\r'; sim.searched = cfg.ignition; }
    if (!cfg.ignition) return pre + (sim.auto ? 'UNABLE TO CONNECT' : 'NO DATA');
    const list = [], add = (id, b) => { if (b) list.push({ id, b }); };
    if (sim.header === '7DF') { add('7E8', engine(req)); add('7E9', gearbox(req)); }
    else if (sim.header === '7E0') add('7E8', engine(req));
    else add(rid(sim.header), module(sim.header, req));
    // Un vrai ELM327 attend la fin du délai ATST (× 4 ms) avant de dire NO DATA, ou de conclure qu'il n'y a plus rien à recevoir.
    if (cfg.real) sim.slow = !list.length ? sim.st * 4 : count ? 0 : sim.adapt ? 60 : sim.st * 4;
    return pre + show(list, count);
  }
  let inBuf = '';
  function onWrite(text) {
    inBuf += text;
    let k;
    while ((k = inBuf.indexOf('\r')) >= 0) {
      const c = inBuf.slice(0, k); inBuf = inBuf.slice(k + 1);
      if (c.trim()) { sim.slow = 0; reply(answer(c) + '\r\r>'); }
    }
  }
  // Les réponses partent dans l'ordre. sim.stall = N : la prochaine est retenue N ms de plus (liaison ralentie) ;
  // les suivantes arrivent alors une par une, ou d'un seul coup si sim.burst.
  const queue = []; let sending = false, last = 0;
  async function reply(text) {
    queue.push({ text, at: performance.now() + cfg.latency + (sim.slow || 0) + sim.stall }); sim.stall = 0;
    if (sending) return; sending = true;
    while (queue.length) {
      const { text, at } = queue.shift(), w = Math.max(at, sim.burst ? 0 : last + cfg.latency) - performance.now();
      if (w > 0) await new Promise(r => setTimeout(r, w));
      await sim.send(text); last = performance.now();
    }
    sending = false;
  }
  // Redémarrage inattendu de l'adaptateur (chute de tension au démarrage du moteur) : message d'accueil et réglages perdus.
  sim.reboot = () => { queue.length = 0; reset(); reply('\r\r' + cfg.elm + '\r\r>'); };

  // ------------------------------------------------------------ Liaisons
  if (cfg.transport === 'ble') {
    const notifyL = [], discL = [];
    sim.send = async text => {
      const bytes = new TextEncoder().encode(text);
      for (let i = 0; i < bytes.length && sim.gattUp; i += cfg.mtu) {
        if (i) await new Promise(r => setTimeout(r, 2));
        const chunk = bytes.slice(i, i + cfg.mtu);
        if (sim.gattUp) notifyL.forEach(f => f({ target: { value: new DataView(chunk.buffer) } }));
      }
    };
    const notifyChar = { uuid: '0000fff1-0000-1000-8000-00805f9b34fb', properties: { notify: true },
      addEventListener: (t, f) => { if (!notifyL.includes(f)) notifyL.push(f); }, startNotifications: async () => {} };
    const writeChar = { uuid: '0000fff2-0000-1000-8000-00805f9b34fb', properties: { writeWithoutResponse: true },
      writeValueWithoutResponse: async d => { if (!sim.gattUp) throw new Error('GATT Server is disconnected.');
        if (sim.failWrites > 0) { sim.failWrites--; throw new Error('GATT operation failed for unknown reason.'); }   // envoi raté, sans déconnexion
        onWrite(new TextDecoder().decode(d)); } };
    const service = { uuid: '0000fff0-0000-1000-8000-00805f9b34fb', getCharacteristics: async () => [notifyChar, writeChar] };
    const server = { getPrimaryServices: async () => [service],
      getPrimaryService: async u => { if (u === service.uuid) return service; throw new Error('NotFoundError'); } };
    const device = { name: 'OBD BLE', id: 'sim',
      gatt: {
        get connected() { return sim.gattUp; },
        connect: async () => {
          if (sim.hang > 0) { sim.hang--; return new Promise(() => {}); }
          await new Promise(r => setTimeout(r, 60));
          if (performance.now() < sim.refuseUntil) throw new Error('NetworkError: Connection failed for unknown reason.');
          sim.gattUp = true; return server;
        },
        disconnect() { if (sim.gattUp) { sim.gattUp = false; sim.failWrites = 0; if (!sim.silentDrop) setTimeout(() => discL.forEach(f => f()), 5); } },
      },
      addEventListener: (t, f) => { if (t === 'gattserverdisconnected') discL.push(f); } };
    const bt = { requestDevice: async () => { sim.msgs.push('liste'); return device; } };
    if (cfg.known) bt.getDevices = async () => [device];
    if (cfg.bluefy) bt.setScreenDimEnabled = async v => { sim.dim = v; };
    Object.defineProperty(navigator, 'bluetooth', { configurable: true, value: bt });
    // Coupure (adaptateur débranché / hors de portée) : reconnexion refusée pendant « ms ».
    sim.drop = ms => { sim.refuseUntil = performance.now() + ms; if (sim.gattUp) { sim.gattUp = false; discL.forEach(f => f()); } };
  }
  if (cfg.transport === 'android') {
    sim.send = async text => { if (sim.andUp) window.MFD.rx(text); };
    const up = () => { sim.andUp = true; window.MFD.linkUp('OBD BLE'); };
    window.MFDAndroid = { postMessage(m) {
      if (!m.startsWith('tx:')) sim.msgs.push(m);
      if (m === 'ready') { if (cfg.androidAuto) setTimeout(() => { window.MFD.connecting(); setTimeout(up, 200); }, 50); }
      else if (m === 'connect') {
        window.MFD.scan(true);
        setTimeout(() => {
          if (!cfg.found) return window.MFD.scan(false, 'Aucun adaptateur OBD trouvé.\n\n• Contact mis ?');
          window.MFD.scan(false); window.MFD.connecting(); setTimeout(up, 100);
        }, 400);
      }
      else if (m === 'disconnect') sim.andUp = false;
      else if (m === 'reconnect') { sim.andUp = false; setTimeout(up, 500); }
      else if (m.startsWith('tx:')) { if (sim.andUp) onWrite(m.slice(3)); }
    } };
    sim.drop = ms => { sim.andUp = false; window.MFD.linkDown('Adaptateur hors de portée : reconnexion automatique…'); setTimeout(up, ms); };
  }
  if (cfg.transport === 'flux') { sim.input = onWrite; sim.send = async text => sim.out(text); }
  if (cfg.transport === 'ios') {
    window.webkit = { messageHandlers: { mfd: { postMessage(m) {
      sim.msgs.push(m);
      if (m.startsWith('ecoute:vue:')) sim.vue = +m.slice(11);
      if (m === 'ecoute:jouer') setTimeout(() => window.MFD.carPlaying(true, sim.vue), 20);        // l'app joue le son muet de « À l'écoute »
    } } } };
  }
  if (window.speechSynthesis) window.speechSynthesis.speak = u => { if (u.volume > 0) sim.said.push(u.text); };   // annonces vocales
})();
