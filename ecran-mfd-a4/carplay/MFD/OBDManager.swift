import CoreBluetooth
import Foundation
import Network

/// Lit les données moteur via un adaptateur ELM327, en Bluetooth LE ou en Wi-Fi, et les décode.
/// Même déroulé que la page index.html : lecture groupée et par priorité, attente du contact, réponses en retard écartées,
/// adaptateur qui redémarre repréparé, huile Audi, boost demandé, tension.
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
    private(set) var pic: Double?             // boost maximal depuis la connexion
    private(set) var state: State = .idle
    var isLive: Bool { state == .live }

    var onLog: ((String) -> Void)? { didSet { pendingLogs.forEach { onLog?($0) }; pendingLogs = [] } }
    /// Appelé après la recherche avec la liste des adaptateurs trouvés (l'écran du téléphone affiche un choix).
    var onDevicesFound: (([CBPeripheral], Bool) -> Void)?      // false : aucun ne ressemble à un adaptateur OBD
    var onScan: ((Bool, String?) -> Void)?     // recherche en cours / terminée (et pourquoi rien n'a été trouvé)

    // MARK: Liaison
    private var central: CBCentralManager!
    private var found: [CBPeripheral] = []
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var candidates: [(rank: Int, n: CBCharacteristic, w: CBCharacteristic)] = []
    private var servicesLeft = 0
    private var notifyReady = false
    private var scanRequested = false          // recherche demandée avant que le Bluetooth soit prêt
    private var scanning = false
    private var scanEnd: DispatchWorkItem?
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
    private var command = ""                  // commande en cours et son délai
    private var commandTimeout = 1.5
    private var timeoutWork: DispatchWorkItem?
    private var grace = false
    private var timeouts = 0
    private var bootAt = Date.distantPast
    private var pendingLogs: [String] = []

    // MARK: Lecture
    private enum What { case pids([String]), ping, oil, target, baro, volt }
    private struct Item { let what: What; let period: Double; var last = Date.distantPast }
    private struct Oil: Equatable { var did: String; var ext: Bool; var alt: Bool }
    /// Boost, papillon et vitesse tiennent dans une seule réponse courte : lus ensemble, à chaque fois.
    private static let first = ["0B", "11", "0D"]
    /// Cadence voulue (s) : ce qui bouge vite passe en premier.
    private static let pace = ["0B": 0.06, "11": 0.12, "0D": 0.12, "0C": 0.15, "04": 0.8, "05": 1.5, "0F": 1.5]
    /// Âge maximal affichable (s) ; 15 s pour les autres valeurs.
    private static let life = ["boost": 5.0, "rpm": 5.0, "thr": 5.0, "speed": 5.0]
    private var sup: Set<String>?             // PID fournis par le calculateur moteur (nil = inconnu)
    private var multi = false                 // plusieurs PID par requête (bien plus fluide)
    private var fastReply = true              // suffixe « 1 » : l'ELM327 répond dès la 1re réponse
    private var baro = 101.0                  // pression atmosphérique (kPa)
    private var items: [Item] = []
    private var planned = false
    private var audiPending = false           // huile et boost demandé : cherchés une fois l'affichage en route
    private var misses = 0, flaps = 0
    private var okAt = Date(), liveAt = Date()
    private var careful = false               // réponses irrégulières : l'ELM327 attend le calculateur plus longtemps
    private var lastExt = Date.distantPast
    // Température d'huile Audi (« mode 22 », dixièmes de kelvin) : 202F = Simos 18 (EA888 / DMSA), 11BE = autres.
    private let oilKnown = ["202F", "11BE"]
    private var oil: Oil?
    private var target = false                // boost demandé (Simos 18 : 39C1) disponible
    private var waitStart = Date(), waitLastTry = Date(), waitVmin: Double?

    private static let plen: [String: Int] = ["00": 4, "20": 4, "40": 4, "60": 4, "80": 4, "A0": 4, "C0": 4, "01": 4, "04": 1, "05": 1, "0B": 1, "0C": 2,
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
        if scanning { return }
        scanRequested = false
        switch central.state {
        case .poweredOn: break
        case .poweredOff: onScan?(false, "Le Bluetooth de l'iPhone est désactivé. Activez-le, puis réessayez."); return
        case .unauthorized: onScan?(false, Self.notAllowed); return
        default: scanRequested = true; log("Bluetooth pas encore prêt…"); return      // reprise dès qu'il l'est
        }
        found = []
        scanning = true
        onScan?(true, nil)
        log("Recherche d'adaptateurs OBD Bluetooth (5 s)… Contact mis ?")
        central.scanForPeripherals(withServices: nil, options: nil)
        endScan(after: 5)
    }

    private func endScan(after s: Double) {
        scanEnd?.cancel()
        let end = DispatchWorkItem { [weak self] in
            guard let self = self, self.scanning else { return }
            self.scanning = false
            if self.central.state == .poweredOn { self.central.stopScan() }
            let likely = self.found.filter { Self.looksLikeOBD($0.name) }
            let list = likely.isEmpty ? self.found : likely
            self.onScan?(false, !list.isEmpty ? nil : "Aucun adaptateur OBD trouvé.\n\n• Contact mis, adaptateur bien enfoncé ?\n"
                + "• Une autre app OBD (Car Scanner…) garde-t-elle l'adaptateur ? Fermez-la.\n• Adaptateur Wi-Fi : RÉGLAGES → CONNEXION WI-FI.")
            if list.count == 1, !likely.isEmpty { self.connect(list[0]) }      // un seul adaptateur OBD en vue : pas de liste
            else if !list.isEmpty { self.onDevicesFound?(list, !likely.isEmpty) }
        }
        scanEnd = end
        DispatchQueue.main.asyncAfter(deadline: .now() + s, execute: end)
    }

    private static let notAllowed = "MFD n'a pas le droit d'utiliser le Bluetooth : Réglages de l'iPhone → MFD → activez Bluetooth."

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
            if let v = values[k], let t = stamp[k], now.timeIntervalSince(t) < Self.life[k] ?? 15 { out[k] = v } else { out[k] = NSNull() }
        }
        return out
    }

    // MARK: - Bluetooth LE

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            if scanRequested { startScan(); return }
            if tcp != nil { return }
            if let p = peripheral, !userStop {           // Bluetooth coupé puis remis : la liaison suit
                openBLE(central.retrievePeripherals(withIdentifiers: [p.identifier]).first ?? p)
            } else { autoConnect() }
        case .unauthorized:
            if scanRequested { startScan() } else { log(Self.notAllowed) }
        case .poweredOff:
            if scanRequested { startScan() } else { log("Le Bluetooth de l'iPhone est désactivé.") }
            if peripheral != nil { newGen(); writeChar = nil; notifyReady = false; setState(.lost) }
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
        if scanning, Self.looksLikeOBD(p.name) { endScan(after: 1.2) }      // il est là : inutile d'attendre les 5 secondes
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard p === peripheral else { return }
        log("Connecté à \(p.name ?? "l'adaptateur"), préparation…")
        setState(.connecting)
        p.discoverServices(nil)
        let my = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) {      // préparation figée : on referme, la reconnexion suit
            guard p === self.peripheral, my == self.gen, self.state == .connecting else { return }
            self.log("L'adaptateur ne termine pas la connexion : nouvel essai…")
            self.central.cancelPeripheralConnection(p)
        }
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
        #if !targetEnvironment(simulator)         // simulateur : le faux adaptateur est sur le Mac, sans Wi-Fi
        params.requiredInterfaceType = .wifi      // même si ce Wi-Fi n'a pas Internet
        #endif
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
        pending = nil; buffer = ""; grace = false; timeouts = 0
    }

    /// Envoie une commande ; `done` reçoit la réponse brute (même incomplète si le délai est dépassé).
    /// Rien n'est rappelé si la session a changé entre-temps ou si la liaison est fermée : la suite s'arrête là.
    private func send(_ cmd: String, _ timeout: Double = 1.5, retry: Bool = true, _ done: @escaping (String) -> Void) {
        if rebooted() { return }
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
        command = cmd; commandTimeout = timeout
        pending = { r in
            guard my == self.gen else { return }
            if retry && r.contains("STOPPED") { self.send(cmd, timeout, retry: false, done); return }   // commande interrompue
            done(r)
        }
        arm(timeout)
        write()
    }

    private func arm(_ t: Double, grace g: Bool = false) {
        grace = g
        timeoutWork?.cancel()
        let work = DispatchWorkItem { self.timedOut() }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: work)
    }

    private func received(_ s: String) {
        buffer += s
        while pending != nil, let end = buffer.firstIndex(of: ">") {
            // Réponse d'une commande d'avant, arrivée en retard : écartée, sinon tout serait décalé d'une commande.
            if Self.isLate(command, String(buffer[...end])) { buffer.removeSubrange(...end); arm(commandTimeout); continue }
            complete(ok: true)
        }
    }

    private func timedOut() {
        if !grace { arm(0.6, grace: true); return }      // réponse en retard : on la laisse finir avant la suite
        complete(ok: false)
    }

    private func complete(ok: Bool) {
        timeoutWork?.cancel(); timeoutWork = nil
        guard let cb = pending else { return }
        if ok, command != "ATZ", rebooted() { return }
        pending = nil
        let r = buffer
        buffer = ""
        if ok { timeouts = 0 } else {
            timeouts += 1
            if timeouts >= 6 { log("L'adaptateur ne répond plus : reconnexion…"); deadLink(); return }
        }
        cb(r)
    }

    /// Message d'accueil de l'ELM327 sans l'avoir demandé : il a redémarré (démarrage du moteur…) et a perdu ses réglages.
    private func rebooted() -> Bool {
        guard buffer.range(of: "ELM327", options: .caseInsensitive) != nil,
              Date().timeIntervalSince(bootAt) > 8 * timeScale else { return false }
        log("L'adaptateur a redémarré : nouvelle préparation.")
        startSession()
        return true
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
        bootAt = Date()
        setState(.connecting)
        send("ATZ", 3) { r in
            self.log("Adaptateur : \(Self.elmName(r))")
            self.setupElm {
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

    /// Réglages de l'ELM327 : sans écho, ni sauts de ligne, ni espaces (réponses plus courtes, donc plus rapides), ni en-têtes.
    private func setupElm(_ done: @escaping () -> Void) {
        runAll(["ATE0", "ATL0", "ATS0", "ATH0", careful ? "ATAT1" : "ATAT2", careful ? "ATST64" : "ATST32"], 1.5, done)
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
        guard base <= 0xC0, sup?.contains(key) == true else { done(); return }
        send("01" + key) { r in
            guard let x = Self.data01(r)[key], x.count >= 4 else { done(); return }
            self.sup?.formUnion(Self.bitmap(x, base))
            self.moreBitmaps(base + 0x20, done)
        }
    }

    private func afterBitmaps() {
        if let s = sup {
            log("PID fournis : " + s.subtracting(["20", "40", "60", "80", "A0", "C0"]).sorted().joined(separator: " "))
        }
        fastReply = false
        readBaro {
            self.testMulti {
                let g = self.multi ? "oui" : "non (une valeur à la fois)"
                let f = self.fastReply ? "oui" : "non"
                self.log("Lecture groupée : \(g) · réponse rapide : \(f).")
                self.target = false
                self.values["target"] = nil
                self.buildPlan()
                self.planned = true
                self.audiPending = true
                self.goLive("OBD prêt : données en direct.")
            }
        }
    }

    private func readBaro(_ done: @escaping () -> Void) {
        guard has("33") else { done(); return }
        send("0133" + (fastReply ? "1" : ""), 0.8) { r in
            if let b = Self.data01(r)["33"] { self.decode("33", b) }
            done()
        }
    }

    private func readVolt(_ done: @escaping () -> Void) {
        send("ATRV", 1) { r in
            if let v = Self.volts(r) { self.put("volt", v) }
            done()
        }
    }

    /// Lecture groupée (plusieurs PID par requête) et réponse rapide : testées ici, repli automatique sinon.
    private func testMulti(_ done: @escaping () -> Void) {
        multi = false; fastReply = true
        let g = Self.first.filter { self.has($0) }
        guard let one = g.first else { done(); return }
        let all: (String) -> Bool = { r in let p = Self.data01(r); return g.allSatisfy { p[$0] != nil } }
        let fast: () -> Void = {
            self.send("01" + (self.multi ? g.joined() : one) + "1") { r in
                self.fastReply = self.multi ? all(r) : Self.data01(r)[one] != nil
                done()
            }
        }
        guard g.count > 1 else { fast(); return }
        send("01" + g.joined()) { r in self.multi = all(r); fast() }
    }

    /// Lecture d'une valeur constructeur : (réponse brute, octets). Réponse rapide si l'adaptateur la gère ; si la réponse est
    /// en plusieurs trames, ou si le calculateur demande un délai (7F 22 78), la question est reposée normalement.
    private func ask22(_ did: String, _ timeout: Double = 0.5, _ done: @escaping (String, [UInt8]?) -> Void) {
        send("22" + did + (fastReply ? "1" : ""), timeout) { r in
            let again = self.fastReply && Self.messages(r).contains { $0.cut || ($0.b.count > 2 && $0.b[0] == 0x7F && $0.b[2] == 0x78) }
            guard again else { done(r, Self.data22(r, did)); return }
            self.send("22" + did, max(timeout, 1.5)) { done($0, Self.data22($0, did)) }
        }
    }

    // MARK: Huile (session normale, sinon session de diagnostic étendue 10 03 : lecture seule)

    private func autoOil(_ done: @escaping () -> Void) {
        let search: () -> Void = {            // session normale d'abord ; l'étendue, encore ouverte, fausserait la réponse
            self.send("1001", 0.8) { _ in self.lastExt = .distantPast; self.oilStep(ext: false, index: 0, done) }
        }
        guard let o = oil else { search(); return }
        readOil { ok in                       // adresse déjà connue : une seule question suffit
            guard ok else { search(); return }
            self.log("Huile : adresse \(o.did) (gardée) : \(Int((self.values["oil"] ?? 0).rounded())) °C.")
            done()
        }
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
        ask22(did, 0.6) { _, b in
            if let v = Self.oilTemp(b), v > -30, v < 160 {
                let alt = self.oil == Oil(did: did, ext: ext, alt: true)      // alternance des sessions déjà constatée
                self.oil = Oil(did: did, ext: ext, alt: alt)
                self.saveOil()
                self.put("oil", v)
                self.log("Température d'huile trouvée (adresse \(did)\(ext ? ", session étendue" : "")) : \(Int(v.rounded())) °C.")
                guard ext, !alt else { done(); return }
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
        let keep = oil.map { $0.ext && !$0.alt } ?? false       // session encore utile pour lire l'huile
        if opened && !keep { send("1001", 0.8) { _ in self.lastExt = .distantPast; finish() } } else { finish() }
    }

    /// Certains calculateurs refusent les valeurs OBD en session étendue : on alterne alors les sessions pour l'huile.
    private func obdRefused(_ done: @escaping () -> Void) {
        guard var o = oil, o.ext, !o.alt else { done(); return }
        log("Le calculateur refuse les valeurs OBD en session étendue : l'huile sera lue en alternant les sessions.")
        o.alt = true; oil = o; saveOil()
        if planned { buildPlan() }                // huile demandée moins souvent
        send("1001", 0.8) { _ in self.lastExt = .distantPast; done() }
    }

    private func readOil(_ done: @escaping (Bool) -> Void) {
        guard let o = oil else { done(false); return }
        let read: () -> Void = {
            self.ask22(o.did) { r, b in
                let after: () -> Void = {
                    if let v = Self.oilTemp(b), v > -40, v < 200 { self.put("oil", v); done(true); return }
                    if Self.nrc(r, 0x22) != nil { self.lastExt = .distantPast }   // session retombée : rouverte au tour suivant
                    done(false)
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
        ask22("39C0", 0.6) { _, a in
            self.send("010B", 0.8) { rm in
                self.ask22("39C1", 0.6) { _, t in
                    defer { done() }
                    guard let a, a.count >= 2, let m = Self.data01(rm)["0B"]?.first, let t, t.count >= 2 else { return }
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
        ask22("39C1") { _, t in
            if let t, t.count >= 2 {
                self.put("target", (Double(t[0]) * 256 + Double(t[1])) / 1000 - self.baro / 100)
            }
            done()
        }
    }

    // MARK: - Lecture en boucle

    private func has(_ p: String) -> Bool { sup?.contains(p) ?? true }

    /// L'adaptateur ne traite qu'une question à la fois : à chaque tour, on pose celle qui a le plus de retard sur sa cadence.
    private func buildPlan() {
        let groups = multi ? [Self.first, ["0C", "04"], ["05", "0F"]] : (Self.first + ["0C", "04", "05", "0F"]).map { [$0] }
        items = groups.map { $0.filter { self.has($0) } }.filter { !$0.isEmpty }
            .map { g in Item(what: .pids(g), period: g.compactMap { Self.pace[$0] }.min() ?? 1) }
        if items.isEmpty { items.append(Item(what: .ping, period: 1.5)) }      // rien à lire : la voiture répond-elle ?
        if let o = oil { items.append(Item(what: .oil, period: o.alt ? 4 : 1.5)) }
        if target { items.append(Item(what: .target, period: 0.25)) }
        if has("33") { items.append(Item(what: .baro, period: 20)) }
        items.append(Item(what: .volt, period: 3))
    }

    private func goLive(_ msg: String) {
        misses = 0; okAt = Date(); liveAt = okAt
        setState(.live)
        log(msg)
        next()
    }

    private func next() {
        guard state == .live else { return }
        let my = gen, now = Date()
        if audiPending, items.allSatisfy({ $0.last != .distantPast }) {      // affichage en route : valeurs Audi
            audiPending = false
            autoOil { self.probeTarget { self.buildPlan(); self.next() } }
            return
        }
        var best = -1.0, k = 0
        for (i, x) in items.enumerated() {
            let age = now.timeIntervalSince(x.last)
            var s = age / x.period
            if age > 5, x.period < 5 { s += 1000 }                           // jamais oubliée plus de 5 s
            if s > best { best = s; k = i }
        }
        guard best >= 1 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { if my == self.gen { self.next() } }
            return
        }
        items[k].last = now
        switch items[k].what {
        case .pids(let g): read01(g) { self.itemDone($0) }
        case .ping: send("0100") { self.itemDone(Self.data01($0)["00"] != nil) }
        case .oil: readOil { _ in self.itemDone(nil) }
        case .target: readTarget { self.itemDone(nil) }
        case .baro: readBaro { self.itemDone(nil) }
        case .volt: readVolt { self.itemDone(nil) }
        }
    }

    /// ok : la voiture a répondu (nil : question sans rapport avec sa présence).
    private func itemDone(_ ok: Bool?) {
        let now = Date()
        if ok == true { misses = 0; okAt = now }
        if ok == false { misses += 1 }
        if misses >= 5, now.timeIntervalSince(okAt) > 2.5 * timeScale {
            log("La voiture ne répond plus (contact coupé ?). Reprise automatique dès qu'elle répond.")
            if now.timeIntervalSince(liveAt) < 20 * timeScale, !careful {
                flaps += 1
                if flaps >= 2 { careful = true; log("Réponses irrégulières : l'adaptateur attendra maintenant le calculateur plus longtemps.") }
            }
            waitCar()
            return
        }
        let my = gen
        DispatchQueue.main.async { if my == self.gen { self.next() } }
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
        misses = 0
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
        readVolt {                            // question posée à l'adaptateur seul : ne réveille pas la voiture
            let el = Date().timeIntervalSince(self.waitStart) / self.timeScale
            var go = el < 60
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
            guard self.planned else { self.afterHandshake(); return }
            self.setupElm {                   // réglages refaits : l'adaptateur a pu les perdre
                self.send("ATSH7E0", 1) { _ in
                    for i in self.items.indices { self.items[i].last = .distantPast }
                    self.lastExt = .distantPast
                    self.audiPending = self.oil == nil || !self.target      // recherche peut-être coupée par le contact
                    self.goLive("La voiture répond : données en direct.")
                }
            }
        }
    }

    // MARK: - État

    private func setState(_ s: State) {
        guard s != state else { return }
        state = s
        if s != .live && s != .wait { values = [:]; stamp = [:]; pic = nil }
    }

    private func put(_ k: String, _ v: Double) {
        values[k] = v
        stamp[k] = Date()
        if k == "boost" { pic = max(pic ?? v, v) }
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

    /// Réponse brute → messages. Trames multiples (« 014 », « 0: … », « 1: … ») réassemblées, texte ignoré.
    /// cut : message incomplet (longueur annoncée non atteinte).
    static func messages(_ raw: String) -> [(b: [UInt8], cut: Bool)] {
        var out: [(n: Int, b: [UInt8])] = []
        var cur: Int?
        let text = raw.uppercased().replacingOccurrences(of: "SEARCHING...", with: "\r")
        for line in text.split(whereSeparator: { $0.isNewline || $0 == ">" }) {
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
        return out.map { $0.n > 0 ? (b: Array($0.b.prefix($0.n)), cut: $0.b.count < $0.n) : (b: $0.b, cut: false) }
    }

    static func msgs(_ raw: String) -> [[UInt8]] { messages(raw).map { $0.b } }

    /// Vrai si « raw » répond à une autre commande que c : réponse d'avant, arrivée en retard (liaison ralentie).
    static func isLate(_ c: String, _ raw: String) -> Bool {
        let codes: [UInt8] = [0x41, 0x43, 0x44, 0x47, 0x49, 0x4A, 0x50, 0x59, 0x62, 0x7F]
        let ms = msgs(raw).filter { b in b.first.map { codes.contains($0) } ?? false }
        if c.hasPrefix("AT") { return !ms.isEmpty }                    // un réglage ne ramène jamais de réponse de la voiture
        if ms.isEmpty { return flat(raw).uppercased() == "OK" }        // et inversement
        guard let q = hexBytes(c.count % 2 == 1 ? String(c.dropLast()) : c), let s = q.first else { return false }
        return !ms.contains { b in
            if b[0] == 0x7F { return b.count > 1 && b[1] == s }
            guard b[0] == s &+ 0x40 else { return false }
            switch s {
            case 0x01: return b.count > 1 && q.dropFirst().contains(b[1])
            case 0x22: return b.count > 2 && q.count > 2 && b[1] == q[1] && b[2] == q[2]
            case 0x09, 0x10, 0x19: return b.count > 1 && q.count > 1 && b[1] == q[1]
            default: return true
            }
        }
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
