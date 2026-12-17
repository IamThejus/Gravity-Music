package com.iamthejus.gravitymusic

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.concurrent.thread

/**
 * Update and service-message notifications while the app is closed.
 *
 * Every few hours Android runs [NoticesJobService], which downloads two public
 * things (docs/status.json and the latest release's address) and posts a
 * notification for anything new. Plain downloads: nothing about the user is
 * sent, and there is no push service or device token.
 *
 * Native rather than Dart so a check costs two small requests instead of
 * starting a Flutter engine. The app side (NotificationService in Dart) passes
 * the user's choices in through [configure]; nothing here reads Hive.
 * Status fields mirror lib/models/status_message.dart.
 */
object Notices {
    private const val JOB_ID = 4201
    private const val PERIOD_MS = 4 * 60 * 60 * 1000L
    private const val CHANNEL_UPDATES = "app_updates"
    private const val CHANNEL_SERVICE = "service_messages"
    private const val ID_UPDATE = 4301
    private const val ID_SERVICE = 4302
    const val EXTRA_ACTION = "gm_notice"

    // Not the releases API: that allows 60 requests/hour per IP, and phones on
    // one mobile network share IPs. This page just redirects to the tag.
    private const val RELEASES = "https://github.com/IamThejus/Gravity-Music/releases"

    private fun prefs(c: Context): SharedPreferences =
        c.getSharedPreferences("notices", Context.MODE_PRIVATE)

    /** Store the user's choices and (un)schedule the check to match. */
    fun configure(
        c: Context, updates: Boolean, service: Boolean,
        ignoredVersion: String?, statusUrls: List<String>,
    ) {
        prefs(c).edit()
            .putBoolean("updates", updates)
            .putBoolean("service", service)
            .putString("ignoredVersion", ignoredVersion)
            .putString("statusUrls", statusUrls.joinToString("\n"))
            .apply()

        val scheduler = c.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
        if (!updates && !service) {
            scheduler.cancel(JOB_ID)
            return
        }
        // Re-scheduling restarts the period, so opening the app often would
        // keep pushing the next check away.
        if (scheduler.getPendingJob(JOB_ID) != null) return
        scheduler.schedule(
            JobInfo.Builder(JOB_ID, ComponentName(c, NoticesJobService::class.java))
                .setPeriodic(PERIOD_MS)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPersisted(true)
                .build()
        )
    }

    /** The user has already seen these inside the app: don't notify as well. */
    fun markSeen(c: Context, statusId: String?, updateVersion: String?) {
        val e = prefs(c).edit()
        val manager = NotificationManagerCompat.from(c)
        if (statusId != null) {
            e.putString("statusSeen", statusId)
            manager.cancel(ID_SERVICE)
        }
        if (updateVersion != null) {
            e.putString("updateSeen", updateVersion)
            manager.cancel(ID_UPDATE)
        }
        e.apply()
    }

    fun allowed(c: Context): Boolean =
        NotificationManagerCompat.from(c).areNotificationsEnabled()

    /** Blocking; call off the main thread. Best effort, never throws. */
    fun check(c: Context) {
        if (!allowed(c)) return
        val p = prefs(c)
        val installed = try {
            c.packageManager.getPackageInfo(c.packageName, 0).versionName ?: return
        } catch (_: Exception) {
            return
        }
        if (p.getBoolean("service", true)) {
            try { checkStatus(c, p, installed) } catch (_: Exception) {}
        }
        if (p.getBoolean("updates", true)) {
            try { checkUpdate(c, p, installed) } catch (_: Exception) {}
        }
    }

    private fun checkStatus(c: Context, p: SharedPreferences, installed: String) {
        val json = (p.getString("statusUrls", "") ?: "").split("\n")
            .filter { it.isNotBlank() }
            .firstNotNullOfOrNull { fetchJson(it) } ?: return
        val id = json.optString("id").trim()
        val title = json.optString("title").trim()
        if (id.isEmpty() || title.isEmpty() || !json.optBoolean("notify")) return
        if (id == p.getString("statusSeen", null)) return

        val until = json.optString("until").trim()
        val today = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
        if (until.isNotEmpty() && today > until) return
        val min = json.optString("minVersion").trim()
        val max = json.optString("maxVersion").trim()
        if (min.isNotEmpty() && compareVersions(installed, min) < 0) return
        if (max.isNotEmpty() && compareVersions(installed, max) > 0) return

        post(c, ID_SERVICE, CHANNEL_SERVICE, "Service messages", "status",
            title, json.optString("message").trim())
        p.edit().putString("statusSeen", id).apply()
    }

    private fun checkUpdate(c: Context, p: SharedPreferences, installed: String) {
        val target = redirectTarget("$RELEASES/latest") ?: return
        val version = Regex("/tag/v?([0-9][0-9.]*)").find(target)
            ?.groupValues?.get(1) ?: return
        if (compareVersions(version, installed) <= 0) return
        if (version == p.getString("updateSeen", null)) return
        val ignored = p.getString("ignoredVersion", null)
        if (ignored != null && compareVersions(version, ignored) <= 0) return
        // CI publishes the release several minutes before the APK is attached.
        // The name is set in build-packages.yml; if it changes, change it here.
        val apk = "$RELEASES/download/v$version/gravity-music-$version.apk"
        if (redirectTarget(apk) == null) return

        post(c, ID_UPDATE, CHANNEL_UPDATES, "App updates", "update",
            "Version $version is ready", "Tap to see what's new and update.")
        p.edit().putString("updateSeen", version).apply()
    }

    private fun post(
        c: Context, id: Int, channel: String, channelName: String,
        action: String, title: String, text: String,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            (c.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager)
                .createNotificationChannel(NotificationChannel(
                    channel, channelName, NotificationManager.IMPORTANCE_DEFAULT))
        }
        if (Build.VERSION.SDK_INT >= 33 && c.checkSelfPermission(
                Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val open = Intent(c, MainActivity::class.java)
            .setAction(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(EXTRA_ACTION, action)
        val tap = PendingIntent.getActivity(c, id, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        NotificationManagerCompat.from(c).notify(id,
            NotificationCompat.Builder(c, channel)
                .setSmallIcon(R.drawable.ic_stat_music)
                .setColor(0xFFFF6B5E.toInt())
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setContentIntent(tap)
                .setAutoCancel(true)
                .build())
    }

    private fun open(url: String): HttpURLConnection =
        (URL(url).openConnection() as HttpURLConnection).apply {
            connectTimeout = 10_000
            readTimeout = 10_000
        }

    private fun fetchJson(url: String): JSONObject? {
        var http: HttpURLConnection? = null
        return try {
            http = open(url)
            if (http.responseCode != 200) null
            else JSONObject(http.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() })
        } catch (_: Exception) {
            null
        } finally {
            http?.disconnect()
        }
    }

    /** Where [url] redirects to, or null when it doesn't (e.g. a 404). */
    private fun redirectTarget(url: String): String? {
        var http: HttpURLConnection? = null
        return try {
            http = open(url)
            http.instanceFollowRedirects = false
            http.requestMethod = "HEAD"
            if (http.responseCode in 300..399) http.getHeaderField("Location") else null
        } catch (_: Exception) {
            null
        } finally {
            http?.disconnect()
        }
    }

    /** Same rules as VersionComparator in Dart: major.minor.patch only. */
    private fun compareVersions(a: String, b: String): Int {
        fun parse(v: String): List<Int> {
            val parts = v.trim().removePrefix("v").substringBefore('+')
                .substringBefore('-').split('.')
            return List(3) { parts.getOrNull(it)?.toIntOrNull() ?: 0 }
        }
        val x = parse(a)
        val y = parse(b)
        for (i in 0..2) if (x[i] != y[i]) return x[i].compareTo(y[i])
        return 0
    }
}

class NoticesJobService : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread {
            Notices.check(applicationContext)
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = false
}
