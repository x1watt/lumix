package com.x1watt.lumix

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executor

/**
 * Installing a newer version of this app from a downloaded APK, through
 * Android's package installer. Android asks the person to confirm; once
 * this app has updated itself that way, later updates may go through
 * without the question (Android 12+).
 */
class Updater(private val act: Activity, private val io: Executor) {
    private val main = Handler(Looper.getMainLooper())
    private val action = "com.x1watt.lumix.INSTALL_STATUS"
    private var receiver: BroadcastReceiver? = null
    private var pending: MethodChannel.Result? = null

    val version: String
        get() = act.packageManager.getPackageInfo(act.packageName, 0).versionName ?: ""

    /**
     * Hands [path] to the installer. Answers "confirm" when Android asks
     * the person, "done" when it installed (the app restarts then), or an
     * error with Android's reason.
     */
    fun install(path: String, result: MethodChannel.Result) {
        if (pending != null) return result.error("busy", "An install is running.", null)
        pending = result
        listen()
        io.execute {
            try {
                val installer = act.packageManager.packageInstaller
                val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
                params.setAppPackageName(act.packageName)
                if (Build.VERSION.SDK_INT >= 31) {
                    params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                }
                val id = installer.createSession(params)
                installer.openSession(id).use { session ->
                    val file = File(path)
                    session.openWrite("lumix.apk", 0, file.length()).use { out ->
                        file.inputStream().use { it.copyTo(out) }
                        session.fsync(out)
                    }
                    val intent = Intent(action).setPackage(act.packageName)
                    val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                        (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                    session.commit(PendingIntent.getBroadcast(act, id, intent, flags).intentSender)
                }
            } catch (e: Exception) {
                answer { it.error("failed", e.message ?: "The update could not be installed.", null) }
            }
        }
    }

    private fun answer(f: (MethodChannel.Result) -> Unit) = main.post {
        val r = pending ?: return@post
        pending = null
        f(r)
    }

    private fun listen() {
        if (receiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                when (i.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                    PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                        @Suppress("DEPRECATION")
                        val confirm = i.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                        if (confirm != null) act.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        answer { it.success("confirm") }
                    }
                    PackageInstaller.STATUS_SUCCESS -> answer { it.success("done") }
                    else -> {
                        val why = i.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "The update was not installed."
                        answer { it.error("failed", why, null) }
                    }
                }
            }
        }
        receiver = r
        if (Build.VERSION.SDK_INT >= 33) act.registerReceiver(r, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        else act.registerReceiver(r, IntentFilter(action))
    }

    fun stop() {
        receiver?.let { runCatching { act.unregisterReceiver(it) } }
        receiver = null
    }
}
