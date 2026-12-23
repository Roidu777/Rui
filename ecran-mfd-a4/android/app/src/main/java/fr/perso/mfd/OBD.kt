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
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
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
    var onDevices: ((List<BluetoothDevice>) -> Unit)? = null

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
    private val found = ArrayList<BluetoothDevice>()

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
        if (userStop) autoConnect() else { retries = 0; connecting(); reopen(true) }
    }

    fun startScan() {
        val a = adapter
        if (a == null || !a.isEnabled) { log("Activez le Bluetooth du boîtier / de la tablette."); return }
        if (scanning) return
        scanning = true
        found.clear()
        // Dernier adaptateur utilisé (invisible à la recherche s'il est déjà connecté) et adaptateurs classiques appairés.
        val last = prefs.getString("mac", null)
        if (last != null) found.add(a.getRemoteDevice(last))
        a.bondedDevices?.forEach { if (it.address != last && looksLikeOBD(it.name)) found.add(it) }
        val sc = a.bluetoothLeScanner
        log("Recherche d'adaptateurs OBD (5 s)… Contact mis ?")
        try { sc?.startScan(scanCb) } catch (e: Exception) { log("Recherche impossible : ${e.message}") }
        main.postDelayed({
            scanning = false
            try { sc?.stopScan(scanCb) } catch (_: Exception) {}
            val likely = found.filter { looksLikeOBD(it.name) || it.address == last }
            val list = likely.ifEmpty { found.toList() }
            if (list.isEmpty()) log("Aucun adaptateur trouvé. Contact mis ? S'il est en Wi-Fi, utilisez le bouton Wi-Fi." +
                if (Build.VERSION.SDK_INT < 31) " Android 11 et moins : la localisation doit aussi être activée." else "")
            onDevices?.invoke(list)
        }, 5000)
    }

    private val scanCb = object : ScanCallback() {
        override fun onScanResult(type: Int, r: ScanResult) {
            val d = r.device
            main.post { if (d.name != null && found.none { it.address == d.address }) found.add(d) }
        }
    }

    /** type : "ble" / "classic" mémorisé (reconnexion), sinon déduit de l'appareil. */
    fun connect(d: BluetoothDevice, type: String? = null) {
        close(); isUp = false
        userStop = false; retries = 0
        device = d
        // Type DUAL ou CLASSIC déjà appairé : liaison série classique ; sinon Bluetooth LE.
        val classic = if (type != null) type == "classic" else d.type == BluetoothDevice.DEVICE_TYPE_CLASSIC ||
            (d.type == BluetoothDevice.DEVICE_TYPE_DUAL && d.bondState == BluetoothDevice.BOND_BONDED)
        prefs.edit().putString("type", if (classic) "classic" else "ble").putString("mac", d.address).apply()
        name = d.name ?: d.address
        log("Connexion à $name…")
        connecting()
        if (classic) connectClassic(d) else connectBle(d, false)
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
        if (forget) prefs.edit().clear().apply()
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

    /** direct = false : Android attend tout seul que l'adaptateur Bluetooth LE réapparaisse (contact remis). */
    private fun reopen(direct: Boolean) {
        when (prefs.getString("type", null)) {
            "wifi" -> openWifi("192.168.0.10", 35000)
            "classic" -> device?.let { connectClassic(it) }
            "ble" -> device?.let { connectBle(it, !direct) }
        }
    }

    private fun close() {
        session++
        main.removeCallbacks(writeGuard)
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
                    g.discoverServices()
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
