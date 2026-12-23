package com.x1watt.lumix

import android.Manifest
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * The `lumix/device` channel: joining the camera's hotspot, keeping this
 * app's traffic on it (it has no internet, so Android would otherwise send
 * it over mobile data), and putting downloaded files in the gallery.
 */
class MainActivity : FlutterActivity() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var callback: ConnectivityManager.NetworkCallback? = null

    private val cm get() = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lumix/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scanWifi" -> scanWifi(result)
                    "joinCamera" -> joinCamera(call, result)
                    "useCurrentWifi" -> result.success(useCurrentWifi())
                    "leaveCamera" -> { leaveCamera(); result.success(null) }
                    "keep" -> keep(call, result)
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        leaveCamera()
        super.onDestroy()
    }

    // ---- the list of nearby Wi-Fi networks ----

    private var scanResult: MethodChannel.Result? = null
    private val scanPermissionCode = 7

    // Scan results need the location permission on every Android version.
    private val scanPermission = Manifest.permission.ACCESS_FINE_LOCATION

    /**
     * Nearby networks: [{ssid, level, secure, freq}], strongest first, one per
     * name. Asks for the permission first if needed. A fresh scan is started;
     * Android limits how often, so the last results are used when it refuses.
     * Errors: "denied" (permission refused), "location_off" (no results
     * with Location switched off).
     */
    private fun scanWifi(result: MethodChannel.Result) {
        if (scanResult != null) return result.error("busy", "a scan is running", null)
        scanResult = result
        if (checkSelfPermission(scanPermission) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(scanPermission, Manifest.permission.ACCESS_COARSE_LOCATION), scanPermissionCode)
            return
        }
        startScan()
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, perms, grants)
        if (code != scanPermissionCode) return
        // Only "approximate" granted is not enough for scan results.
        if (checkSelfPermission(scanPermission) == PackageManager.PERMISSION_GRANTED) startScan()
        else finishScan(error = "denied")
    }

    private fun startScan() {
        // With Location switched off Android returns an empty list, silently.
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        if (!lm.isLocationEnabled) return finishScan(error = "location_off")
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                runCatching { unregisterReceiver(this) }
                finishScan()
            }
        }
        registerReceiver(receiver, IntentFilter(WifiManager.SCAN_RESULTS_AVAILABLE_ACTION))
        @Suppress("DEPRECATION")
        val started = wifi.startScan()
        if (!started) {
            // Throttled (four scans in two minutes): the last results stand.
            runCatching { unregisterReceiver(receiver) }
            finishScan()
            return
        }
        // A scan normally answers within a few seconds; never wait longer.
        main.postDelayed({
            if (scanResult != null) {
                runCatching { unregisterReceiver(receiver) }
                finishScan()
            }
        }, 10_000)
    }

    private fun finishScan(error: String? = null) {
        val result = scanResult ?: return
        scanResult = null
        if (error != null) return result.error(error, error, null)
        try {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val best = HashMap<String, android.net.wifi.ScanResult>()
            for (r in wifi.scanResults) {
                @Suppress("DEPRECATION")
                val name = r.SSID ?: continue
                if (name.isEmpty()) continue
                val prev = best[name]
                if (prev == null || r.level > prev.level) best[name] = r
            }
            val list = best.values.sortedByDescending { it.level }.map {
                @Suppress("DEPRECATION")
                mapOf(
                    "ssid" to it.SSID,
                    "level" to it.level,
                    "freq" to it.frequency,
                    "secure" to listOf("WPA", "WEP", "SAE", "PSK").any { k -> it.capabilities.contains(k) },
                )
            }
            result.success(list)
        } catch (e: SecurityException) {
            result.error("denied", e.message, null)
        }
    }

    // ---- joining the camera ----

    /** Asks Android for the camera's Wi-Fi; it shows its own dialog the first time. */
    private fun joinCamera(call: MethodCall, result: MethodChannel.Result) {
        val ssid = call.argument<String>("ssid") ?: ""
        val password = call.argument<String>("password") ?: ""
        leaveCamera()
        val spec = WifiNetworkSpecifier.Builder().setSsid(ssid).apply {
            if (password.isNotEmpty()) setWpa2Passphrase(password)
        }.build()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(spec)
            .build()
        var answered = false
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                cm.bindProcessToNetwork(network)
                main.post { if (!answered) { answered = true; result.success(true) } }
            }
            override fun onUnavailable() {
                main.post { if (!answered) { answered = true; result.success(false) } }
            }
            override fun onLost(network: Network) {
                cm.bindProcessToNetwork(null)
            }
        }
        callback = cb
        // Android gives up by itself after the timeout and calls onUnavailable.
        cm.requestNetwork(request, cb, 60_000)
    }

    /** The phone already joined the camera in the system settings: use that Wi-Fi. */
    private fun useCurrentWifi(): Boolean {
        for (n in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(n) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                return cm.bindProcessToNetwork(n)
            }
        }
        return false
    }

    private fun leaveCamera() {
        cm.bindProcessToNetwork(null)
        callback?.let { runCatching { cm.unregisterNetworkCallback(it) } }
        callback = null
    }

    /** Copies a downloaded file into the gallery, off the main thread. */
    private fun keep(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: return result.error("args", "no path", null)
        val name = call.argument<String>("name") ?: File(path).name
        val mime = call.argument<String>("mime") ?: "image/jpeg"
        val video = call.argument<Boolean>("video") ?: false
        val taken = call.argument<Number>("taken")?.toLong()
        io.execute {
            try {
                val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                                 else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                val folder = (if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES) + "/Lumix"
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                    if (taken != null) put(MediaStore.MediaColumns.DATE_TAKEN, taken)
                }
                val uri = contentResolver.insert(collection, values)
                    ?: throw IllegalStateException("the gallery refused $name")
                contentResolver.openOutputStream(uri).use { out ->
                    File(path).inputStream().use { it.copyTo(out!!) }
                }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                main.post { result.success("$folder/$name") }
            } catch (e: Exception) {
                main.post { result.error("keep", e.message, null) }
            }
        }
    }
}
