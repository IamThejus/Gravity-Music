package com.iamthejus.gravitymusic

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    private val channel = "com.saragama/battery"
    private val installerChannel = "com.saragama/installer"
    private val systemSettingsChannel = "com.saragama/system_settings"
    private val noticesChannelName = "com.saragama/notices"
    private var noticesChannel: MethodChannel? = null
    private var pendingPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        configureNotices(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isIgnoringBatteryOptimizations" ->
                        result.success(isIgnoringBatteryOptimizations())
                    "requestIgnoreBatteryOptimizations" -> {
                        requestIgnoreBatteryOptimizations()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // ── In-app updater: install the downloaded APK ──────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, installerChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "canInstallPackages" -> result.success(canInstallPackages())
                    "openInstallPermissionSettings" -> {
                        openInstallPermissionSettings()
                        result.success(null)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrEmpty()) {
                            result.error("no_path", "APK path missing", null)
                        } else {
                            try {
                                installApk(path)
                                result.success(null)
                            } catch (e: Exception) {
                                result.error("install_failed", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // ── System settings we can't change ourselves ───────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, systemSettingsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openAccessibilitySettings" -> {
                        openAccessibilitySettings()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    // ── Update / service-message notifications (Notices.kt) ─────────────────
    private fun configureNotices(flutterEngine: FlutterEngine) {
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, noticesChannelName)
        noticesChannel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "configure" -> {
                    Notices.configure(
                        applicationContext,
                        call.argument<Boolean>("updates") ?: true,
                        call.argument<Boolean>("service") ?: true,
                        call.argument<String>("ignoredVersion"),
                        call.argument<List<String>>("statusUrls") ?: emptyList(),
                    )
                    result.success(null)
                }
                "markSeen" -> {
                    Notices.markSeen(applicationContext,
                        call.argument<String>("statusId"),
                        call.argument<String>("updateVersion"))
                    result.success(null)
                }
                "isAllowed" -> result.success(Notices.allowed(this))
                "requestPermission" -> requestNotifications(result)
                "openSettings" -> {
                    openNotificationSettings()
                    result.success(null)
                }
                "takeLaunchAction" -> result.success(takeNotice(intent))
                "connection" -> result.success(connectionType())
                else -> result.notImplemented()
            }
        }
    }

    /** The notification action on [i], once. Not when reopened from Recents,
     *  where Android replays the intent that first started the app. */
    private fun takeNotice(i: Intent?): String? {
        val action = i?.getStringExtra(Notices.EXTRA_ACTION) ?: return null
        i.removeExtra(Notices.EXTRA_ACTION)
        val replayed = i.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        return if (replayed) null else action
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeNotice(intent)?.let { noticesChannel?.invokeMethod("opened", it) }
    }

    private fun requestNotifications(result: MethodChannel.Result) {
        if (Notices.allowed(this)) return result.success(true)
        val canAsk = Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
        if (!canAsk || pendingPermission != null) {
            openNotificationSettings()
            return result.success(false)
        }
        pendingPermission = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTICES_REQUEST)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTICES_REQUEST) return
        pendingPermission?.success(Notices.allowed(this))
        pendingPermission = null
    }

    private fun openNotificationSettings() {
        try {
            startActivity(
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                        .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                } else {
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName"))
                }
            )
        } catch (_: Exception) {
        }
    }

    private fun connectionType(): String {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return "offline"
        return when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
            else -> "other"
        }
    }

    private companion object {
        const val NOTICES_REQUEST = 4401
    }

    // Mono audio is an Android accessibility setting (Settings.Secure
    // "master_mono"). Writing it needs WRITE_SECURE_SETTINGS, a signature
    // permission we can't hold, so the most an app can do is open the screen
    // that owns the switch.
    private fun openAccessibilitySettings() {
        try {
            startActivity(
                Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        } catch (e: Exception) {
            // Some OEM ROMs rename or remove the accessibility activity —
            // fall back to the top-level settings app rather than nothing.
            try {
                startActivity(
                    Intent(Settings.ACTION_SETTINGS)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
            } catch (_: Exception) {
            }
        }
    }

    // Android 8+ gates sideloaded installs behind a per-app "install unknown
    // apps" permission; below 8 it's always allowed.
    private fun canInstallPackages(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
        return packageManager.canRequestPackageInstalls()
    }

    private fun openInstallPermissionSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                    data = Uri.parse("package:$packageName")
                }
            )
        } catch (_: Exception) {
        }
    }

    // Hand the downloaded APK to the system package installer via a FileProvider
    // content:// URI (a file:// URI throws FileUriExposedException on N+).
    private fun installApk(path: String) {
        val file = File(path)
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        startActivity(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        )
    }

    private fun isIgnoringBatteryOptimizations(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.isIgnoringBatteryOptimizations(packageName)
    }

    // Opens the system "allow this app to ignore battery optimizations?" dialog.
    // The exemption stops Doze from freezing the process and cutting network
    // while the screen is off, which is what stalls streamed playback.
    private fun requestIgnoreBatteryOptimizations() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        if (isIgnoringBatteryOptimizations()) return
        try {
            startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                    data = Uri.parse("package:$packageName")
                }
            )
        } catch (e: Exception) {
            // Some OEM ROMs reject the direct request intent — fall back to the
            // battery-optimization settings list so the user can toggle it.
            try {
                startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            } catch (_: Exception) {
            }
        }
    }
}
