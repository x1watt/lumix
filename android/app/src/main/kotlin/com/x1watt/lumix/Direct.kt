package com.x1watt.lumix

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.wifi.WpsInfo
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pDevice
import android.net.wifi.p2p.WifiP2pGroup
import android.net.wifi.p2p.WifiP2pInfo
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.net.NetworkInterface

/**
 * Wi-Fi Direct, for a camera that connects that way.
 *
 * The phone stays visible to nearby Wi-Fi Direct devices, so the camera can
 * pick it from its own list (that is how a Lumix does Wi-Fi Direct). It can
 * also open a group of its own with a fixed name and password, which a
 * camera joins like any access point. Either way the phone keeps its
 * normal Wi-Fi. What happens is told to Dart as events on `lumix/direct`:
 *
 *   {type: state, on}                     Wi-Fi Direct usable or not
 *   {type: me, name}                      how this phone is listed
 *   {type: peers, list: [{name, address, status}]}
 *   {type: link, formed, owner, ownerAddress, name, password, iface,
 *    localIp, clients, clientIps}         the group, or formed=false
 *   {type: log, line}
 */
@SuppressLint("MissingPermission")
class Direct(private val act: Activity) : EventChannel.StreamHandler {
    val permissionCode = 9

    private val main = Handler(Looper.getMainLooper())
    private val mgr = act.getSystemService(Context.WIFI_P2P_SERVICE) as WifiP2pManager?
    private var ch: WifiP2pManager.Channel? = null
    private var sink: EventChannel.EventSink? = null
    private var receiver: BroadcastReceiver? = null

    /** Keep looking for (and being visible to) devices. */
    private var looking = false
    private var hostName = ""
    private var hostPassword = ""
    private var pending: MethodChannel.Result? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) { sink = events }
    override fun onCancel(arguments: Any?) { sink = null }

    private fun emit(m: Map<String, Any?>) = main.post { sink?.success(m) }
    private fun log(line: String) = emit(mapOf("type" to "log", "line" to line))

    private val permissions: Array<String>
        get() = if (Build.VERSION.SDK_INT >= 33)
            arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES, Manifest.permission.ACCESS_FINE_LOCATION)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun allowed(): Boolean {
        // From Android 13 "nearby devices" is the one that counts.
        val need = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.NEARBY_WIFI_DEVICES
        else Manifest.permission.ACCESS_FINE_LOCATION
        return act.checkSelfPermission(need) == PackageManager.PERMISSION_GRANTED
    }

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "directStart" -> start(call, result)
            "directConnect" -> connect(call.argument<String>("address") ?: "", result)
            "directQuiet" -> { quiet(); result.success(null) }
            "directStop" -> { stop(); result.success(null) }
            else -> return false
        }
        return true
    }

    /**
     * Makes the phone visible and, with a `name`, opens its own group.
     * Errors: "unsupported", "denied".
     */
    private fun start(call: MethodCall, result: MethodChannel.Result) {
        if (mgr == null || !act.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI_DIRECT)) {
            return result.error("unsupported", "This phone has no Wi-Fi Direct.", null)
        }
        hostName = call.argument<String>("name") ?: ""
        hostPassword = call.argument<String>("password") ?: ""
        if (!allowed()) {
            pending = result
            act.requestPermissions(permissions, permissionCode)
            return
        }
        begin()
        result.success(null)
    }

    fun onPermissions() {
        val r = pending ?: return
        pending = null
        if (allowed()) { begin(); r.success(null) } else r.error("denied", "Permission refused.", null)
    }

    private fun begin() {
        val m = mgr ?: return
        if (ch == null) ch = m.initialize(act, Looper.getMainLooper()) { ch = null; log("Wi-Fi Direct channel lost") }
        if (receiver == null) {
            val f = IntentFilter().apply {
                addAction(WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_THIS_DEVICE_CHANGED_ACTION)
                addAction(WifiP2pManager.WIFI_P2P_DISCOVERY_CHANGED_ACTION)
            }
            receiver = object : BroadcastReceiver() {
                override fun onReceive(c: Context, i: Intent) = onEvent(i)
            }
            act.registerReceiver(receiver, f)
        }
        looking = true
        m.requestDeviceInfo(ch!!) { d -> if (d != null) emit(mapOf("type" to "me", "name" to d.deviceName)) }
        if (hostName.isNotEmpty()) host() else { look(); report() }
    }

    /** Our own group. An old one is dropped first, so name and password are ours. */
    private fun host() {
        val m = mgr ?: return
        val c = ch ?: return
        m.requestGroupInfo(c) { g ->
            if (g != null && g.isGroupOwner && g.networkName == hostName && g.passphrase == hostPassword) {
                log("group \"$hostName\" is already open")
                look(); report()
                return@requestGroupInfo
            }
            val create = {
                val config = WifiP2pConfig.Builder()
                    .setNetworkName(hostName)
                    .setPassphrase(hostPassword)
                    // Cameras of this age only know the 2.4 GHz band.
                    .setGroupOperatingBand(WifiP2pConfig.GROUP_OWNER_BAND_2GHZ)
                    .enablePersistentMode(false)
                    .build()
                m.createGroup(c, config, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() { log("opening group \"$hostName\""); look() }
                    override fun onFailure(reason: Int) {
                        log("could not open the group (${why(reason)}); staying visible only")
                        look()
                    }
                })
            }
            if (g != null) m.removeGroup(c, object : WifiP2pManager.ActionListener {
                override fun onSuccess() { main.postDelayed({ create() }, 500) }
                override fun onFailure(reason: Int) { create() }
            }) else create()
        }
    }

    /** Searching is also what makes the phone show up in the camera's list. */
    private fun look() {
        val m = mgr ?: return
        val c = ch ?: return
        if (!looking) return
        m.discoverPeers(c, object : WifiP2pManager.ActionListener {
            override fun onSuccess() {}
            override fun onFailure(reason: Int) {
                log("search for devices refused (${why(reason)})")
                main.postDelayed({ look() }, 3000)
            }
        })
    }

    private fun onEvent(i: Intent) {
        val m = mgr ?: return
        val c = ch ?: return
        when (i.action) {
            WifiP2pManager.WIFI_P2P_STATE_CHANGED_ACTION -> {
                val on = i.getIntExtra(WifiP2pManager.EXTRA_WIFI_STATE, -1) == WifiP2pManager.WIFI_P2P_STATE_ENABLED
                emit(mapOf("type" to "state", "on" to on))
            }
            WifiP2pManager.WIFI_P2P_PEERS_CHANGED_ACTION -> m.requestPeers(c) { list ->
                emit(mapOf("type" to "peers", "list" to list.deviceList.map {
                    mapOf("name" to it.deviceName, "address" to it.deviceAddress, "status" to status(it.status))
                }))
            }
            WifiP2pManager.WIFI_P2P_CONNECTION_CHANGED_ACTION -> report()
            WifiP2pManager.WIFI_P2P_THIS_DEVICE_CHANGED_ACTION ->
                m.requestDeviceInfo(c) { d -> if (d != null) emit(mapOf("type" to "me", "name" to d.deviceName)) }
            WifiP2pManager.WIFI_P2P_DISCOVERY_CHANGED_ACTION -> {
                val stopped = i.getIntExtra(WifiP2pManager.EXTRA_DISCOVERY_STATE, -1) ==
                    WifiP2pManager.WIFI_P2P_DISCOVERY_STOPPED
                // Android stops searching by itself after a while.
                if (stopped && looking) main.postDelayed({ look() }, 1000)
            }
        }
    }

    /** Tells Dart how the group stands now. */
    private fun report() {
        val m = mgr ?: return
        val c = ch ?: return
        m.requestConnectionInfo(c) { info: WifiP2pInfo? ->
            m.requestGroupInfo(c) { g: WifiP2pGroup? ->
                val formed = info?.groupFormed == true && g != null
                emit(mapOf(
                    "type" to "link",
                    "formed" to formed,
                    "owner" to (info?.isGroupOwner == true),
                    "ownerAddress" to (info?.groupOwnerAddress?.hostAddress ?: ""),
                    "name" to (g?.networkName ?: ""),
                    "password" to (if (g?.isGroupOwner == true) g.passphrase ?: "" else ""),
                    "iface" to (g?.`interface` ?: ""),
                    "localIp" to localIp(g?.`interface`),
                    "clients" to (g?.clientList?.map { it.deviceName.ifEmpty { it.deviceAddress } } ?: emptyList<String>()),
                    "clientIps" to (g?.clientList?.mapNotNull { clientIp(it) } ?: emptyList<String>()),
                ))
            }
        }
    }

    /** A member's address, where Android tells it (newer versions do). */
    private fun clientIp(d: WifiP2pDevice): String? = runCatching {
        (d.javaClass.getMethod("getIpAddress").invoke(d) as? java.net.InetAddress)?.hostAddress
    }.getOrNull()

    /** This phone's address on the group's interface. */
    private fun localIp(iface: String?): String {
        if (iface.isNullOrEmpty()) return ""
        return runCatching {
            NetworkInterface.getByName(iface)?.inetAddresses?.toList()
                ?.firstOrNull { it is Inet4Address }?.hostAddress
        }.getOrNull() ?: ""
    }

    /** The phone asks a device from the list (the camera then asks its owner). */
    private fun connect(address: String, result: MethodChannel.Result) {
        val m = mgr
        val c = ch
        if (m == null || c == null) return result.error("off", "Wi-Fi Direct is not started.", null)
        val config = WifiP2pConfig().apply {
            deviceAddress = address
            wps.setup = WpsInfo.PBC
            // Let the camera own the group when the two negotiate.
            groupOwnerIntent = 0
        }
        m.connect(c, config, object : WifiP2pManager.ActionListener {
            override fun onSuccess() { log("asked $address to connect"); result.success(true) }
            override fun onFailure(reason: Int) {
                log("could not ask $address (${why(reason)})")
                result.success(false)
            }
        })
    }

    /** The camera is found: stop searching, it only slows the link down. */
    private fun quiet() {
        looking = false
        val c = ch ?: return
        mgr?.stopPeerDiscovery(c, null)
    }

    fun stop() {
        looking = false
        val m = mgr
        val c = ch
        if (m != null && c != null) {
            m.stopPeerDiscovery(c, null)
            m.cancelConnect(c, null)
            m.removeGroup(c, null)
        }
        receiver?.let { runCatching { act.unregisterReceiver(it) } }
        receiver = null
        emit(mapOf("type" to "link", "formed" to false))
    }

    private fun why(reason: Int) = when (reason) {
        WifiP2pManager.P2P_UNSUPPORTED -> "not supported"
        WifiP2pManager.BUSY -> "busy"
        WifiP2pManager.ERROR -> "error"
        else -> "reason $reason"
    }

    private fun status(s: Int) = when (s) {
        WifiP2pDevice.CONNECTED -> "connected"
        WifiP2pDevice.INVITED -> "invited"
        WifiP2pDevice.FAILED -> "failed"
        WifiP2pDevice.AVAILABLE -> "available"
        else -> "unavailable"
    }
}
