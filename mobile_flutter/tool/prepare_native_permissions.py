from pathlib import Path

root = Path(__file__).resolve().parents[1]
activity = root / 'android/app/src/main/kotlin/com/quizspace/badawy/MainActivity.kt'
activity.parent.mkdir(parents=True, exist_ok=True)
activity.write_text(
    '''package com.quizspace.badawy

import android.Manifest
import android.app.DownloadManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.AlarmManager
import android.os.Process
import android.os.SystemClock
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import java.security.MessageDigest
import androidx.annotation.NonNull
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val permissionChannelName = "io.quizspace.mobile/permissions"
    private val updateChannelName = "io.quizspace.mobile/update"
    private val integrityChannelName = "io.quizspace.mobile/integrity"
    private val deepLinkChannelName = "io.quizspace.mobile/deep-links"
    private val appIconChannelName = "io.quizspace.mobile/app-icon"
    private val permissionRequestCode = 8172
    private val HEX_DIGITS = "0123456789abcdef".toCharArray()
    private val updatePreferencesName = "quizspace_update_download"
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var deepLinkEvents: EventChannel.EventSink? = null
    private var pendingDeepLink: String? = null
    // The notification surface the app draws its own pushes on, and the channel
    // the server already names (dispatch-notification-push sends
    // channel_id "quizspace_default").
    private val notificationChannelName = "io.quizspace.mobile/notifications"
    private val defaultNotificationChannelId = "quizspace_default"
    private val notificationLinkExtra = "io.quizspace.mobile.NOTIFICATION_LINK"
    // Seeded from the clock: resetting to a fixed id each process let a new
    // foreground push replace an earlier unread tray notification.
    private var nextNotificationId = 4300 + (System.currentTimeMillis() % 100000).toInt()
    // A launcher icon the automatic schedule asked for but that could not be
    // switched yet: see setAutoAppIcon.
    private val appIconPreferencesName = "quizspace_app_icon"
    private val pendingIconKey = "pending_variant"

    // The released build's identity. The verdict is decided here, in compiled
    // native code, as well as in Dart: either side saying "modified" keeps the
    // app off the backend, so defeating the check means patching both the dex
    // and the Dart snapshot rather than one function.
    private val releasePackageName = "com.quizspace.badawy"
    private val releaseCertificateSha256 = "f2a1d8d7baad1954579ead3a52454e957cc1523053f16749c7e71b5fe0d6cc68"

    override fun configureFlutterEngine(@NonNull flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Before the engine draws anything: a repackaged build does not open.
        enforceReleaseIdentity()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, permissionChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "request" -> requestPermission(call, result)
                "isGranted" -> result.success(isGranted(call.argument<String>("permission")))
                "openAppSettings" -> {
                    startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
                    result.success(null)
                }
                "openInstallSettings" -> {
                    openInstallSettings()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Cold start from a tray tap: a notification this app drew carries
        // its link as an extra, not as data (onNewIntent already reads
        // both). Reading only dataString here lost the link — approval
        // links included — whenever the app had been killed in between.
        pendingDeepLink = intent?.dataString?.trim()?.ifEmpty { null }
            ?: intent?.getStringExtra(notificationLinkExtra)?.trim()?.ifEmpty { null }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, deepLinkChannelName).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                deepLinkEvents = events
                pendingDeepLink?.let {
                    events?.success(it)
                    pendingDeepLink = null
                }
            }

            override fun onCancel(arguments: Any?) {
                deepLinkEvents = null
            }
        })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, updateChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "status" -> result.success(queryDownload(call.argument<String>("version") ?: ""))
                "enqueue" -> enqueueUpdate(call, result)
                "clear" -> clearUpdate(call.argument<String>("version"), result)
                "verifyApk" -> result.success(verifyApk(call.argument<String>("path") ?: ""))
                "restartApp" -> { result.success(null); restartApp() }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, appIconChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "setIcon" -> result.success(setAppIcon(call.argument<String>("variant")))
                // The automatic switch: never applied while this activity is
                // the one on screen (see setAutoAppIcon).
                "setAutoIcon" -> result.success(setAutoAppIcon(call.argument<String>("variant")))
                "getCurrentIcon" -> result.success(currentAppIcon())
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, integrityChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "signingIdentity" -> result.success(signingIdentity())
                "deviceSignals" -> result.success(deviceSignals())
                // The Dart side caught a mismatch the native rule did not.
                "terminate" -> {
                    result.success(null)
                    stopModifiedBuild()
                }
                else -> result.notImplemented()
            }
        }

        // A push that arrives while the app is open has no system surface of its
        // own: Android only draws a notification for a push the app is not
        // showing. Dart asks this channel to draw one, and a tap on it comes back
        // through onNewIntent carrying the link the payload named.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, notificationChannelName).setMethodCallHandler { call, result ->
            when (call.method) {
                "ensureChannel" -> {
                    ensureNotificationChannel(
                        call.argument<String>("id") ?: defaultNotificationChannelId,
                        call.argument<String>("name"),
                    )
                    result.success(true)
                }
                "show" -> {
                    result.success(showNotification(
                        title = call.argument<String>("title").orEmpty(),
                        body = call.argument<String>("body").orEmpty(),
                        channelId = call.argument<String>("channelId") ?: defaultNotificationChannelId,
                        link = call.argument<String>("link"),
                        tag = call.argument<String>("tag"),
                        timeoutAtMillis = (call.argument<Number>("timeoutAtMillis"))?.toLong(),
                        category = call.argument<String>("category"),
                        privateContent = call.argument<Boolean>("private") ?: false,
                    ))
                }
                "cancelAll" -> {
                    NotificationManagerCompat.from(this).cancelAll()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * The certificate this APK is actually signed with, read from the package
     * manager rather than from anything the app carries, so a repackaged APK
     * reports the repackager's certificate and not ours.
     */
    private fun restartApp() {
        val launch = packageManager.getLaunchIntentForPackage(packageName) ?: return
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val pending = PendingIntent.getActivity(this, 4103, launch,
            PendingIntent.FLAG_CANCEL_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        (getSystemService(Context.ALARM_SERVICE) as AlarmManager).set(
            AlarmManager.ELAPSED_REALTIME, SystemClock.elapsedRealtime() + 250, pending)
        finishAffinity()
        Process.killProcess(Process.myPid())
    }

    private fun signingIdentity(): Map<String, Any?> {
        val digests = mutableListOf<String>()
        var subject = ""
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val info = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                val signers = info.signingInfo?.apkContentsSigners ?: emptyArray()
                for (signer in signers) {
                    val bytes = signer.toByteArray()
                    digests.add(sha256Hex(bytes))
                    if (subject.isEmpty()) subject = certificateSubject(bytes)
                }
            } else {
                @Suppress("DEPRECATION")
                val info = packageManager.getPackageInfo(packageName, PackageManager.GET_SIGNATURES)
                @Suppress("DEPRECATION")
                val signers = info.signatures ?: emptyArray()
                for (signer in signers) {
                    val bytes = signer.toByteArray()
                    digests.add(sha256Hex(bytes))
                    if (subject.isEmpty()) subject = certificateSubject(bytes)
                }
            }
        } catch (_: Exception) {
            // An empty list goes up as "unknown". The Dart side never treats a
            // missing answer as proof of tampering, so a device whose package
            // manager refuses is not locked out.
        }
        // "unknown" when the platform would not answer, which is not proof of
        // tampering: a phone whose package manager refuses must still open the app.
        val verdict = when {
            digests.isEmpty() -> "unknown"
            packageName != releasePackageName -> "modified"
            digests.all { it == releaseCertificateSha256 } -> "genuine"
            else -> "modified"
        }
        return mapOf(
            "packageName" to packageName,
            "sha256" to digests,
            "subject" to subject,
            "verdict" to verdict,
            "debuggable" to isDebuggable(),
        )
    }

    /**
     * A released APK is never debuggable. Reported here, acted on in Dart and
     * only in a release build, so running a debug build from the IDE still works.
     */
    private fun isDebuggable(): Boolean {
        return (applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0
    }

    /**
     * The launch-time half of the check. It runs while the engine is still being
     * attached, before the first frame, so a repackaged APK shows nothing at all
     * instead of a screen a repackager could patch out of the UI first.
     *
     * Only a definite mismatch stops the app. A package manager that would not
     * answer comes back as "unknown", which is not a mismatch: a phone whose
     * package manager refuses must still open its own app.
     */
    private fun enforceReleaseIdentity() {
        // A debug build carries the debug certificate on purpose. It is the one
        // build that is not the release APK, and it must keep opening for
        // development; a released APK is never debuggable, so this cannot let a
        // repackaged release through. The Dart rule still judges it in release.
        if (isDebuggable()) return
        val verdict = signingIdentity()["verdict"] as? String ?: return
        if (verdict != "modified") return
        stopModifiedBuild()
    }

    /** Ends the process now: no screen, no fallback, nothing left to patch. */
    private fun stopModifiedBuild() {
        android.os.Process.killProcess(android.os.Process.myPid())
        kotlin.system.exitProcess(1)
    }

    private fun certificateSubject(bytes: ByteArray): String {
        return try {
            val factory = java.security.cert.CertificateFactory.getInstance("X.509")
            val certificate = factory.generateCertificate(java.io.ByteArrayInputStream(bytes)) as java.security.cert.X509Certificate
            certificate.subjectDN?.name ?: ""
        } catch (_: Exception) {
            ""
        }
    }

    private fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val builder = StringBuilder(digest.size * 2)
        for (byte in digest) {
            val value = byte.toInt() and 0xff
            builder.append(HEX_DIGITS[value ushr 4]).append(HEX_DIGITS[value and 0x0f])
        }
        return builder.toString()
    }

    /**
     * Root, emulator and hook evidence. Evidence only: nothing in the app
     * blocks a person because of these, because a rooted phone is a normal
     * phone for a lot of people and an emulator is where we test.
     */
    private fun deviceSignals(): Map<String, Any?> {
        val fingerprint = Build.FINGERPRINT ?: ""
        val model = Build.MODEL ?: ""
        val product = Build.PRODUCT ?: ""
        val tags = Build.TAGS ?: ""
        val emulator = fingerprint.startsWith("generic") ||
            fingerprint.contains("emulator") ||
            model.contains("google_sdk") ||
            model.contains("Emulator") ||
            model.contains("Android SDK built for") ||
            product.contains("sdk_gphone") ||
            product.contains("vbox86p") ||
            product.contains("emulator")
        val rootPaths = arrayOf(
            "/system/bin/su",
            "/system/xbin/su",
            "/sbin/su",
            "/system/sd/xbin/su",
            "/data/local/xbin/su",
            "/data/local/bin/su",
            "/system/app/Superuser.apk",
            "/system/app/SuperSU.apk",
        )
        val hookPaths = arrayOf(
            "/data/local/tmp/frida-server",
            "/data/local/tmp/re.frida.server",
            "/system/lib/libfrida-gadget.so",
            "/system/lib64/libfrida-gadget.so",
        )
        return mapOf(
            "emulator" to emulator,
            "testKeys" to tags.contains("test-keys"),
            "rooted" to rootPaths.any { File(it).exists() },
            "hooks" to hookPaths.any { File(it).exists() },
        )
    }

    // Dynamic launcher icons. One activity-alias per variant, all
    // targeting this activity; exactly one is enabled at a time. The id
    // is the wire name Dart sends and the resource suffix in res/, the
    // value is the alias component suffix declared in the manifest.
    private val appIconAliases = linkedMapOf(
        "default" to "icon.Default",
        "winter" to "icon.Winter",
        "spring" to "icon.Spring",
        "summer" to "icon.Summer",
        "autumn" to "icon.Autumn",
        "ramadan" to "icon.Ramadan",
        "eid_fitr" to "icon.EidFitr",
        "eid_adha" to "icon.EidAdha",
        "new_year" to "icon.NewYear",
    )

    private fun appIconComponent(suffix: String) =
        ComponentName(packageName, "$packageName.$suffix")

    /**
     * Switches the enabled launcher alias. The target is enabled first
     * and the rest disabled after, so the app never passes through a
     * state with no launcher entry; DONT_KILL_APP keeps this process
     * (and the person's place in the app) alive across the switch.
     * Deep links and FCM target MainActivity itself, not an alias, so
     * they are unaffected. Unknown ids are refused, never guessed.
     */
    /**
     * The automatic switch, asked for at launch by the schedule in Dart.
     *
     * It must never disable the alias this activity was started through: that
     * finishes the activity, and it is how the app came to close itself about a
     * second after its first frame on a fresh install (the activity is launched
     * through `.icon.Default`, the winter switch disabled `.icon.Default`, and
     * the task went with it). So the wanted variant is only remembered here and
     * applied when the app next leaves the screen, in onStop, where nothing of
     * ours is visible and finishing the task costs the person nothing.
     *
     * A manual pick in settings still goes through setIcon and switches at once:
     * a person who taps an icon expects to see it change.
     */
    private fun setAutoAppIcon(variant: String?): Boolean {
        val suffix = appIconAliases[variant] ?: return false
        return try {
            if (appIconComponent(suffix).className == componentName?.className.orEmpty()) {
                // Already the icon this activity was started through.
                appIconPreferences().edit().remove(pendingIconKey).apply()
                return true
            }
            appIconPreferences().edit().putString(pendingIconKey, variant).apply()
            true
        } catch (_: Exception) {
            false
        }
    }

    /** Applies a remembered automatic switch, now that nothing is on screen. */
    private fun applyPendingAppIcon() {
        val pending = appIconPreferences().getString(pendingIconKey, null) ?: return
        val suffix = appIconAliases[pending]
        if (suffix == null) {
            appIconPreferences().edit().remove(pendingIconKey).apply()
            return
        }
        try {
            packageManager.setComponentEnabledSetting(
                appIconComponent(suffix),
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP,
            )
            for ((id, other) in appIconAliases) {
                if (id == pending) continue
                packageManager.setComponentEnabledSetting(
                    appIconComponent(other),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
        } catch (_: Exception) {
        }
        appIconPreferences().edit().remove(pendingIconKey).apply()
    }

    private fun appIconPreferences() = getSharedPreferences(appIconPreferencesName, MODE_PRIVATE)

    override fun onStop() {
        super.onStop()
        applyPendingAppIcon()
    }

    private fun setAppIcon(variant: String?): Boolean {
        val target = appIconAliases[variant] ?: return false
        return try {
            packageManager.setComponentEnabledSetting(
                appIconComponent(target),
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP,
            )
            for ((id, suffix) in appIconAliases) {
                if (id == variant) continue
                packageManager.setComponentEnabledSetting(
                    appIconComponent(suffix),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * The variant whose alias is enabled. A component nobody has touched
     * reports COMPONENT_ENABLED_STATE_DEFAULT, which means "as the
     * manifest declares it" — only the default alias is declared
     * enabled, so that state counts for it alone.
     */
    private fun currentAppIcon(): String {
        for ((id, suffix) in appIconAliases) {
            val state = try {
                packageManager.getComponentEnabledSetting(appIconComponent(suffix))
            } catch (_: Exception) {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                (state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT && id == "default")
            ) {
                return id
            }
        }
        return "default"
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // A tap on a notification this app drew carries the link the push named;
        // a shared link carries its own. Both take the same road to Dart.
        val link = intent.dataString?.trim().orEmpty()
            .ifEmpty { intent.getStringExtra(notificationLinkExtra)?.trim().orEmpty() }
        if (link.isEmpty()) return
        if (deepLinkEvents != null) {
            deepLinkEvents?.success(link)
        } else {
            pendingDeepLink = link
        }
    }

    /**
     * The channel the server already names. A channel that does not exist makes
     * Android fall back to the FCM default one, which is importance default and
     * silent, so the app creates its own once, at its own importance and with
     * the system notification sound.
     */
    private fun ensureNotificationChannel(id: String, name: String? = null) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (manager.getNotificationChannel(id) != null) return
        val channel = NotificationChannel(id, name ?: "Quiz Space", NotificationManager.IMPORTANCE_HIGH)
        channel.description = if (id == "quizspace_security") {
            "Login approval requests for your account"
        } else {
            "Quiz results, rewards, messages and account notices"
        }
        if (id == "quizspace_security") {
            // Details stay off the lock screen; the tray still shows them.
            channel.lockscreenVisibility = android.app.Notification.VISIBILITY_PRIVATE
        }
        channel.enableVibration(true)
        channel.setSound(
            RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION),
            AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build(),
        )
        manager.createNotificationChannel(channel)
    }

    /**
     * Draws a push the app was open for, on the channel the message named. The
     * tap carries the link the payload carried, so it lands on the same screen a
     * shared link would.
     */
    private fun showNotification(
        title: String,
        body: String,
        channelId: String,
        link: String?,
        tag: String? = null,
        timeoutAtMillis: Long? = null,
        category: String? = null,
        privateContent: Boolean = false,
    ): Boolean {
        ensureNotificationChannel(channelId)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            // The system would drop it, so say so rather than reporting a banner
            // that never appears.
            return false
        }
        // A tagged notification (a login approval) replaces its earlier
        // copy instead of stacking, and expires with its challenge.
        val id = if (tag.isNullOrBlank()) nextNotificationId++ else tag.hashCode()
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (!link.isNullOrBlank()) putExtra(notificationLinkExtra, link)
        }
        val pending = PendingIntent.getActivity(
            this,
            id,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(R.drawable.ic_stat_quizspace)
            .setContentTitle(title.ifEmpty { "Quiz Space" })
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pending)
            .apply {
                if (category == "call") setCategory(NotificationCompat.CATEGORY_CALL)
                if (privateContent) setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                if (timeoutAtMillis != null) {
                    val remaining = timeoutAtMillis - System.currentTimeMillis()
                    if (remaining > 0) setTimeoutAfter(remaining)
                }
            }
            .build()
        return try {
            if (tag.isNullOrBlank()) {
                NotificationManagerCompat.from(this).notify(id, notification)
            } else {
                NotificationManagerCompat.from(this).notify(tag, id, notification)
            }
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun requestPermission(call: MethodCall, result: MethodChannel.Result) {
        val permission = call.argument<String>("permission") ?: run {
            result.success(false)
            return
        }
        if (permission == "installPackages") {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()) {
                result.success(true)
            } else {
                openInstallSettings()
                result.success(false)
            }
            return
        }

        val androidPermission = androidPermissionFor(permission)
        if (androidPermission == null || Build.VERSION.SDK_INT < requiredSdk(permission) || checkSelfPermission(androidPermission) == PackageManager.PERMISSION_GRANTED) {
            result.success(true)
            return
        }
        pendingPermissionResult = result
        requestPermissions(arrayOf(androidPermission), permissionRequestCode)
    }

    private fun isGranted(permission: String?): Boolean {
        if (permission == null) return false
        if (permission == "installPackages") {
            return Build.VERSION.SDK_INT < Build.VERSION_CODES.O || packageManager.canRequestPackageInstalls()
        }
        val androidPermission = androidPermissionFor(permission) ?: return true
        return Build.VERSION.SDK_INT < requiredSdk(permission) || checkSelfPermission(androidPermission) == PackageManager.PERMISSION_GRANTED
    }

    private fun androidPermissionFor(permission: String): String? = when (permission) {
        "notifications" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) Manifest.permission.POST_NOTIFICATIONS else null
        "camera" -> Manifest.permission.CAMERA
        "photos" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) Manifest.permission.READ_MEDIA_IMAGES else Manifest.permission.READ_EXTERNAL_STORAGE
        else -> null
    }

    private fun requiredSdk(permission: String): Int = when (permission) {
        "notifications" -> Build.VERSION_CODES.TIRAMISU
        "photos" -> Build.VERSION_CODES.M
        else -> Build.VERSION_CODES.M
    }

    private fun openInstallSettings() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
        } else {
            startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
        }
    }

    private fun updatePrefs() = getSharedPreferences(updatePreferencesName, Context.MODE_PRIVATE)

    private fun safeUpdateFileName(raw: String): String {
        val sanitized = raw.replace(Regex("[^A-Za-z0-9._-]"), "-").trim('-')
        return if (sanitized.isEmpty()) "quizspace-update.apk" else sanitized.take(120)
    }

    // Same allowlist as lib/security/update_url_policy.dart: this repo's
    // release assets, or the host GitHub redirects those downloads to.
    private fun isTrustedUpdateUrl(raw: String, extraHosts: List<String> = emptyList()): Boolean {
        val uri = Uri.parse(raw)
        val host = uri.host?.lowercase() ?: return false
        if (uri.scheme != "https" || !uri.userInfo.isNullOrEmpty()) return false
        if (uri.port != -1 && uri.port != 443) return false
        return when (host) {
            "github.com" -> (uri.path ?: "").startsWith("/badawy-cloud/QuizSpace/releases/")
            "objects.githubusercontent.com" -> true
            // Manual-hosting hosts named at build time (UPDATE_EXTRA_HOSTS),
            // passed over the channel by the Dart side that validated first.
            else -> extraHosts.any { it.lowercase() == host }
        }
    }

    /**
     * Who a downloaded APK actually is, read from the archive itself before
     * the installer sees it: its package, versionCode and signer digests,
     * next to the installed build's signer digests. The Dart side decides
     * (lib/security/update_url_policy.dart) and fails closed on an empty
     * answer, so a package manager that refuses cannot wave a file through.
     */
    private fun verifyApk(path: String): Map<String, Any?> {
        val empty = mapOf<String, Any?>(
            "packageName" to null,
            "versionCode" to null,
            "sha256" to emptyList<String>(),
            "installedSha256" to signerDigests(packageName, null),
        )
        if (path.isEmpty()) return empty
        return try {
            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES
            }
            val info = packageManager.getPackageArchiveInfo(path, flags) ?: return empty
            // The archive's sourceDir must point at the file or the signer
            // read can come back empty on some Android versions.
            info.applicationInfo?.sourceDir = path
            info.applicationInfo?.publicSourceDir = path
            val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION") info.versionCode.toLong()
            }
            mapOf(
                "packageName" to info.packageName,
                "versionCode" to versionCode,
                "sha256" to signerDigests(info.packageName, info),
                "installedSha256" to signerDigests(packageName, null),
            )
        } catch (_: Exception) {
            empty
        }
    }

    private fun signerDigests(pkg: String?, archive: android.content.pm.PackageInfo?): List<String> {
        return try {
            val info = archive ?: packageManager.getPackageInfo(
                pkg ?: return emptyList(),
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    PackageManager.GET_SIGNING_CERTIFICATES
                } else {
                    @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES
                },
            )
            val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.signingInfo?.apkContentsSigners ?: emptyArray()
            } else {
                @Suppress("DEPRECATION") info.signatures ?: emptyArray()
            }
            signers.map { sha256Hex(it.toByteArray()) }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun updateDirectory(): File = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: filesDir

    private fun queryDownload(version: String): Map<String, Any?> {
        val prefs = updatePrefs()
        val savedVersion = prefs.getString("version", null)
        val downloadId = prefs.getLong("download_id", -1L)
        if (savedVersion != version || downloadId <= 0L) {
            return mapOf("version" to version, "status" to "none", "received" to 0L, "total" to 0L)
        }

        val manager = getSystemService(DOWNLOAD_SERVICE) as DownloadManager
        val cursor = manager.query(DownloadManager.Query().setFilterById(downloadId))
        cursor.use {
            if (!it.moveToFirst()) {
                return mapOf("version" to version, "status" to "none", "received" to 0L, "total" to 0L)
            }
            val received = it.getLong(it.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR))
            val total = it.getLong(it.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES))
            val status = when (it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))) {
                DownloadManager.STATUS_PENDING -> "pending"
                DownloadManager.STATUS_RUNNING -> "running"
                DownloadManager.STATUS_PAUSED -> "paused"
                DownloadManager.STATUS_SUCCESSFUL -> "complete"
                DownloadManager.STATUS_FAILED -> "failed"
                else -> "unknown"
            }
            val file = File(updateDirectory(), prefs.getString("file_name", "quizspace-update-$version.apk") ?: "quizspace-update-$version.apk")
            val actualStatus = if (status == "complete" && file.exists() && file.length() > 0L) "complete" else status
            val result = mutableMapOf<String, Any?>(
                "version" to version,
                "status" to actualStatus,
                "received" to received,
                "total" to total,
                "filePath" to if (actualStatus == "complete") file.absolutePath else null,
            )
            if (status == "failed") {
                result["reason"] = it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON))
            }
            return result
        }
    }

    private fun enqueueUpdate(call: MethodCall, result: MethodChannel.Result) {
        val version = call.argument<String>("version")?.trim().orEmpty()
        val url = call.argument<String>("url")?.trim().orEmpty()
        val fileName = safeUpdateFileName(call.argument<String>("fileName") ?: "quizspace-update-$version.apk")
        val extraHosts = (call.argument<List<String>>("extraHosts") ?: emptyList())
            .map { it.trim().lowercase() }.filter { it.isNotEmpty() }
        if (version.isEmpty() || version.length > 32 || !isTrustedUpdateUrl(url, extraHosts)) {
            result.error("INVALID_UPDATE", "Update URL is not trusted", null)
            return
        }

        val current = queryDownload(version)
        if (current["status"] == "pending" || current["status"] == "running" || current["status"] == "paused" || current["status"] == "complete") {
            result.success(current)
            return
        }

        val prefs = updatePrefs()
        val oldId = prefs.getLong("download_id", -1L)
        if (oldId > 0L) {
            (getSystemService(DOWNLOAD_SERVICE) as DownloadManager).remove(oldId)
        }

        val target = File(updateDirectory(), fileName)
        if (target.exists()) target.delete()
        val request = DownloadManager.Request(Uri.parse(url))
            .setTitle("تحديث QuizSpace $version")
            .setDescription("التحديث سيكمل في الخلفية حتى لو أغلقت التطبيق")
            .setMimeType("application/vnd.android.package-archive")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setAllowedOverMetered(true)
            .setAllowedOverRoaming(false)
            .setDestinationInExternalFilesDir(this, Environment.DIRECTORY_DOWNLOADS, fileName)
        val downloadId = (getSystemService(DOWNLOAD_SERVICE) as DownloadManager).enqueue(request)
        prefs.edit()
            .putString("version", version)
            .putString("url", url)
            .putString("file_name", fileName)
            .putLong("download_id", downloadId)
            .apply()
        result.success(queryDownload(version))
    }

    private fun clearUpdate(version: String?, result: MethodChannel.Result) {
        val requestedVersion = version?.trim().orEmpty()
        val prefs = updatePrefs()
        if (requestedVersion.isNotEmpty() && prefs.getString("version", null) != requestedVersion) {
            result.success(null)
            return
        }
        val downloadId = prefs.getLong("download_id", -1L)
        if (downloadId > 0L) (getSystemService(DOWNLOAD_SERVICE) as DownloadManager).remove(downloadId)
        val fileName = prefs.getString("file_name", null)
        if (!fileName.isNullOrEmpty()) File(updateDirectory(), fileName).delete()
        prefs.edit().clear().apply()
        result.success(null)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequestCode) {
            val granted = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }
}
''',
    encoding='utf-8',
)
# The small icon Android draws in the status bar for a push. A notification
# without one is dropped on Android 8 and later, and the launcher icon is never
# a legal small icon (it is drawn as a white silhouette), so the app carries its
# own: the orbit ring with the Q's tail, white on transparent.
drawable = root / 'android/app/src/main/res/drawable'
drawable.mkdir(parents=True, exist_ok=True)
(drawable / 'ic_stat_quizspace.xml').write_text(
    '''<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="24dp"
    android:height="24dp"
    android:viewportWidth="24"
    android:viewportHeight="24">
    <path
        android:fillColor="#FFFFFFFF"
        android:fillType="evenOdd"
        android:pathData="M12,2a10,10 0 1,0 0,20a10,10 0 1,0 0,-20zM12,5.4a6.6,6.6 0 1,1 0,13.2a6.6,6.6 0 1,1 0,-13.2z" />
    <path
        android:fillColor="#FFFFFFFF"
        android:pathData="M14.9,14.9l3.6,3.6l-2.0,2.0l-3.6,-3.6z" />
</vector>
''',
    encoding='utf-8',
)
print(f'Prepared native permission and background update bridge at {activity}')
print(f'Prepared the push notification icon at {drawable / "ic_stat_quizspace.xml"}')
