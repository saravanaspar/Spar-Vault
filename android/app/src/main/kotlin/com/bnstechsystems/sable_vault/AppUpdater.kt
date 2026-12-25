package com.bnstechsystems.sable_vault

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Hands an update that Dart already checked to Android's installer. Android
 * asks the user, and refuses a package signed with another key than this app.
 */
class AppUpdater(private val activity: Activity) {
    private var waiting: MethodChannel.Result? = null

    fun install(path: String, result: MethodChannel.Result) {
        if (waiting != null) { result.error("busy", "An update is already being installed.", null); return }
        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}")))
            result.success("permission")
            return
        }
        val file = File(path).canonicalFile
        require(file.isFile && file.parentFile == File(activity.cacheDir, "updates").canonicalFile)
        waiting = result
        current = this
        Thread {
            try { commit(file) } catch (_: Exception) { activity.runOnUiThread { finish(null) } }
        }.start()
    }

    private fun commit(file: File) {
        val installer = activity.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(activity.packageName)
        params.setSize(file.length())
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite("update", 0, file.length()).use { output ->
                    file.inputStream().use { it.copyTo(output) }
                    session.fsync(output)
                }
                // The installer adds its answer to this intent, so it must be mutable.
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                val status = Intent(activity, UpdateStatusReceiver::class.java)
                session.commit(PendingIntent.getBroadcast(activity, id, status, flags).intentSender)
            }
        } catch (error: Exception) {
            installer.abandonSession(id)
            throw error
        }
    }

    @Suppress("DEPRECATION")
    private fun onStatus(intent: Intent) {
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> try {
                activity.startActivity(intent.getParcelableExtra(Intent.EXTRA_INTENT)!!)
            } catch (_: Exception) { finish(null) }
            PackageInstaller.STATUS_SUCCESS -> finish("installed")
            PackageInstaller.STATUS_FAILURE_ABORTED -> finish("cancelled")
            else -> finish(null)
        }
    }

    private fun finish(outcome: String?) {
        val result = waiting ?: return
        waiting = null
        current = null
        if (outcome == null) result.error("failed", "Android could not install the update.", null) else result.success(outcome)
    }

    fun dispose() { waiting = null; if (current === this) current = null }

    companion object {
        private var current: AppUpdater? = null
        fun report(intent: Intent) { current?.onStatus(intent) }
    }
}

/** Not exported: only this app's own installer session can reach it. */
class UpdateStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) = AppUpdater.report(intent)
}
