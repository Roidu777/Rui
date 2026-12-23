package fr.perso.mfd

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothSocket
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Liaison avec l'adaptateur ELM327 : Bluetooth LE, Bluetooth « classique » (Android le permet, contrairement
 * à l'iPhone) ou Wi-Fi (192.168.0.10:35000).
 *
 * L'app ne fait que transporter les octets : tout le dialogue OBD (commandes, décodage, huile, diagnostic…)
 * est fait par la page index.html, exactement comme dans la version web. Ici : connexion, reconnexion
 * automatique quand l'adaptateur revient (contact remis), envoi et réception.
 * Tout tourne sur le fil principal, sauf les lectures / écritures réseau.
 */
@SuppressLint("MissingPermission")
object OBD {
    var onData: ((String) -> Unit)? = null              // octets reçus de l'adaptateur
    var onLink: ((Boolean, String) -> Unit)? = null     // liaison ouverte (nom) / perdue (raison)
    var onConnecting: (() -> Unit)? = null
    var onLog: ((String) -> Unit)? = null
    var onScan: ((Boolean, String?) -> Unit)? = null    // recherche en cours / terminée (et pourquoi rien n'a été trouvé)
    var onDevices: ((List<BluetoothDevice>, Boolean) -> Unit)? = null      // false : aucun ne ressemble à un adaptateur OBD

    var isUp = false
        private set
    var isConnecting = false
        private set
    var name = ""
        private set

    private lateinit var ctx: Context
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var adapter: BluetoothAdapter? = null

    // Bluetooth LE
    private var gatt: BluetoothGatt? = null
    private var device: BluetoothDevice? = null
    private var writeChar: BluetoothGattCharacteristic? = null
    private val writeQueue = ArrayDeque<ByteArray>()
    private var writing = false
    // Bluetooth classique ou Wi-Fi : un flux d'octets
    private var stream: OutputStream? = null
    private var closer: (() -> Unit)? = null

    private var userStop = true
    private var session = 0      // change à chaque (re)connexion : ignore ce qui vient d'une ancienne liaison
    private var retries = 0
    private var scanning = false
    private var scanStop = 0L    // fin prévue de la recherche
    private var watching = false // guette le retour de l'adaptateur Bluetooth LE
    private val found = ArrayList<BluetoothDevice>()
    private val seen = HashMap<String, String>()     // appareils vraiment vus pendant la recherche : adresse → nom

    private val SPP = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")
    private val CCCD = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    private val PREFERRED = listOf("fff0", "ffe0", "18f0", "ae00", "ffb0").map {
        UUID.fromString("0000$it-0000-1000-8000-00805f9b34fb")
    } + listOf(
        UUID.fromString("e7810a71-73ae-499d-8c15-faa9aef0c3f2"),
        UUID.fromString("49535343-fe7d-4ae5-8fa9-9fafd205e455"),
        UUID.fromString("6e400001-b5a3-f393-e0a9-e50e24dcca9e"),
    )

    fun init(c: Context) {
        ctx = c.applicationContext
        adapter = (ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    }

    private val prefs get() = ctx.getSharedPreferences("mfd", Context.MODE_PRIVATE)

    /** Le dernier adaptateur utilisé était en Wi-Fi. */
    val usesWifi get() = prefs.getString("type", null) == "wifi"
    /** Bluetooth allumé, éteint, ou absent (null). */
    val bluetoothOn: Boolean? get() = adapter?.isEnabled

    // ---------------------------------------------------------------- API

    /** Reconnexion au dernier adaptateur utilisé (au lancement de l'app). */
    fun autoConnect() {
        if (isUp || isConnecting) return
        when (prefs.getString("type", null)) {
            "wifi" -> connectWifi()
            "ble", "classic" -> {
                val a = adapter ?: return
                if (!a.isEnabled) { log("Bluetooth éteint : connexion automatique dès qu'il sera activé."); return }
                val mac = prefs.getString("mac", null) ?: return
                connect(a.getRemoteDevice(mac), prefs.getString("type", null))
            }
        }
    }

    /** Bluetooth activé (parfois bien après le lancement, au démarrage d'un boîtier) ou coupé dans les réglages Android. */
    fun bluetoothChanged(on: Boolean) {
        if (prefs.getString("type", null) == "wifi") return
        if (!on) { if (isUp || isConnecting) { log("Bluetooth éteint."); lost() }; return }
        if (isUp) return
        if (userStop) autoConnect() else { retries = 0; connecting(); reopen(false) }
    }

    fun startScan() {
        val a = adapter ?: return
        if (scanning) return
        stopWatch()
        scanning = true
        found.clear(); seen.clear()
        // Dernier adaptateur utilisé (invisible à la recherche s'il est déjà connecté) et adaptateurs classiques appairés.
        val last = prefs.getString("mac", null)
        if (last != null) found.add(a.getRemoteDevice(last))
        a.bondedDevices?.forEach { if (it.address != last && looksLikeOBD(it.name)) found.add(it) }
        log("Recherche d'adaptateurs OBD (5 s)… Contact mis ?")
        onScan?.invoke(true, null)
        try { a.bluetoothLeScanner?.startScan(null, fast, scanCb) } catch (e: Exception) { log("Recherche impossible : ${e.message}") }
        scanStop = SystemClock.uptimeMillis() + 5000
        main.postAtTime(scanEnd, scanStop)
    }

    /** Recherche rapide : par défaut, Android n'écoute qu'une petite partie du temps et peut rater l'adaptateur. */
    private val fast = ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()

    private val scanEnd: Runnable = Runnable {
        scanning = false
        try { adapter?.bluetoothLeScanner?.stopScan(scanCb) } catch (_: Exception) {}
        val last = prefs.getString("mac", null)
        val likely = found.filter { looksLikeOBD(nameOf(it)) || it.address == last }
        if (found.isEmpty()) { onScan?.invoke(false, whyNotFound()); return@Runnable }
        onScan?.invoke(false, null)
        val only = likely.singleOrNull()       // un seul adaptateur OBD en vue : pas de liste à un seul choix
        if (only != null && only.address in seen) connect(only) else onDevices?.invoke(likely.ifEmpty { found.toList() }, likely.isNotEmpty())
    }

    fun whyNotFound() = "Aucun adaptateur OBD trouvé.\n\n• Contact mis, adaptateur bien enfoncé ?\n" +
        "• Une autre app OBD, ici ou sur le téléphone, garde-t-elle l'adaptateur ? Fermez-la.\n" +
        (if (locationOff()) "• Allumez la localisation de cet appareil : son Android en a besoin pour la recherche.\n" else "") +
        "• Adaptateur Wi-Fi : RÉGLAGES → CONNEXION WI-FI.\n• Ancien Bluetooth : appairez-le d'abord dans les paramètres Android."

    /** Nom d'un appareil : donné par Android, par son annonce Bluetooth, ou gardé de la dernière connexion. */
    private fun nameOf(d: BluetoothDevice): String? = d.name ?: seen[d.address]
        ?: if (d.address == prefs.getString("mac", null)) prefs.getString("name", null) else null

    /** Ligne de la liste où l'on choisit l'adaptateur. */
    fun label(d: BluetoothDevice) = (nameOf(d) ?: d.address) +
        if (d.address == prefs.getString("mac", null) && d.address !in seen) " (dernier utilisé)" else ""

    /** Android 11 et moins : pas de résultat de recherche Bluetooth quand la localisation est éteinte. */
    private fun locationOff(): Boolean {
        if (Build.VERSION.SDK_INT >= 31) return false
        val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as? LocationManager ?: return false
        return try { !lm.isProviderEnabled(LocationManager.GPS_PROVIDER) && !lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) }
               catch (_: Exception) { false }
    }

    private val scanCb: ScanCallback = object : ScanCallback() {
        override fun onScanResult(type: Int, r: ScanResult) {
            val d = r.device
            val n = d.name ?: r.scanRecord?.deviceName ?: return
            main.post {
                if (!scanning) return@post
                seen[d.address] = n
                if (found.none { it.address == d.address }) found.add(d)
                // Un adaptateur OBD est là : inutile d'attendre les 5 secondes, on laisse juste le temps d'en voir un second.
                val soon = SystemClock.uptimeMillis() + 1200
                if (looksLikeOBD(n) && soon < scanStop) { scanStop = soon; main.removeCallbacks(scanEnd); main.postAtTime(scanEnd, soon) }
            }
        }

        override fun onScanFailed(code: Int) { log("Recherche Bluetooth refusée par Android (code $code) : éteignez puis rallumez le Bluetooth.") }
    }

    /** type : "ble" / "classic" mémorisé (reconnexion), sinon déduit de l'appareil. */
    fun connect(d: BluetoothDevice, type: String? = null) {
        close(); isUp = false
        userStop = false; retries = 0
        device = d
        // Type DUAL ou CLASSIC déjà appairé : liaison série classique ; sinon Bluetooth LE.
        val classic = if (type != null) type == "classic" else d.type == BluetoothDevice.DEVICE_TYPE_CLASSIC ||
            (d.type == BluetoothDevice.DEVICE_TYPE_DUAL && d.bondState == BluetoothDevice.BOND_BONDED)
        val known = nameOf(d)
        name = known ?: d.address
        prefs.edit().putString("type", if (classic) "classic" else "ble").putString("mac", d.address).putString("name", known).apply()
        log("Connexion à $name…")
        connecting()
        if (classic) connectClassic(d) else if (type == null) connectBle(d, false) else {
            if (locationOff()) log("Localisation éteinte : allumez-la dans les paramètres Android si l'adaptateur tarde à revenir.")
            watch(d)
        }
    }

    fun connectWifi() {
        close(); isUp = false
        userStop = false; retries = 0
        prefs.edit().putString("type", "wifi").apply()
        name = "adaptateur Wi-Fi"
        connecting()
        openWifi("192.168.0.10", 35000)
    }

    /** forget = true : oublie aussi l'adaptateur (plus de reconnexion automatique). */
    fun disconnect(forget: Boolean) {
        userStop = true
        if (forget) prefs.edit().remove("type").remove("mac").remove("name").apply()   // les autres réglages de l'app restent
        close()
        isConnecting = false
        if (isUp) { isUp = false; onLink?.invoke(false, "Déconnecté.") }
    }

    /** Demandé par la page quand l'adaptateur ne répond plus : on referme la liaison et on la rouvre. */
    fun reconnect() {
        if (userStop) return
        log("Réinitialisation de la liaison…")
        close(); isUp = false
        connecting()
        reopen(true)
    }

    /** Envoi d'une commande de la page vers l'adaptateur. */
    fun write(text: String) {
        val data = text.toByteArray(Charsets.US_ASCII)
        val out = stream
        if (out != null) { io.execute { try { out.write(data); out.flush() } catch (_: Exception) {} }; return }
        if (gatt == null || writeChar == null) return
        var i = 0
        while (i < data.size) { writeQueue.addLast(data.copyOfRange(i, minOf(i + 20, data.size))); i += 20 }   // paquets BLE de 20 octets
        drain()
    }

    // ---------------------------------------------------------------- État commun

    private fun connecting() { isConnecting = true; onConnecting?.invoke() }

    private fun up() {
        isConnecting = false; isUp = true; retries = 0
        // Échanges Bluetooth plus rapprochés : valeurs bien plus fluides (réglage « économie » d'Android sinon).
        try { gatt?.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH) } catch (_: Exception) {}
        log("Adaptateur connecté.")
        onLink?.invoke(true, name)
    }

    /** Adaptateur éteint (contact coupé), hors de portée ou liaison coupée : on réessaie tout seul. */
    private fun lost() {
        val wasUp = isUp
        close()
        isUp = false
        isConnecting = !userStop
        if (userStop) return
        if (wasUp || retries == 0) onLink?.invoke(false, "Adaptateur perdu : reconnexion automatique dès qu'il revient…")
        retries++
        val my = session
        main.postDelayed({ if (my == session && !userStop && !isUp) reopen(retries <= 1) }, if (retries < 5) 3000L else 10000L)
    }

    /** direct = false : on attend que l'adaptateur Bluetooth LE réapparaisse (contact remis). */
    private fun reopen(direct: Boolean) {
        when (prefs.getString("type", null)) {
            "wifi" -> openWifi("192.168.0.10", 35000)
            "classic" -> device?.let { connectClassic(it) }
            "ble" -> device?.let { if (direct) connectBle(it, false) else watch(it) }
        }
    }

    private fun close() {
        session++
        main.removeCallbacks(writeGuard)
        stopWatch()
        gatt?.let { try { it.disconnect(); it.close() } catch (_: Exception) {} }
        gatt = null; writeChar = null; writeQueue.clear(); writing = false
        closer?.invoke(); closer = null; stream = null
    }

    // ---------------------------------------------------------------- Wi-Fi

    private fun openWifi(host: String, port: Int) {
        if (retries == 0) log("Connexion Wi-Fi à $host:$port… (l'appareil doit être sur le Wi-Fi de l'adaptateur)")
        close()
        val my = session
        io.execute {
            try {
                // Utilise le Wi-Fi même s'il n'a pas Internet (sinon Android passe par la 4G).
                val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                @Suppress("DEPRECATION")
                val wifi = cm.allNetworks.firstOrNull {
                    cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
                }
                val s = wifi?.socketFactory?.createSocket() ?: Socket()
                s.connect(InetSocketAddress(host, port), 4000)
                s.tcpNoDelay = true
                startStream(my, s.getInputStream(), s.getOutputStream()) { try { s.close() } catch (_: Exception) {} }
            } catch (e: Exception) {
                main.post {
                    if (my != session) return@post
                    if (host == "192.168.0.10") openWifi("192.168.1.10", port)   // autre adresse courante
                    else { if (retries == 0) log("Adaptateur Wi-Fi injoignable : ${e.message}"); lost() }
                }
            }
        }
    }

    // ---------------------------------------------------------------- Bluetooth classique (SPP)

    private fun connectClassic(d: BluetoothDevice) {
        close()
        val my = session
        io.execute {
            try {
                adapter?.cancelDiscovery()
                val s: BluetoothSocket = try {
                    val first = d.createRfcommSocketToServiceRecord(SPP)
                    try { first.connect(); first } catch (e: Exception) { try { first.close() } catch (_: Exception) {}; throw e }
                } catch (e: Exception) {
                    d.createInsecureRfcommSocketToServiceRecord(SPP).also { it.connect() }   // beaucoup d'ELM327 bon marché
                }
                startStream(my, s.inputStream, s.outputStream) { try { s.close() } catch (_: Exception) {} }
            } catch (e: Exception) {
                main.post { if (my == session) { if (retries == 0) log("Échec Bluetooth classique : ${e.message}"); lost() } }
            }
        }
    }

    /** Lecture d'un flux (classique ou Wi-Fi) sur un fil dédié. */
    private fun startStream(my: Int, input: InputStream, output: OutputStream, close: () -> Unit) {
        main.post {
            if (my != session) { close(); return@post }
            stream = output; closer = close
            up()
        }
        Thread {
            val buf = ByteArray(1024)
            try {
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    val str = String(buf, 0, n, Charsets.US_ASCII)
                    main.post { if (my == session) onData?.invoke(str) }
                }
            } catch (_: Exception) {}
            main.post { if (my == session) { log("Liaison coupée."); lost() } }
        }.start()
    }

    // ---------------------------------------------------------------- Bluetooth LE

    private fun connectBle(d: BluetoothDevice, auto: Boolean) {
        close()
        gatt = if (Build.VERSION.SDK_INT >= 23) d.connectGatt(ctx, auto, gattCb, BluetoothDevice.TRANSPORT_LE)
               else d.connectGatt(ctx, auto, gattCb)
    }

    /**
     * Attend l'adaptateur Bluetooth LE. Android l'attend de son côté (« autoConnect »), mais après un redémarrage il a oublié
     * le type d'adresse des adaptateurs non appairés et peut ne jamais les retrouver : une recherche rapide le guette donc
     * aussi, et la connexion se fait dès qu'elle le voit.
     */
    private fun watch(d: BluetoothDevice) {
        connectBle(d, true)
        val my = session
        watching = true
        try { adapter?.bluetoothLeScanner?.startScan(null, fast, watchCb) } catch (_: Exception) {}
        main.postDelayed({ if (my == session && watching && !isUp) watch(d) }, 60000)   // recherche relancée : Android bride les longues
    }

    private fun stopWatch() {
        if (!watching) return
        watching = false
        try { adapter?.bluetoothLeScanner?.stopScan(watchCb) } catch (_: Exception) {}
    }

    private val watchCb: ScanCallback = object : ScanCallback() {
        override fun onScanResult(type: Int, r: ScanResult) {
            main.post { if (watching && !isUp && r.device.address == device?.address) connectBle(r.device, false) }
        }
    }

    private fun drain() {
        val g = gatt ?: return
        val w = writeChar ?: return
        if (writing || writeQueue.isEmpty()) return
        val chunk = writeQueue.removeFirst()
        val type = if (w.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0)
            BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE else BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        writing = true
        val ok = if (Build.VERSION.SDK_INT >= 33) {
            g.writeCharacteristic(w, chunk, type) == BluetoothStatusCodes.SUCCESS
        } else {
            @Suppress("DEPRECATION")
            w.writeType = type
            @Suppress("DEPRECATION")
            w.value = chunk
            @Suppress("DEPRECATION")
            g.writeCharacteristic(w)
        }
        if (!ok) { writing = false; writeQueue.addFirst(chunk); main.postDelayed({ drain() }, 15) }
        else main.postDelayed(writeGuard, 300)   // au cas où la confirmation d'envoi n'arrive jamais
    }

    private val writeGuard = Runnable { if (writing) { writing = false; drain() } }

    private val gattCb = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) {
            main.post {
                if (g != gatt) return@post
                if (state == BluetoothProfile.STATE_CONNECTED) {
                    if (retries == 0) log("Connecté, préparation…")
                    stopWatch()
                    g.discoverServices()
                    main.postDelayed({ if (g == gatt && !isUp) { log("Préparation trop longue, nouvel essai…"); lost() } }, 12000)
                } else if (state == BluetoothProfile.STATE_DISCONNECTED) {
                    if (isUp) log("Adaptateur Bluetooth déconnecté.")
                    lost()
                }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            main.post {
                if (g != gatt) return@post
                if (status != BluetoothGatt.GATT_SUCCESS) { log("Services Bluetooth illisibles ($status), nouvel essai…"); lost(); return@post }
                val services = g.services.sortedBy { s -> PREFERRED.indexOf(s.uuid).let { if (it < 0) 99 else it } }
                for (s in services) {
                    val n = s.characteristics.firstOrNull {
                        it.properties and (BluetoothGattCharacteristic.PROPERTY_NOTIFY or BluetoothGattCharacteristic.PROPERTY_INDICATE) != 0
                    }
                    val w = s.characteristics.firstOrNull {
                        it.properties and (BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE) != 0
                    }
                    if (n != null && w != null) {
                        writeChar = w
                        g.setCharacteristicNotification(n, true)
                        val desc = n.getDescriptor(CCCD)
                        if (desc == null) { main.postDelayed({ if (g == gatt) up() }, 300); return@post }
                        val v = if (n.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0)
                            BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE else BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
                        if (Build.VERSION.SDK_INT >= 33) g.writeDescriptor(desc, v)
                        else {
                            @Suppress("DEPRECATION")
                            desc.value = v
                            @Suppress("DEPRECATION")
                            g.writeDescriptor(desc)
                        }
                        return@post   // suite dans onDescriptorWrite
                    }
                }
                if (retries > 0) { lost(); return@post }   // adaptateur déjà utilisé : liste incomplète, on réessaie
                log("Cet appareil ne ressemble pas à un adaptateur ELM327 : choisissez-en un autre.")
                disconnect(true)
            }
        }

        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            main.postDelayed({ if (g == gatt && !isUp) up() }, 200)
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            main.post { if (g == gatt) { main.removeCallbacks(writeGuard); writing = false; drain() } }
        }

        @Deprecated("Android 12 et moins")
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
            @Suppress("DEPRECATION")
            val v = c.value ?: return
            val str = String(v, Charsets.US_ASCII)
            main.post { if (g == gatt) onData?.invoke(str) }
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            val str = String(value, Charsets.US_ASCII)
            main.post { if (g == gatt) onData?.invoke(str) }
        }
    }

    fun looksLikeOBD(name: String?): Boolean {
        val n = (name ?: "").uppercase()
        return listOf("OBD", "ELM", "VGATE", "ICAR", "VLINK", "V-LINK", "VEEPEAK", "KONNWEI", "CARISTA", "LELINK").any { n.contains(it) }
    }

    private fun log(m: String) { main.post { onLog?.invoke(m) } }
}
