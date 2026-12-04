// Simulateur d'adaptateur ELM327 branché sur une Audi A4 B9 (calculateur moteur Simos 18), pour les tests.
// Injecté dans la page avant son chargement. Réglages : window.__SIM_CFG (voir « cfg » ci-dessous).
// Il imite aussi les liaisons : Bluetooth du navigateur (Bluefy / Chrome), app Android (MFDAndroid), app iPhone.
(() => {
  const cfg = Object.assign({
    transport: 'ble',      // 'ble' | 'android' | 'ios'
    multi: true,           // le calculateur accepte plusieurs PID par requête
    fastReply: true,       // l'adaptateur accepte le suffixe « 1 » (réponse immédiate)
    ignition: true,        // contact mis
    oilExtOnly: true,      // température d'huile 202F seulement en session étendue (10 03)
    obdBlockedInExt: false,// le calculateur refuse le mode 01 en session étendue
    target: true,          // boost demandé (22 39C1) disponible
    water: 90,             // température d'eau (°C)
    accelAt: null,         // secondes : 0 km/h jusque-là, puis +14 km/h par seconde (0-100 en 7,14 s)
    latency: 12,           // délai de réponse (ms)
    mtu: 20,               // taille des paquets Bluetooth
    androidAuto: false,    // app Android : reconnexion automatique au lancement
    elm: 'ELM327 v1.5',
  }, window.__SIM_CFG || {});
  const t0 = performance.now();
  const sim = window.__sim = { cfg, cmds: [], msgs: [], header: '7DF', auto: false, searched: false, ext: -1e9, cleared: false,
    gattUp: false, refuseUntil: 0, andUp: false };
  const H = n => n.toString(16).toUpperCase().padStart(2, '0');

  // ------------------------------------------------------------ La voiture
  const SUP = ['01', '04', '05', '0B', '0C', '0D', '0F', '11', '1F', '20', '21', '31', '33'];
  function bitmap(base) {
    const b = [0, 0, 0, 0];
    for (const p of SUP) { const n = parseInt(p, 16) - base - 1; if (n >= 0 && n < 32) b[n >> 3] |= 0x80 >> (n & 7); }
    return b;
  }
  function car() {
    const s = (performance.now() - t0) / 1000;
    const speed = cfg.accelAt == null ? 50 : (s < cfg.accelAt ? 0 : Math.min(130, Math.floor((s - cfg.accelAt) * 14)));
    return { rpm: 2500 + 1200 * Math.sin(s * 0.8), map: 161 + 50 * Math.sin(s * 0.8), thr: 45 + 35 * Math.sin(s * 0.8),
      speed, water: cfg.water, iat: 35, load: 55, baro: 101, oil: 92 };
  }
  function pid(p) {
    const c = car();
    switch (p) {
      case '00': return bitmap(0);
      case '20': return bitmap(0x20);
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
      const did = req.slice(2, 6), oil = Math.round((c.oil + 273.1) * 10), map = Math.round(c.map * 10);
      const D = {
        '202F': (!cfg.oilExtOnly || extOn) ? [oil >> 8, oil & 255] : null,
        '39C0': [map >> 8, map & 255], '39C1': cfg.target ? [(map + 100) >> 8, (map + 100) & 255] : null,
        '200A': [0, 0], '200B': [0xFF, 0x9C], '200C': [0xFE, 0xD4], '200D': [0, 0], '2004': [0x03, 0xE8], '39A2': [0x1F, 0x40],
      };
      const d = D[did];
      return d ? [0x62, parseInt(did.slice(0, 2), 16), parseInt(did.slice(2), 16), ...d] : [0x7F, 0x22, 0x31];
    }
    if (req === '1003') { sim.ext = now; return [0x50, 0x03, 0x00, 0x32, 0x01, 0xF4]; }
    if (req === '1001') { sim.ext = -1e9; return [0x50, 0x01, 0x00, 0x32, 0x01, 0xF4]; }
    if (req === '03') return sim.cleared ? [0x43, 0x00] : [0x43, 0x03, 0x01, 0x71, 0x03, 0x00, 0x03, 0x02];   // P0171 P0300 P0302
    if (req === '07') return sim.cleared ? [0x47, 0x00] : [0x47, 0x01, 0x22, 0x99];                           // P2299
    if (req === '0A') return [0x4A, 0x00];
    if (req === '04') { sim.cleared = true; return [0x44]; }
    if (req === '0902') return [0x49, 0x02, 0x01, ...[...'WAUZZZF40KA012345'].map(ch => ch.charCodeAt(0))];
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
  const MODULES = { '7E1': [], '713': dtc('C1006', 0x12, 0x08), '710': [...dtc('U1123', 0x00, 0x08), ...dtc('B1234', 0x13, 0x09)], '715': [], '714': [], '746': [] };
  function module(hdr, req) {
    const d = MODULES[hdr]; if (!d) return null;
    return req.startsWith('1902') ? [0x59, 0x02, 0xFF, ...d] : [0x7F, parseInt(req.slice(0, 2), 16), 0x11];
  }

  // ------------------------------------------------------------ L'adaptateur ELM327
  function format(b) {   // messages longs : trames ISO-TP comme l'affiche un ELM327 (en-têtes masqués)
    const hex = b.map(H);
    if (b.length <= 7) return hex.join(' ');
    const lines = [b.length.toString(16).toUpperCase().padStart(3, '0'), '0: ' + hex.slice(0, 6).join(' ')];
    for (let i = 6, n = 1; i < b.length; i += 7, n++) {
      const part = hex.slice(i, i + 7); while (part.length < 7) part.push('00');
      lines.push((n % 16).toString(16).toUpperCase() + ': ' + part.join(' '));
    }
    return lines.join('\r');
  }
  function answer(c) {
    c = c.replace(/\s+/g, '').toUpperCase(); sim.cmds.push(c);
    if (c.startsWith('AT')) {
      const a = c.slice(2);
      if (a === 'Z') { sim.header = '7DF'; sim.auto = false; return '\r' + cfg.elm; }
      if (a === 'I') return cfg.elm;
      if (a === '@1') return 'OBDII to RS232 Interpreter';
      if (a === 'RV') return (cfg.ignition ? 14.1 : 12.4).toFixed(1) + 'V';
      if (a === 'DPN') return 'A6';
      if (a.startsWith('SH')) { sim.header = a.slice(2); return 'OK'; }
      if (a.startsWith('SP')) { sim.auto = a === 'SP0'; sim.searched = false; return 'OK'; }
      if (/^(E[01]|L[01]|S[01]|H[01]|AT[012]|ST[0-9A-F]{2}|CRA[0-9A-F]*|AR|FCSH[0-9A-F]+|FCSD[0-9A-F]+|FCSM[01]|D|WS)$/.test(a)) return 'OK';
      return '?';
    }
    if (!/^[0-9A-F]+$/.test(c)) return '?';
    let req = c;
    if (req.length % 2) { if (!cfg.fastReply) return '?'; req = req.slice(0, -1); }
    let pre = '';
    if (sim.auto && !sim.searched) { pre = 'SEARCHING...\r'; sim.searched = cfg.ignition; }
    if (!cfg.ignition) return pre + (sim.auto ? 'UNABLE TO CONNECT' : 'NO DATA');
    const out = [];
    if (sim.header === '7DF') { const e = engine(req), g = gearbox(req); if (e) out.push(e); if (g) out.push(g); }
    else if (sim.header === '7E0') { const e = engine(req); if (e) out.push(e); }
    else { const m = module(sim.header, req); if (m) out.push(m); }
    return pre + (out.length ? out.map(format).join('\r') : 'NO DATA');
  }
  let inBuf = '';
  function onWrite(text) {
    inBuf += text;
    let k;
    while ((k = inBuf.indexOf('\r')) >= 0) {
      const c = inBuf.slice(0, k); inBuf = inBuf.slice(k + 1);
      if (c.trim()) sim.reply(answer(c) + '\r\r>');
    }
  }

  // ------------------------------------------------------------ Liaisons
  if (cfg.transport === 'ble') {
    const notifyL = [], discL = [];
    sim.reply = text => {
      const bytes = new TextEncoder().encode(text); let i = 0;
      const step = () => {
        if (!sim.gattUp) return;
        const chunk = bytes.slice(i, i + cfg.mtu); i += cfg.mtu;
        notifyL.forEach(f => f({ target: { value: new DataView(chunk.buffer) } }));
        if (i < bytes.length) setTimeout(step, 2);
      };
      setTimeout(step, cfg.latency);
    };
    const notifyChar = { uuid: '0000fff1-0000-1000-8000-00805f9b34fb', properties: { notify: true },
      addEventListener: (t, f) => { if (!notifyL.includes(f)) notifyL.push(f); }, startNotifications: async () => {} };
    const writeChar = { uuid: '0000fff2-0000-1000-8000-00805f9b34fb', properties: { writeWithoutResponse: true },
      writeValueWithoutResponse: async d => { if (!sim.gattUp) throw new Error('GATT Server is disconnected.'); onWrite(new TextDecoder().decode(d)); } };
    const service = { uuid: '0000fff0-0000-1000-8000-00805f9b34fb', getCharacteristics: async () => [notifyChar, writeChar] };
    const server = { getPrimaryServices: async () => [service],
      getPrimaryService: async u => { if (u === service.uuid) return service; throw new Error('NotFoundError'); } };
    const device = { name: 'OBD BLE', id: 'sim',
      gatt: {
        get connected() { return sim.gattUp; },
        connect: async () => {
          await new Promise(r => setTimeout(r, 60));
          if (performance.now() < sim.refuseUntil) throw new Error('NetworkError: Connection failed for unknown reason.');
          sim.gattUp = true; return server;
        },
        disconnect() { if (sim.gattUp) { sim.gattUp = false; setTimeout(() => discL.forEach(f => f()), 5); } },
      },
      addEventListener: (t, f) => { if (t === 'gattserverdisconnected') discL.push(f); } };
    Object.defineProperty(navigator, 'bluetooth', { configurable: true, value: { requestDevice: async () => device } });
    // Coupure (adaptateur débranché / hors de portée) : reconnexion refusée pendant « ms ».
    sim.drop = ms => { sim.refuseUntil = performance.now() + ms; if (sim.gattUp) { sim.gattUp = false; discL.forEach(f => f()); } };
  }
  if (cfg.transport === 'android') {
    sim.reply = text => setTimeout(() => { if (sim.andUp) window.MFD.rx(text); }, cfg.latency);
    const up = () => { sim.andUp = true; window.MFD.linkUp('OBD BLE'); };
    window.MFDAndroid = { postMessage(m) {
      sim.msgs.push(m.startsWith('tx:') ? 'tx' : m);
      if (m === 'ready') { if (cfg.androidAuto) setTimeout(() => { window.MFD.connecting(); setTimeout(up, 200); }, 50); }
      else if (m === 'connect') setTimeout(up, 200);
      else if (m === 'disconnect') sim.andUp = false;
      else if (m === 'reconnect') { sim.andUp = false; setTimeout(up, 500); }
      else if (m.startsWith('tx:')) { if (sim.andUp) onWrite(m.slice(3)); }
    } };
    sim.drop = ms => { sim.andUp = false; window.MFD.linkDown('Adaptateur hors de portée : reconnexion automatique…'); setTimeout(up, ms); };
  }
  if (cfg.transport === 'ios') {
    window.webkit = { messageHandlers: { mfd: { postMessage(m) { sim.msgs.push(m); } } } };
  }
})();
