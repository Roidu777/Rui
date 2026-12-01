import CoreBluetooth
import Foundation
import Network

/// Lit les données moteur via un adaptateur ELM327, en Bluetooth LE ou en Wi-Fi.
/// - Bluetooth LE (4.0) : Vgate iCar Pro BLE, OBDLink CX, Veepeak OBDCheck BLE+… Fonctionne aussi avec CarPlay sans fil.
/// - Wi-Fi : la plupart des ELM327 Wi-Fi (réseau "WiFi_OBDII", adresse 192.168.0.10:35000).
///   L'iPhone doit rejoindre le Wi-Fi de l'adaptateur, donc CarPlay doit être branché par câble.
/// Les adaptateurs en Bluetooth "classique" (sans BLE) ne peuvent pas marcher avec un iPhone : Apple ne le permet pas.
final class OBDManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = OBDManager()

    /// Dernières valeurs lues (clés identiques à l'objet S de index.html).
    private(set) var values: [String: Double] = [:]
    private(set) var isLive = false

    var onLog: ((String) -> Void)? { didSet { pendingLogs.forEach { onLog?($0) }; pendingLogs = [] } }
    /// Appelé après le scan avec la liste des adaptateurs trouvés (l'écran du téléphone affiche un choix).
    var onDevicesFound: (([CBPeripheral]) -> Void)?

    private var central: CBCentralManager!
    private var found: [CBPeripheral] = []
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var servicesLeft = 0
    private var scanRequested = false
    private var userDisconnect = false

    private var tcp: NWConnection?

    private var buffer = ""
    private var pending: ((String) -> Void)?
    private var timeoutWork: DispatchWorkItem?
    private var pendingLogs: [String] = []

    private var baro = 101.0
    private var unsupported = Set<String>()
    // Boost, régime et papillon lus à chaque tour ; une valeur lente intercalée (charge, vitesse, eau, admission).
    private let fastPids = ["0B", "0C", "11"]
    private let slowPids = ["04", "0D", "05", "0F"]
    private var slowIndex = 0
    private var queue: [String] = []
    private var fastReply = true   // suffixe « 1 » : réponse immédiate de l'ELM327
    // Température d'huile Audi (« mode 22 », dixièmes de kelvin) : 202F = Simos 18 (EA888 / DMSA), 11BE = autres.
    private let oilKnown = ["202F", "11BE"]
    private var oilDid: String?

    private let lastKey = "obd.dernierAdaptateur"

    private override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: - API

    func startScan() {
        scanRequested = true
        guard central.state == .poweredOn else { log("Bluetooth pas encore prêt…"); return }
        found = []
        log("Recherche d'adaptateurs OBD Bluetooth (5 s)… Contact mis ?")
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            self.central.stopScan()
            self.scanRequested = false
            let likely = self.found.filter { Self.looksLikeOBD($0.name) }
            let list = likely.isEmpty ? self.found : likely
            if list.isEmpty {
                self.log("Aucun adaptateur Bluetooth LE trouvé. Si le vôtre est en Wi-Fi, utilisez le bouton Wi-Fi.")
            }
            self.onDevicesFound?(list)
        }
    }

    func connect(_ p: CBPeripheral) {
        disconnect(forget: false)
        userDisconnect = false
        peripheral = p
        p.delegate = self
        UserDefaults.standard.set(p.identifier.uuidString, forKey: lastKey)
        log("Connexion à \(p.name ?? "l'adaptateur")…")
        central.connect(p, options: nil)
    }

    /// Adaptateur Wi-Fi : rejoignez d'abord son réseau dans Réglages → Wi-Fi.
    func connectWiFi(host: String = "192.168.0.10", port: UInt16 = 35000) {
        disconnect(forget: false)
        userDisconnect = false
        log("Connexion Wi-Fi à \(host):\(port)…")
        let c = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        tcp = c
        c.stateUpdateHandler = { [weak self, weak c] state in
            guard let self, let c, c === self.tcp else { return }
            switch state {
            case .ready:
                self.log("Wi-Fi connecté.")
                self.receiveTCP(c)
                self.initELM()
            case .waiting(let e):
                self.log("Adaptateur Wi-Fi injoignable (\(e.localizedDescription)). L'iPhone est-il sur le Wi-Fi de l'adaptateur ?")
                if host == "192.168.0.10" {   // certains modèles utilisent 192.168.1.10
                    self.connectWiFi(host: "192.168.1.10", port: port)
                } else {
                    self.disconnect(forget: false)
                }
            case .failed(let e):
                self.log("Échec Wi-Fi : \(e.localizedDescription)")
                self.disconnect(forget: false)
            default: break
            }
        }
        c.start(queue: .main)
    }

    /// forget = true : on oublie aussi l'adaptateur mémorisé (plus de reconnexion automatique).
    func disconnect(forget: Bool) {
        userDisconnect = true
        if forget { UserDefaults.standard.removeObject(forKey: lastKey) }
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        reset()
    }

    // MARK: - Bluetooth

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            if scanRequested { startScan(); return }
            // Reconnexion automatique au dernier adaptateur utilisé.
            if peripheral == nil, tcp == nil,
               let s = UserDefaults.standard.string(forKey: lastKey), let id = UUID(uuidString: s),
               let p = c.retrievePeripherals(withIdentifiers: [id]).first {
                connect(p)
            }
        case .unauthorized:
            log("Autorisez le Bluetooth pour MFD dans Réglages iOS → MFD.")
        case .poweredOff:
            log("Le Bluetooth de l'iPhone est désactivé.")
        default: break
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard p.name != nil, !found.contains(where: { $0.identifier == p.identifier }) else { return }
        found.append(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        log("Connecté à \(p.name ?? "l'adaptateur"), préparation…")
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        log("Échec de connexion : \(error?.localizedDescription ?? "?")")
        retryLater(p)
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        retryLater(p)
    }

    /// iOS garde la demande de connexion en attente : dès que l'adaptateur se rallume (contact mis), il se reconnecte.
    private func retryLater(_ p: CBPeripheral) {
        let wasUser = userDisconnect
        reset()
        guard !wasUser else { return }
        log("Adaptateur hors de portée ou éteint : reconnexion automatique dès qu'il revient.")
        peripheral = p
        central.connect(p, options: nil)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        let services = p.services ?? []
        servicesLeft = services.count
        if services.isEmpty { log("Aucun service sur cet appareil."); return }
        services.forEach { p.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let chars = service.characteristics ?? []
        let n = chars.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        let w = chars.first { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
        // Premier service qui sait à la fois recevoir et envoyer (FFF0 / FFE0 / 18F0 en général).
        if let n, let w, writeChar == nil {
            writeChar = w
            p.setNotifyValue(true, for: n)
        }
        servicesLeft -= 1
        if servicesLeft == 0 {
            if writeChar == nil { log("Cet appareil ne ressemble pas à un ELM327."); disconnect(forget: true); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.initELM() }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let d = c.value, let s = String(data: d, encoding: .ascii) else { return }
        received(s)
    }

    // MARK: - Wi-Fi

    private func receiveTCP(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self, weak c] data, _, done, err in
            guard let self, let c, c === self.tcp else { return }
            if let data, let s = String(data: data, encoding: .ascii) { self.received(s) }
            if done || err != nil {
                self.log("Connexion Wi-Fi coupée.")
                self.disconnect(forget: false)
                return
            }
            self.receiveTCP(c)
        }
    }

    // MARK: - Protocole ELM327

    private func received(_ s: String) {
        buffer += s
        if buffer.contains(">") { finish() }
    }

    private func send(_ cmd: String, timeout: Double = 1.0, _ done: @escaping (String) -> Void) {
        let data = Data((cmd + "\r").utf8)
        if let t = tcp {
            t.send(content: data, completion: .contentProcessed { _ in })
        } else if let p = peripheral, let w = writeChar {
            let type: CBCharacteristicWriteType = w.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            p.writeValue(data, for: w, type: type)
        } else {
            done(""); return
        }
        buffer = ""
        pending = done
        let work = DispatchWorkItem { [weak self] in self?.finish() }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func finish() {
        timeoutWork?.cancel(); timeoutWork = nil
        let cb = pending; pending = nil
        let r = buffer.replacingOccurrences(of: "SEARCHING...", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "\r\n>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        cb?(r)
    }

    private func initELM() {
        let cmds = ["ATZ", "ATE0", "ATL0", "ATS1", "ATH0", "ATAT2", "ATSP6"]   // ATSP6 = CAN 11 bits 500 kb/s (Audi B9)
        func step(_ i: Int) {
            guard i < cmds.count else {
                send("0100", timeout: 5) { [weak self] r in   // réveille le bus et vérifie que la voiture répond
                    guard let self else { return }
                    if !r.contains("41") {
                        self.log("La voiture ne répond pas (\(r)). Contact mis ? Nouvel essai en détection automatique…")
                        self.send("ATSP0", timeout: 2) { _ in self.send("0100", timeout: 8) { _ in self.readBaro() } }
                    } else {
                        self.readBaro()
                    }
                }
                return
            }
            send(cmds[i], timeout: 2.5) { [weak self] r in
                if cmds[i] == "ATZ" { self?.log("Adaptateur : \(r.isEmpty ? "?" : r)") }
                step(i + 1)
            }
        }
        step(0)
    }

    private func readBaro() {
        send("0133", timeout: 2) { [weak self] r in
            guard let self else { return }
            if let b = Self.bytes(r, pid: "33"), let v = b.first { self.baro = Double(v) }
            self.log("OBD prêt (pression atmosphérique \(Int(self.baro)) kPa). Données en direct.")
            self.send("ATSH7E0", timeout: 1) { _ in self.tryOil(0) }   // requêtes adressées au calculateur moteur
        }
    }

    private func tryOil(_ i: Int) {
        guard i < oilKnown.count else {
            log("Température d'huile Audi : pas de réponse aux adresses connues.")
            isLive = true; poll(); return
        }
        let did = oilKnown[i]
        send("22" + did, timeout: 0.5) { [weak self] r in
            guard let self else { return }
            if let v = Self.oil(r, did: did) {
                self.oilDid = did; self.values["oil"] = v
                self.log("Température d'huile Audi trouvée (adresse \(did)) : \(Int(v)) °C.")
                self.isLive = true; self.poll()
            } else { self.tryOil(i + 1) }
        }
    }

    static func oil(_ r: String, did: String) -> Double? {
        let h = r.replacingOccurrences(of: " ", with: "").uppercased()
        guard let range = h.range(of: "62" + did),
              let end = h.index(range.upperBound, offsetBy: 4, limitedBy: h.endIndex),
              let raw = Int(h[range.upperBound..<end], radix: 16) else { return nil }
        let v = Double(raw) / 10 - 273.1
        return (v > -30 && v < 160) ? v : nil
    }

    private func poll() {
        guard isLive else { return }
        if queue.isEmpty {
            queue = fastPids.filter { !unsupported.contains($0) }
            var slow = slowPids.filter { !unsupported.contains($0) }
            if oilDid != nil { slow.append("HUILE") }
            if !slow.isEmpty { queue.append(slow[slowIndex % slow.count]); slowIndex += 1 }
            if queue.isEmpty { return }
        }
        let pid = queue.removeFirst()
        if pid == "HUILE", let od = oilDid {
            send("22" + od, timeout: 0.5) { [weak self] r in
                guard let self, self.isLive else { return }
                if let v = Self.oil(r, did: od) { self.values["oil"] = v }
                self.poll()
            }
            return
        }
        send("01" + pid + (fastReply ? "1" : ""), timeout: 0.8) { [weak self] r in
            guard let self, self.isLive else { return }
            if let b = Self.bytes(r, pid: pid), !b.isEmpty {
                self.apply(pid, b.map(Double.init))
            } else if self.fastReply && r.contains("?") {
                self.fastReply = false          // adaptateur trop ancien : on repasse en mode normal
                self.queue.insert(pid, at: 0)
            } else if r.contains("NO DATA") || r.contains("?") {
                self.unsupported.insert(pid)
                self.log("PID 01\(pid) non fourni par la voiture.")
            }
            self.poll()
        }
    }

    private func apply(_ pid: String, _ b: [Double]) {
        switch pid {
        case "0C" where b.count >= 2: values["rpm"] = (b[0] * 256 + b[1]) / 4
        case "0D": values["speed"] = b[0]
        case "05": values["water"] = b[0] - 40
        case "0F": values["iat"] = b[0] - 40
        case "11": values["thr"] = b[0] * 100 / 255
        case "0B": values["boost"] = (b[0] - baro) / 100   // pression collecteur → bar relatif
        case "04": values["load"] = b[0] * 100 / 255
        default: break
        }
    }

    // MARK: - Utilitaires

    /// "41 0C 1A F8" → [0x1A, 0xF8]
    static func bytes(_ resp: String, pid: String) -> [UInt8]? {
        let h = resp.replacingOccurrences(of: " ", with: "").uppercased()
        guard let r = h.range(of: "41" + pid) else { return nil }
        var out: [UInt8] = []
        var i = r.upperBound
        while let j = h.index(i, offsetBy: 2, limitedBy: h.endIndex), i < j {
            guard let v = UInt8(h[i..<j], radix: 16) else { break }
            out.append(v); i = j
        }
        return out
    }

    static func looksLikeOBD(_ name: String?) -> Bool {
        let n = (name ?? "").uppercased()
        return ["OBD", "ELM", "VGATE", "ICAR", "VLINK", "V-LINK", "VEEPEAK", "KONNWEI", "CARISTA", "LELINK"].contains { n.contains($0) }
    }

    private func reset() {
        timeoutWork?.cancel(); timeoutWork = nil
        pending = nil
        isLive = false
        peripheral = nil; writeChar = nil
        tcp?.stateUpdateHandler = nil
        tcp?.cancel(); tcp = nil
        unsupported = []; queue = []; slowIndex = 0; fastReply = true; oilDid = nil
    }

    private func log(_ m: String) {
        if let onLog { onLog(m) } else { pendingLogs.append(m) }
    }
}
