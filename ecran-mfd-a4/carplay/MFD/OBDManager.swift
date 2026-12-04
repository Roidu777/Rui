import CoreBluetooth
import Foundation
import Network

/// Lit les données moteur via un adaptateur ELM327, en Bluetooth LE ou en Wi-Fi, et les décode.
/// Même déroulé que la page index.html : lecture groupée, attente du contact, huile Audi, boost demandé, tension.
/// - Bluetooth LE (4.0) : la plupart des adaptateurs « BLE » (OBD BLE, Vgate iCar Pro BLE, OBDLink CX, Veepeak BLE+…).
///   Fonctionne aussi avec CarPlay sans fil.
/// - Wi-Fi : la plupart des ELM327 Wi-Fi (192.168.0.10:35000). L'iPhone doit rejoindre le Wi-Fi de l'adaptateur,
///   donc CarPlay doit être branché par câble.
/// Les adaptateurs en Bluetooth « classique » (sans BLE) ne marchent pas avec un iPhone : Apple ne le permet pas.
/// Tout se passe sur le fil principal (CoreBluetooth et Network y rendent la main).
final class OBDManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = OBDManager()

    /// idle : aucun adaptateur choisi · connecting : connexion en cours · wait : adaptateur connecté mais voiture muette
    /// (contact coupé) · live : données en direct · lost : adaptateur perdu (reconnexion automatique).
    enum State: String { case idle, connecting, wait, live, lost }

    /// Clés identiques à l'objet S de index.html.
    static let keys = ["boost", "rpm", "speed", "load", "water", "thr", "iat", "oil", "target", "volt"]
    /// Dernières valeurs lues. Vidées dès qu'elles ne sont plus fiables (jamais de valeurs inventées).
    private(set) var values: [String: Double] = [:]
    private var stamp: [String: Date] = [:]
    private(set) var state: State = .idle
    var isLive: Bool { state == .live }

    var onLog: ((String) -> Void)? { didSet { pendingLogs.forEach { onLog?($0) }; pendingLogs = [] } }
    /// Appelé après la recherche avec la liste des adaptateurs trouvés (l'écran du téléphone affiche un choix).
    var onDevicesFound: (([CBPeripheral]) -> Void)?

    // MARK: Liaison
    private var central: CBCentralManager!
    private var found: [CBPeripheral] = []
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var candidates: [(rank: Int, n: CBCharacteristic, w: CBCharacteristic)] = []
    private var servicesLeft = 0
    private var notifyReady = false
    private var scanRequested = false
    private var userStop = true
    private var tcp: NWConnection?
    private var wifiRetry: DispatchWorkItem?
    private let lastKey = "obd.dernierAdaptateur"
    private let wifiKey = "obd.wifi"
    private let oilKey = "obd.huile"

    // MARK: Dialogue ELM327 : une commande à la fois, réponse terminée par « > »
    private var gen = 0                       // change à chaque session : les réponses d'une ancienne session sont ignorées
    private var buffer = ""
    private var pending: ((String) -> Void)?
    private var timeoutWork: DispatchWorkItem?
    private var late = false
    private var timeouts = 0
    private var pendingLogs: [String] = []

    // MARK: Lecture
    private enum Item { case pids([String]), oil, target }
    private struct Oil { var did: String; var ext: Bool; var alt: Bool }
    private var sup: Set<String>?             // PID fournis par le calculateur moteur (nil = inconnu)
    private var multi = false                 // plusieurs PID par requête (bien plus fluide)
    private var fastReply = true              // suffixe « 1 » : l'ELM327 répond dès la 1re réponse
    private var baro = 101.0                  // pression atmosphérique (kPa)
    private var fastPlan: [[String]] = []
    private var slowPlan: [Item] = []
    private var slowIndex = 0
    private var planned = false
    private var emptyCycles = 0
    private var lastVolt = Date.distantPast, lastBaro = Date.distantPast, lastExt = Date.distantPast
    // Température d'huile Audi (« mode 22 », dixièmes de kelvin) : 202F = Simos 18 (EA888 / DMSA), 11BE = autres.
    private let oilKnown = ["202F", "11BE"]
    private var oil: Oil?
    private var target = false                // boost demandé (Simos 18 : 39C1) disponible
    private var waitStart = Date(), waitLastTry = Date(), waitVmin: Double?

    private static let plen: [String: Int] = ["00": 4, "20": 4, "40": 4, "01": 4, "04": 1, "05": 1, "0B": 1, "0C": 2,
                                              "0D": 1, "0F": 1, "11": 1, "1F": 2, "21": 2, "31": 2, "33": 1]
    /// Services « liaison série » des ELM327 Bluetooth LE, par ordre de préférence.
    private static let preferred = ["FFF0", "FFE0", "18F0", "AE00", "FFB0", "FEE7", "FFE5",
                                    "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2",    // Vgate / vLinker
                                    "49535343-FE7D-4AE5-8FA9-9FAFD205E455",    // puce Microchip
                                    "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"].map { CBUUID(string: $0) }   // Nordic UART

    private override init() {
        super.init()
        if let s = UserDefaults.standard.string(forKey: oilKey) {
            let p = s.split(separator: "|").map(String.init)
            if p.count == 3 { oil = Oil(did: p[0], ext: p[1] == "1", alt: p[2] == "1") }
        }
        central = CBCentralManager(delegate: self, queue: .main)
        if UserDefaults.standard.bool(forKey: wifiKey) {     // adaptateur Wi-Fi mémorisé : pas besoin d'attendre le Bluetooth
            DispatchQueue.main.async {
                guard self.tcp == nil, self.peripheral == nil else { return }
                self.userStop = false
                self.setState(.connecting)
                self.openWifi("192.168.0.10")
            }
        }
    }

    // MARK: - API

    func startScan() {
        scanRequested = true
        guard central.state == .poweredOn else { log("Bluetooth pas encore prêt…"); return }
        found = []
        log("Recherche d'adaptateurs OBD Bluetooth (5 s)… Contact mis ?")
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            self.central.stopScan()
            self.scanRequested = false
            let likely = self.found.filter { Self.looksLikeOBD($0.name) }
            let list = likely.isEmpty ? self.found : likely
            if list.isEmpty {
                self.log("Aucun adaptateur Bluetooth LE trouvé. Contact mis ? Si le vôtre est en Wi-Fi, utilisez le bouton Wi-Fi.")
            }
            self.onDevicesFound?(list)
        }
    }

    func connect(_ p: CBPeripheral) {
        disconnect(forget: false)
        userStop = false
        UserDefaults.standard.set(p.identifier.uuidString, forKey: lastKey)
        UserDefaults.standard.removeObject(forKey: wifiKey)
        log("Connexion à \(p.name ?? "l'adaptateur")…")
        setState(.connecting)
        openBLE(p)
    }

    /// Adaptateur Wi-Fi : rejoignez d'abord son réseau dans Réglages → Wi-Fi.
    func connectWiFi() {
        disconnect(forget: false)
        userStop = false
        UserDefaults.standard.set(true, forKey: wifiKey)
        UserDefaults.standard.removeObject(forKey: lastKey)
        log("Connexion à l'adaptateur Wi-Fi… (l'iPhone doit être sur le Wi-Fi de l'adaptateur)")
        setState(.connecting)
        openWifi("192.168.0.10")
    }

    /// forget = true : on oublie aussi l'adaptateur mémorisé (plus de reconnexion automatique).
    func disconnect(forget: Bool) {
        userStop = true
        if forget {
            UserDefaults.standard.removeObject(forKey: lastKey)
            UserDefaults.standard.removeObject(forKey: wifiKey)
        }
        newGen()
        wifiRetry?.cancel(); wifiRetry = nil
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil; writeChar = nil
        closeTCP()
        setState(.idle)
    }

    /// Valeurs à afficher : null si absente ou trop ancienne (la page affiche alors « -- »).
    func snapshot() -> [String: Any] {
        let now = Date()
        var out: [String: Any] = [:]
        for k in Self.keys {
            if let v = values[k], let t = stamp[k], now.timeIntervalSince(t) < 8 { out[k] = v } else { out[k] = NSNull() }
        }
        return out
    }

    // MARK: - Bluetooth LE

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            if scanRequested { startScan(); return }
            if peripheral == nil, tcp == nil { autoConnect() }
        case .unauthorized:
            log("Autorisez le Bluetooth pour MFD dans Réglages iOS → MFD.")
        case .poweredOff:
            log("Le Bluetooth de l'iPhone est désactivé.")
        default: break
        }
    }

    /// Au lancement : reconnexion au dernier adaptateur Bluetooth utilisé.
    private func autoConnect() {
        guard !UserDefaults.standard.bool(forKey: wifiKey),
              let s = UserDefaults.standard.string(forKey: lastKey), let id = UUID(uuidString: s),
              let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        userStop = false
        log("Reconnexion à \(p.name ?? "l'adaptateur")…")
        setState(.connecting)
        openBLE(p)
    }

    private func openBLE(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        writeChar = nil; notifyReady = false
        central.connect(p, options: nil)      // pas de délai limite : iOS attend que l'adaptateur soit là
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard p.name != nil, !found.contains(where: { $0.identifier == p.identifier }) else { return }
        found.append(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard p === peripheral else { return }
        log("Connecté à \(p.name ?? "l'adaptateur"), préparation…")
        setState(.connecting)
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        log("Échec de connexion : \(error?.localizedDescription ?? "?")")
        retryLater(p, delay: 2)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        retryLater(p, delay: 0)
    }

    /// Adaptateur éteint (contact coupé, adaptateur qui se met en veille) ou hors de portée :
    /// iOS garde la demande de connexion en attente et se reconnecte dès qu'il revient.
    private func retryLater(_ p: CBPeripheral, delay: Double) {
        newGen()
        writeChar = nil; notifyReady = false
        guard !userStop else { peripheral = nil; setState(.idle); return }
        if state != .lost { log("Adaptateur perdu : reconnexion automatique dès qu'il revient.") }
        setState(.lost)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard !self.userStop, self.peripheral === p, self.state == .lost else { return }
            self.central.connect(p, options: nil)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard p === peripheral else { return }
        let services = p.services ?? []
        candidates = []
        servicesLeft = services.count
        if services.isEmpty {
            if error != nil { log("Services Bluetooth illisibles, nouvel essai…"); central.cancelPeripheralConnection(p) }
            else { log("Aucun service Bluetooth sur cet appareil : choisissez-en un autre."); disconnect(forget: true) }
            return
        }
        services.forEach { p.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard p === peripheral else { return }
        let chars = service.characteristics ?? []
        if let n = chars.first(where: { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }),
           let w = chars.first(where: { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }) {
            candidates.append((rank: Self.preferred.firstIndex(of: service.uuid) ?? 99, n: n, w: w))
        }
        servicesLeft -= 1
        guard servicesLeft == 0 else { return }
        guard let best = candidates.min(by: { $0.rank < $1.rank }) else {
            log("Cet appareil ne ressemble pas à un adaptateur ELM327 : choisissez-en un autre.")
            disconnect(forget: true)
            return
        }
        writeChar = best.w
        p.setNotifyValue(true, for: best.n)
        // Au cas où la confirmation des notifications n'arrive pas.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if p === self.peripheral, self.writeChar != nil, !self.notifyReady { self.notifyReady = true; self.startSession() }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p === peripheral, writeChar != nil, !notifyReady else { return }
        if let error { log("Notifications Bluetooth : \(error.localizedDescription)") }
        notifyReady = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            if p === self.peripheral { self.startSession() }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === peripheral, let d = c.value else { return }
        received(String(decoding: d, as: UTF8.self))
    }

    // MARK: - Wi-Fi

    private func openWifi(_ host: String) {
        wifiRetry?.cancel(); wifiRetry = nil
        closeTCP()
        let opts = NWProtocolTCP.Options()
        opts.connectionTimeout = 5
        opts.noDelay = true
        let params = NWParameters(tls: nil, tcp: opts)
        params.requiredInterfaceType = .wifi      // même si ce Wi-Fi n'a pas Internet
        let c = NWConnection(host: NWEndpoint.Host(host), port: 35000, using: params)
        tcp = c
        c.stateUpdateHandler = { st in
            guard c === self.tcp else { return }
            switch st {
            case .ready:
                self.log("Wi-Fi connecté (\(host)).")
                self.receiveTCP(c)
                self.startSession()
            case .waiting(let e):
                if host == "192.168.0.10" { self.openWifi("192.168.1.10"); return }   // autre adresse courante
                if self.state != .lost { self.log("Adaptateur Wi-Fi injoignable (\(e.localizedDescription)). L'iPhone est-il sur son Wi-Fi ?") }
                self.lostWifi()
            case .failed(let e):
                if self.state != .lost { self.log("Échec Wi-Fi : \(e.localizedDescription)") }
                self.lostWifi()
            default: break
            }
        }
        c.start(queue: .main)
    }

    private func receiveTCP(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, done, err in
            guard c === self.tcp else { return }
            if let data, !data.isEmpty { self.received(String(decoding: data, as: UTF8.self)) }
            if done || err != nil {
                self.log("Liaison Wi-Fi coupée.")
                self.lostWifi()
                return
            }
            self.receiveTCP(c)
        }
    }

    /// Wi-Fi perdu (contact coupé, iPhone sorti du Wi-Fi de l'adaptateur) : nouvel essai toutes les 5 s.
    private func lostWifi() {
        newGen()
        closeTCP()
        guard !userStop else { setState(.idle); return }
        setState(.lost)
        let w = DispatchWorkItem { if !self.userStop && self.tcp == nil { self.openWifi("192.168.0.10") } }
        wifiRetry = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }

    private func closeTCP() {
        tcp?.stateUpdateHandler = nil
        tcp?.cancel()
        tcp = nil
    }

    // MARK: - Dialogue ELM327

    private func newGen() {
        gen += 1
        timeoutWork?.cancel(); timeoutWork = nil
        pending = nil; buffer = ""; late = false; timeouts = 0
    }

    /// Envoie une commande ; `done` reçoit la réponse brute (même incomplète si le délai est dépassé).
    /// Rien n'est rappelé si la session a changé entre-temps ou si la liaison est fermée : la suite s'arrête là.
    private func send(_ cmd: String, _ timeout: Double = 1.5, retry: Bool = true, _ done: @escaping (String) -> Void) {
        let my = gen
        let data = Data((cmd + "\r").utf8)
        let write: () -> Void
        if let t = tcp {
            write = { t.send(content: data, completion: .contentProcessed { _ in }) }
        } else if let p = peripheral, let w = writeChar {
            let type: CBCharacteristicWriteType = w.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            write = { p.writeValue(data, for: w, type: type) }
        } else if let tw = testWrite {
            write = { tw(cmd + "\r") }
        } else { return }
        buffer = ""
        late = false
        pending = { r in
            guard my == self.gen else { return }
            if retry && r.contains("STOPPED") { self.send(cmd, timeout, retry: false, done); return }   // commande interrompue
            done(r)
        }
        arm(timeout)
        write()
    }

    private func arm(_ t: Double) {
        timeoutWork?.cancel()
        let work = DispatchWorkItem { self.timedOut() }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work)
    }

    private func received(_ s: String) {
        buffer += s
        if pending != nil, buffer.contains(">") { complete(ok: true) }
    }

    private func timedOut() {
        if !late { late = true; arm(0.6); return }      // réponse en retard : on la laisse finir avant la suite
        complete(ok: false)
    }

    private func complete(ok: Bool) {
        timeoutWork?.cancel(); timeoutWork = nil
        guard let cb = pending else { return }
        pending = nil
        if ok { timeouts = 0 } else {
            timeouts += 1
            if timeouts >= 6 { log("L'adaptateur ne répond plus : reconnexion…"); deadLink(); return }
        }
        cb(buffer)
    }

    /// Liaison ouverte mais adaptateur muet : on la referme pour la rouvrir.
    private func deadLink() {
        if testWrite != nil { newGen(); setState(.lost); return }
        if tcp != nil { lostWifi(); return }
        guard let p = peripheral else { return }
        newGen()
        setState(.lost)
        central.cancelPeripheralConnection(p)   // → didDisconnect → reconnexion automatique
    }

    private func runAll(_ cmds: [String], _ timeout: Double = 1.5, _ done: @escaping () -> Void) {
        guard let c = cmds.first else { done(); return }
        send(c, timeout) { _ in self.runAll(Array(cmds.dropFirst()), timeout, done) }
    }

    // MARK: - Session OBD

    private func startSession() {
        newGen()
        planned = false
        setState(.connecting)
        send("ATZ", 3) { r in
            self.log("Adaptateur : \(Self.elmName(r))")
            self.runAll(["ATE0", "ATL0", "ATS1", "ATH0", "ATAT2"]) {
                self.readVolt {
                    self.send("ATSP6") { _ in          // ATSP6 = CAN 11 bits 500 kb/s (Audi B9)
                        self.handshake(first: true) { ok in
                            if ok { self.afterHandshake(); return }
                            self.log("La voiture ne répond pas : contact coupé ? Connexion automatique dès qu'il est mis.")
                            self.waitCar()
                        }
                    }
                }
            }
        }
    }

    /// 0100 : la voiture répond-elle ? (contact mis)
    private func handshake(first: Bool, _ done: @escaping (Bool) -> Void) {
        send("0100", first ? 5 : 3) { r in
            if Self.data01(r)["00"] != nil { done(true); return }
            guard first else { done(false); return }
            self.log("Pas de réponse en CAN 500 kb/s, détection automatique du protocole…")
            self.send("ATSP0") { _ in
                self.send("0100", 9) { r2 in
                    if Self.data01(r2)["00"] != nil { done(true); return }
                    self.send("ATSP6") { _ in done(false) }
                }
            }
        }
    }

    private func afterHandshake() {
        send("ATSH7E0", 1) { _ in             // requêtes adressées directement au calculateur moteur
            self.send("0100", 2) { r in
                guard let d = Self.data01(r)["00"], d.count >= 4 else { self.afterBitmaps(); return }
                self.sup = Self.bitmap(d, 0)
                self.moreBitmaps(0x20) { self.afterBitmaps() }
            }
        }
    }

    private func moreBitmaps(_ base: Int, _ done: @escaping () -> Void) {
        let key = String(format: "%02X", base)
        guard base <= 0x40, sup?.contains(key) == true else { done(); return }
        send("01" + key) { r in
            guard let x = Self.data01(r)[key], x.count >= 4 else { done(); return }
            self.sup?.formUnion(Self.bitmap(x, base))
            self.moreBitmaps(base + 0x20, done)
        }
    }

    private func afterBitmaps() {
        if let s = sup { log("PID fournis : " + s.subtracting(["20", "40", "60"]).sorted().joined(separator: " ")) }
        readBaro {
            self.testMulti {
                let g = self.multi ? "oui" : "non (une valeur à la fois)"
                let f = self.fastReply ? "oui" : "non"
                self.log("Lecture groupée : \(g) · réponse rapide : \(f).")
                self.autoOil {
                    self.probeTarget {
                        self.buildPlan()
                        self.goLive("OBD prêt : données en direct.")
                    }
                }
            }
        }
    }

    private func readBaro(_ done: @escaping () -> Void) {
        lastBaro = Date()
        guard has("33") else { done(); return }
        send("0133") { r in
            if let b = Self.data01(r)["33"] { self.decode("33", b) }
            done()
        }
    }

    private func readVolt(_ done: @escaping () -> Void) {
        lastVolt = Date()
        send("ATRV", 1) { r in
            if let v = Self.volts(r) { self.put("volt", v) }
            done()
        }
    }

    /// Lecture groupée (plusieurs PID par requête) et réponse rapide : testées ici, repli automatique sinon.
    private func testMulti(_ done: @escaping () -> Void) {
        multi = false; fastReply = true
        guard has("0B"), has("0C") else { done(); return }
        send("010B0C") { r in
            let p = Self.data01(r)
            self.multi = p["0B"] != nil && p["0C"] != nil
            self.send(self.multi ? "010B0C1" : "010C1") { r2 in
                let p2 = Self.data01(r2)
                self.fastReply = self.multi ? (p2["0B"] != nil && p2["0C"] != nil) : p2["0C"] != nil
                done()
            }
        }
    }

    // MARK: Huile (session normale, sinon session de diagnostic étendue 10 03 : lecture seule)

    private func autoOil(_ done: @escaping () -> Void) {
        oilStep(ext: false, index: 0, done)
    }

    private func oilStep(ext: Bool, index: Int, _ done: @escaping () -> Void) {
        guard index < oilKnown.count else {
            if ext { oilEnd(opened: true, done); return }
            send("1003", 0.8) { r in
                self.lastExt = Date()
                if Self.positive(r, 0x50, 0x03) { self.oilStep(ext: true, index: 0, done) }
                else { self.log("Session étendue refusée par le calculateur."); self.oilEnd(opened: true, done) }
            }
            return
        }
        let did = oilKnown[index]
        send("22" + did, 0.6) { r in
            if let v = Self.oilTemp(Self.data22(r, did)), v > -30, v < 160 {
                self.oil = Oil(did: did, ext: ext, alt: false)
                self.saveOil()
                self.put("oil", v)
                self.log("Température d'huile trouvée (adresse \(did)\(ext ? ", session étendue" : "")) : \(Int(v.rounded())) °C.")
                guard ext else { done(); return }
                self.send("010C", 0.8) { r2 in       // le calculateur répond-il encore à l'OBD en session étendue ?
                    if Self.data01(r2)["0C"] == nil { self.obdRefused(done) } else { done() }
                }
                return
            }
            self.oilStep(ext: ext, index: index + 1, done)
        }
    }

    private func oilEnd(opened: Bool, _ done: @escaping () -> Void) {
        let finish: () -> Void = {
            if let o = self.oil { self.log("Huile : pas de réponse cette fois, l'adresse \(o.did) est gardée.") }
            else { self.log("Température d'huile : pas de réponse aux adresses connues.") }
            done()
        }
        if opened { send("1001", 0.8) { _ in self.lastExt = .distantPast; finish() } } else { finish() }
    }

    /// Certains calculateurs refusent les valeurs OBD en session étendue : on alterne alors les sessions pour l'huile.
    private func obdRefused(_ done: @escaping () -> Void) {
        guard var o = oil, o.ext, !o.alt else { done(); return }
        log("Le calculateur refuse les valeurs OBD en session étendue : l'huile sera lue en alternant les sessions.")
        o.alt = true; oil = o; saveOil()
        send("1001", 0.8) { _ in self.lastExt = .distantPast; done() }
    }

    private func readOil(_ done: @escaping () -> Void) {
        guard let o = oil else { done(); return }
        let read: () -> Void = {
            self.send("22" + o.did, 0.5) { r in
                let after: () -> Void = {
                    if let v = Self.oilTemp(Self.data22(r, o.did)), v > -40, v < 200 { self.put("oil", v) }
                    else if Self.nrc(r, 0x22) != nil { self.lastExt = .distantPast }   // session retombée : rouverte au tour suivant
                    done()
                }
                if o.ext && o.alt { self.send("1001", 0.8) { _ in self.lastExt = .distantPast; after() } } else { after() }
            }
        }
        if o.ext && (o.alt || Date().timeIntervalSince(lastExt) > 2) {
            send("1003", 0.8) { _ in self.lastExt = Date(); read() }
        } else { read() }
    }

    private func saveOil() {
        guard let o = oil else { return }
        UserDefaults.standard.set("\(o.did)|\(o.ext ? 1 : 0)|\(o.alt ? 1 : 0)", forKey: oilKey)
    }

    // MARK: Boost demandé (Simos 18 : 39C1, même échelle que la pression réelle 39C0, en mbar)

    /// Utilisé seulement si 39C0 colle avec la pression OBD standard : l'échelle est alors vérifiée.
    private func probeTarget(_ done: @escaping () -> Void) {
        target = false
        values["target"] = nil
        send("2239C0", 0.6) { ra in
            self.send("010B", 0.8) { rm in
                self.send("2239C1", 0.6) { rt in
                    defer { done() }
                    guard let a = Self.data22(ra, "39C0"), a.count >= 2, let m = Self.data01(rm)["0B"]?.first,
                          let t = Self.data22(rt, "39C1"), t.count >= 2 else { return }
                    let kpa = (Double(a[0]) * 256 + Double(a[1])) / 10
                    if abs(kpa - Double(m)) > 15 {
                        self.log("Boost demandé Audi : échelle inattendue (\(Int(kpa)) contre \(m) kPa), non utilisé.")
                        return
                    }
                    self.target = true
                    self.put("target", (Double(t[0]) * 256 + Double(t[1])) / 1000 - self.baro / 100)
                    self.log("Boost demandé par le calculateur disponible : repère ▲ sur la jauge.")
                }
            }
        }
    }

    private func readTarget(_ done: @escaping () -> Void) {
        send("2239C1", 0.5) { r in
            if let t = Self.data22(r, "39C1"), t.count >= 2 {
                self.put("target", (Double(t[0]) * 256 + Double(t[1])) / 1000 - self.baro / 100)
            }
            done()
        }
    }

    // MARK: - Lecture en boucle

    private func has(_ p: String) -> Bool { sup?.contains(p) ?? true }

    /// Boost, régime, papillon et vitesse à chaque tour ; une valeur lente intercalée (températures, charge, huile, boost demandé).
    private func buildPlan() {
        let f = ["0B", "0C", "11", "0D"].filter { self.has($0) }
        let s = ["04", "05", "0F"].filter { self.has($0) }
        if multi {
            fastPlan = [["0B", "0C"].filter { self.has($0) }, ["11", "0D"].filter { self.has($0) }].filter { !$0.isEmpty }
            slowPlan = s.isEmpty ? [] : [.pids(s)]
        } else {
            fastPlan = f.map { [$0] }
            slowPlan = s.map { .pids([$0]) }
        }
        if oil != nil { slowPlan.append(.oil) }
        if target { slowPlan.append(.target) }
        slowIndex = 0
        planned = true
    }

    private func goLive(_ msg: String) {
        emptyCycles = 0
        setState(.live)
        log(msg)
        pollCycle()
    }

    private func pollCycle() {
        let my = gen
        guard state == .live else { return }
        if fastPlan.isEmpty && slowPlan.isEmpty {     // rien à lire : on vérifie seulement que la voiture répond
            handshake(first: false) { ok in self.cycleDone(ok) }
            return
        }
        runFast(fastPlan, ok: false) { ok in
            self.runSlow { got in
                self.extras {
                    if my == self.gen { self.cycleDone(ok || got) }
                }
            }
        }
    }

    private func runFast(_ groups: [[String]], ok: Bool, _ done: @escaping (Bool) -> Void) {
        guard let g = groups.first else { done(ok); return }
        read01(g) { got in self.runFast(Array(groups.dropFirst()), ok: ok || got, done) }
    }

    private func runSlow(_ done: @escaping (Bool) -> Void) {
        guard !slowPlan.isEmpty else { done(false); return }
        let item = slowPlan[slowIndex % slowPlan.count]
        slowIndex += 1
        switch item {
        case .pids(let g): read01(g, done)
        case .oil: readOil { done(false) }
        case .target: readTarget { done(false) }
        }
    }

    private func extras(_ done: @escaping () -> Void) {
        let now = Date()
        if now.timeIntervalSince(lastVolt) > 5 { readVolt(done); return }
        if has("33") && now.timeIntervalSince(lastBaro) > 30 {
            lastBaro = now
            send("0133" + (fastReply ? "1" : ""), 0.8) { r in
                if let b = Self.data01(r)["33"] { self.decode("33", b) }
                done()
            }
            return
        }
        done()
    }

    private func cycleDone(_ ok: Bool) {
        if ok { emptyCycles = 0 } else { emptyCycles += 1 }
        if emptyCycles >= 3 {
            log("La voiture ne répond plus (contact coupé ?). Reprise automatique dès qu'elle répond.")
            waitCar()
            return
        }
        let my = gen
        DispatchQueue.main.async { if my == self.gen { self.pollCycle() } }
    }

    private func read01(_ g: [String], _ done: @escaping (Bool) -> Void) {
        let q = "01" + g.joined()
        send(q + (fastReply ? "1" : ""), 0.8) { r in
            if self.fastReply && Self.data01(r).isEmpty && r.contains("?") {
                self.fastReply = false
                self.log("Réponse rapide non gérée par l'adaptateur : mode normal.")
                self.send(q, 0.8) { r2 in self.apply01(g, r2, done) }
                return
            }
            self.apply01(g, r, done)
        }
    }

    private func apply01(_ g: [String], _ r: String, _ done: @escaping (Bool) -> Void) {
        let p = Self.data01(r)
        var n = 0
        for pid in g {
            if let b = p[pid], b.count >= (Self.plen[pid] ?? 1) { decode(pid, b); n += 1 }
        }
        if n == 0, Self.nrc(r, 0x01) != nil { obdRefused { done(false) }; return }
        done(n > 0)
    }

    private func decode(_ pid: String, _ b: [UInt8]) {
        let d = b.map(Double.init)
        switch pid {
        case "0C": put("rpm", (d[0] * 256 + d[1]) / 4)
        case "0D": put("speed", d[0])
        case "05": put("water", d[0] - 40)
        case "0F": put("iat", d[0] - 40)
        case "11": put("thr", d[0] * 100 / 255)
        case "0B": put("boost", (d[0] - baro) / 100)        // pression collecteur absolue → relative (bar)
        case "04": put("load", d[0] * 100 / 255)            // charge moteur calculée
        case "33": if d[0] > 50 && d[0] < 115 { baro = d[0] }
        default: break
        }
    }

    // MARK: Contact coupé

    /// L'adaptateur reste alimenté. On réessaie toutes les 4 s pendant 1 min, puis on surveille seulement la tension
    /// (le démarrage du moteur la fait monter) avec un essai par minute, et plus rien après 15 min
    /// (pour ne pas empêcher la voiture de se mettre en veille).
    private func waitCar() {
        let volt = values["volt"], t = stamp["volt"]
        values = [:]; stamp = [:]
        if let volt, let t { values["volt"] = volt; stamp["volt"] = t }
        setState(.wait)
        waitStart = Date(); waitLastTry = waitStart; waitVmin = volt
        scheduleWait()
    }

    private func scheduleWait() {
        let my = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + 4 * timeScale) {
            if my == self.gen && self.state == .wait { self.waitTick() }
        }
    }

    private func waitTick() {
        let el = Date().timeIntervalSince(waitStart) / timeScale
        if el < 60 { waitTry(); return }
        readVolt {
            var go = false
            if let v = self.values["volt"] {
                if v >= 13.2 || (self.waitVmin.map { v - $0 >= 0.5 } ?? false) { go = true }
                self.waitVmin = min(self.waitVmin ?? v, v)
            }
            if !go && el < 15 * 60 && Date().timeIntervalSince(self.waitLastTry) >= 60 * self.timeScale { go = true }
            if go { self.waitTry() } else { self.scheduleWait() }
        }
    }

    private func waitTry() {
        waitLastTry = Date()
        handshake(first: false) { ok in
            guard ok else { self.scheduleWait(); return }
            if self.planned {
                self.lastBaro = .distantPast; self.lastExt = .distantPast
                self.goLive("La voiture répond : données en direct.")
            } else {
                self.afterHandshake()
            }
        }
    }

    // MARK: - État

    private func setState(_ s: State) {
        guard s != state else { return }
        state = s
        if s != .live && s != .wait { values = [:]; stamp = [:] }
    }

    private func put(_ k: String, _ v: Double) {
        values[k] = v
        stamp[k] = Date()
    }

    private func log(_ m: String) {
        if let onLog { onLog(m) } else { pendingLogs.append(m); if pendingLogs.count > 50 { pendingLogs.removeFirst() } }
    }

    // MARK: - Banc d'essai (tests/ios : simulateur d'adaptateur, sur macOS)

    /// Liaison simulée : reçoit les commandes envoyées ; les réponses reviennent par testReceive().
    private var testWrite: ((String) -> Void)?
    /// Accélère l'attente du contact (tests).
    var timeScale = 1.0

    init(testWrite: @escaping (String) -> Void) {
        super.init()                      // sans Bluetooth
        self.testWrite = testWrite
    }

    func testStart() { userStop = false; startSession() }
    func testReceive(_ s: String) { received(s) }

    // MARK: - Décodage des réponses

    /// « 41 0B 65 0C 1A F8 » → [0x41, 0x0B, …] ; nil si la ligne n'est pas faite d'octets hexadécimaux.
    static func hexBytes(_ s: String) -> [UInt8]? {
        let h = Array(s.filter { $0 != " " })
        guard !h.isEmpty, h.count % 2 == 0, h.allSatisfy({ $0.isHexDigit }) else { return nil }
        var out: [UInt8] = []
        var i = 0
        while i < h.count {
            guard let v = UInt8(String(h[i...(i + 1)]), radix: 16) else { return nil }
            out.append(v)
            i += 2
        }
        return out
    }

    /// Réponse brute → messages (octets). Trames multiples (« 014 », « 0: … », « 1: … ») réassemblées, texte ignoré.
    static func msgs(_ raw: String) -> [[UInt8]] {
        var out: [(n: Int, b: [UInt8])] = []
        var cur: Int?
        for line in raw.uppercased().split(whereSeparator: { $0.isNewline || $0 == ">" }) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.count == 3, l.allSatisfy({ $0.isHexDigit }), let n = Int(l, radix: 16) {
                out.append((n: n, b: [])); cur = out.count - 1
                continue
            }
            if let colon = l.firstIndex(of: ":") {
                let head = l[..<colon].trimmingCharacters(in: .whitespaces)
                if head.count == 1, head.allSatisfy({ $0.isHexDigit }), let b = hexBytes(String(l[l.index(after: colon)...])) {
                    if cur == nil { out.append((n: 0, b: [])); cur = out.count - 1 }
                    if let i = cur { out[i].b += b }
                    continue
                }
            }
            if let b = hexBytes(l) { cur = nil; out.append((n: 0, b: b)); continue }
            cur = nil
        }
        return out.map { $0.n > 0 ? Array($0.b.prefix($0.n)) : $0.b }
    }

    /// Mode 01, une ou plusieurs valeurs par réponse : [PID : octets].
    static func data01(_ raw: String) -> [String: [UInt8]] {
        var res: [String: [UInt8]] = [:]
        for b in msgs(raw) where b.first == 0x41 {
            var i = 1
            while i < b.count {
                let pid = String(format: "%02X", b[i])
                guard let n = plen[pid] else {
                    if i == 1 && res[pid] == nil { res[pid] = Array(b[2...]) }
                    break
                }
                if i + 1 + n > b.count { break }
                if res[pid] == nil { res[pid] = Array(b[(i + 1)..<(i + 1 + n)]) }
                i += 1 + n
            }
        }
        return res
    }

    /// Mode 22 (lecture d'une valeur constructeur) : octets après « 62 did ».
    static func data22(_ raw: String, _ did: String) -> [UInt8]? {
        guard let hi = UInt8(did.prefix(2), radix: 16), let lo = UInt8(did.suffix(2), radix: 16),
              let b = msgs(raw).first(where: { $0.count > 3 && $0[0] == 0x62 && $0[1] == hi && $0[2] == lo }) else { return nil }
        return Array(b[3...])
    }

    /// Refus du calculateur (7F service code), sauf « réponse en préparation » (78).
    static func nrc(_ raw: String, _ svc: UInt8) -> UInt8? {
        msgs(raw).first(where: { $0.count >= 3 && $0[0] == 0x7F && $0[1] == svc && $0[2] != 0x78 })?[2]
    }

    static func positive(_ raw: String, _ a: UInt8, _ b: UInt8) -> Bool {
        msgs(raw).contains { $0.count >= 2 && $0[0] == a && $0[1] == b }
    }

    /// Dixièmes de kelvin → °C.
    static func oilTemp(_ b: [UInt8]?) -> Double? {
        guard let b, b.count >= 2 else { return nil }
        return (Double(b[0]) * 256 + Double(b[1])) / 10 - 273.1
    }

    static func bitmap(_ b: [UInt8], _ base: Int) -> Set<String> {
        var o = Set<String>()
        for i in 0..<32 where (i >> 3) < b.count && b[i >> 3] & UInt8(0x80 >> (i & 7)) != 0 {
            o.insert(String(format: "%02X", base + i + 1))
        }
        return o
    }

    /// « 12.6V » → 12.6
    static func volts(_ r: String) -> Double? {
        let t = flat(r).uppercased().replacingOccurrences(of: " V", with: "V")
        for w in t.split(separator: " ") where w.hasSuffix("V") {
            if let v = Double(w.dropLast()), v > 3, v < 30 { return v }
        }
        return nil
    }

    static func flat(_ r: String) -> String {
        r.components(separatedBy: CharacterSet(charactersIn: "\r\n>"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func elmName(_ r: String) -> String {
        if let range = r.range(of: "ELM327", options: .caseInsensitive) {
            let line = r[range.lowerBound...].prefix(while: { !$0.isNewline && $0 != ">" })
            return line.trimmingCharacters(in: .whitespaces)
        }
        let f = flat(r)
        return f.isEmpty ? "?" : f
    }

    static func looksLikeOBD(_ name: String?) -> Bool {
        let n = (name ?? "").uppercased()
        return ["OBD", "ELM", "VGATE", "ICAR", "VLINK", "V-LINK", "VEEPEAK", "KONNWEI", "CARISTA", "LELINK"].contains { n.contains($0) }
    }
}
