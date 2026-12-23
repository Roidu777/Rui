// Faux adaptateur OBD Wi-Fi (celui de ../tests/simulateur.js) sur le port 35000 : l'app y accède en 192.168.0.10, comme à un vrai.
const fs = require('fs'), net = require('net'), path = require('path'), vm = require('vm');
const box = { __SIM_CFG: { transport: 'flux', latency: 15 } };
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '..', 'tests', 'simulateur.js'), 'utf8'), { window: box, performance, setTimeout, console });
const elm = box.__sim, socks = new Set();
elm.out = t => socks.forEach(s => s.write(t, 'latin1'));
net.createServer(s => { socks.add(s); s.setNoDelay(true); s.on('data', d => elm.input(d.toString('latin1'))); s.on('error', () => {}); s.on('close', () => socks.delete(s)); })
  .listen(35000, '0.0.0.0');
