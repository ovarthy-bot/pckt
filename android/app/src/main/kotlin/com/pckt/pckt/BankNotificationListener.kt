package com.pckt.pckt

import android.app.Notification
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest

/**
 * Captures notifications posted by banking apps (Yapı Kredi Mobil, Garanti
 * BBVA, …) so card spends that only arrive as push notifications reach Pckt.
 *
 * Only packages in [banks] are read; everything else is ignored without
 * being looked at. Nothing is parsed here: the title + text are queued in a
 * private prefs file and the Dart side drains the queue through the normal
 * pipeline (parse → dedup → store), so a spend reported by both SMS and a
 * push notification ends up as one transaction.
 */
class BankNotificationListener : NotificationListenerService() {
    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        sbn ?: return
        val sender = banks[sbn.packageName] ?: return
        if (!enabled(this)) return
        val n = sbn.notification ?: return
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return
        val extras = n.extras ?: return
        val title = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString()?.trim().orEmpty()
        val text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString()?.trim().orEmpty()
        if (text.isEmpty()) return
        val body = if (title.isEmpty() || text.contains(title)) text else "$title\n$text"
        enqueue(this, sbn.packageName, sender, body, sbn.postTime)
    }

    companion object {
        private const val QUEUE_PREFS = "pckt_bank_notifications"
        private const val QUEUE_KEY = "queue"
        private const val MAX_QUEUE = 500

        /** Flutter's shared_preferences file; must match PrefKeys.notificationsEnabled. */
        private const val FLUTTER_PREFS = "FlutterSharedPreferences"
        private const val PREF_ENABLED = "flutter.notifications.enabled"

        /**
         * Banking app package → the SMS sender header the Dart parser knows,
         * so the institution resolves exactly as it does for that bank's SMS.
         */
        val banks = mapOf(
            "com.ykb.android" to "YAPIKREDI",
            "com.ykb.androidtablet" to "YAPIKREDI",
            "com.garanti.cepsubesi" to "GARANTI",
            "com.akbank.android.apps.akbank_direkt" to "AKBANK",
            "com.pozitron.iscep" to "ISBANK",
            "com.ziraat.ziraatmobil" to "ZIRAAT",
            "com.vakifbank.mobile" to "VAKIFBANK",
            "com.tmobtech.halkbank" to "HALKBANK",
            "finansbank.enpara" to "ENPARA",
            "com.finansbank.mobile.cepsube" to "QNB",
            "com.denizbank.mobildeniz" to "DENIZBANK",
            "com.kuveytturk.mobil" to "KUVEYT",
        )

        /** Set by MainActivity while Flutter runs: drains the queue right away. */
        @Volatile
        var onQueued: (() -> Unit)? = null

        private val main = Handler(Looper.getMainLooper())

        private fun enabled(context: Context) =
            context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE).getBoolean(PREF_ENABLED, false)

        fun hasAccess(context: Context): Boolean {
            val flat = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
            val me = ComponentName(context, BankNotificationListener::class.java)
            return flat.split(':').any { ComponentName.unflattenFromString(it) == me }
        }

        private fun id(pkg: String, body: String): String {
            val digest = MessageDigest.getInstance("SHA-1").digest("$pkg\n$body".toByteArray())
            return "notif-" + digest.joinToString("") { "%02x".format(it) }.take(20)
        }

        @Synchronized
        fun enqueue(context: Context, pkg: String, sender: String, body: String, postedAt: Long) {
            val prefs = context.getSharedPreferences(QUEUE_PREFS, Context.MODE_PRIVATE)
            val queue = JSONArray(prefs.getString(QUEUE_KEY, "[]"))
            val key = id(pkg, body)
            // Banking apps re-post (update) the same notification; keep one.
            for (i in 0 until queue.length()) {
                if (queue.getJSONObject(i).optString("id") == key) return
            }
            queue.put(
                JSONObject()
                    .put("id", key)
                    .put("package", pkg)
                    .put("sender", sender)
                    .put("body", body)
                    .put("date", postedAt)
            )
            while (queue.length() > MAX_QUEUE) queue.remove(0)
            prefs.edit().putString(QUEUE_KEY, queue.toString()).apply()
            onQueued?.let { cb -> main.post { cb() } }
        }

        /** Everything queued, oldest first. Stays queued until [ack]. */
        @Synchronized
        fun pending(context: Context): List<Map<String, Any?>> {
            val queue = JSONArray(context.getSharedPreferences(QUEUE_PREFS, Context.MODE_PRIVATE).getString(QUEUE_KEY, "[]"))
            return (0 until queue.length()).map { i ->
                val o = queue.getJSONObject(i)
                mapOf(
                    "id" to o.optString("id"),
                    "package" to o.optString("package"),
                    "sender" to o.optString("sender"),
                    "body" to o.optString("body"),
                    "date" to o.optLong("date"),
                )
            }
        }

        /** Drops the given ids once Dart has stored them. */
        @Synchronized
        fun ack(context: Context, ids: Collection<String>) {
            val prefs = context.getSharedPreferences(QUEUE_PREFS, Context.MODE_PRIVATE)
            val queue = JSONArray(prefs.getString(QUEUE_KEY, "[]"))
            val keep = JSONArray()
            for (i in 0 until queue.length()) {
                val o = queue.getJSONObject(i)
                if (o.optString("id") !in ids) keep.put(o)
            }
            prefs.edit().putString(QUEUE_KEY, keep.toString()).apply()
        }
    }
}
