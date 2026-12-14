package dev.meesam.zenbu

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.res.Configuration
import android.graphics.drawable.Icon
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.Bundle
import android.util.Rational
import android.view.WindowManager
import dev.meesam.zenbu.extensions.ExtensionHostRuntime
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.ArrayList

class MainActivity : FlutterActivity() {
    private val CHANNEL = "zenbu/pip"
    private val EXT_CHANNEL = "zenbu/extensions"
    private val extScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private var isVideoPlaying = false
    private var channel: MethodChannel? = null
    private var extChannel: MethodChannel? = null

    private val ACTION_PLAY_PAUSE = "dev.meesam.zenbu.ACTION_PLAY_PAUSE"
    private val ACTION_REWIND = "dev.meesam.zenbu.ACTION_REWIND"
    private val ACTION_FORWARD = "dev.meesam.zenbu.ACTION_FORWARD"

    private val pipReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            when (intent.action) {
                ACTION_PLAY_PAUSE -> {
                    channel?.invokeMethod("onPipPlayPausePressed", null)
                }
                ACTION_REWIND -> {
                    channel?.invokeMethod("onPipRewindPressed", null)
                }
                ACTION_FORWARD -> {
                    channel?.invokeMethod("onPipForwardPressed", null)
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ExtensionHostRuntime.ensureInitialized(application)
        val filter = IntentFilter().apply {
            addAction(ACTION_PLAY_PAUSE)
            addAction(ACTION_REWIND)
            addAction(ACTION_FORWARD)
        }
        if (Build.VERSION.SDK_INT >= 34) {
            registerReceiver(pipReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(pipReceiver, filter)
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        extScope.cancel()
        try {
            unregisterReceiver(pipReceiver)
        } catch (_: Exception) {}
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setVideoPlaying" -> {
                    isVideoPlaying = call.argument<Boolean>("isPlaying") ?: false
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        updatePipParams(isVideoPlaying)
                    }
                    result.success(null)
                }
                "isInPip" -> {
                    result.success(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) isInPictureInPictureMode else false)
                }
                "enterPip" -> {
                    enterPipMode()
                    result.success(true)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path != null) {
                        try {
                            installApk(path)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_FAILED", e.message, e.toString())
                        }
                    } else {
                        result.error("INVALID_PATH", "Path is null", null)
                    }
                }
                "getSupportedAbis" -> {
                    result.success(Build.SUPPORTED_ABIS.toList())
                }
                "showDownloadingNotification" -> {
                    val id = call.argument<Int>("id") ?: 1001
                    val title = call.argument<String>("title") ?: "Downloading Zenbu Update"
                    val progress = call.argument<Int>("progress") ?: 0
                    showDownloadingNotification(id, title, progress)
                    result.success(null)
                }
                "dismissDownloadingNotification" -> {
                    val id = call.argument<Int>("id") ?: 1001
                    dismissDownloadingNotification(id)
                    result.success(null)
                }

                else -> {
                    result.notImplemented()
                }
            }
        }

        extChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EXT_CHANNEL)
        extChannel?.setMethodCallHandler { call, result ->
            ExtensionHostRuntime.ensureInitialized(application)
            val pkgName = call.argument<String>("pkgName").orEmpty()
            val ecosystem = call.argument<String>("ecosystem").orEmpty()
            val sourceId = call.argument<String>("sourceId")?.toLongOrNull()
            val prefs = call.argument<Map<String, Any?>>("prefs")

            fun launchIo(block: suspend () -> Any?) {
                extScope.launch {
                    try {
                        val value = block()
                        withContext(Dispatchers.Main) {
                            result.success(value)
                        }
                    } catch (e: Throwable) {
                        withContext(Dispatchers.Main) {
                            result.error(
                                "EXTENSION_ERROR",
                                e.message ?: e::class.java.simpleName,
                                e.stackTraceToString(),
                            )
                        }
                    }
                }
            }

            when (call.method) {
                "installApk" -> {
                    val filePath = call.argument<String>("filePath").orEmpty()
                    launchIo { ExtensionHostRuntime.installApk(this, pkgName.ifBlank { null }, filePath) }
                }
                "uninstallApk" -> {
                    launchIo {
                        ExtensionHostRuntime.uninstallApk(this, pkgName)
                        true
                    }
                }
                "getMeta" -> {
                    launchIo { ExtensionHostRuntime.getMeta(this, pkgName, sourceId) }
                }
                "getPopular" -> {
                    val page = call.argument<Int>("page") ?: 1
                    launchIo { ExtensionHostRuntime.getPopular(this, pkgName, ecosystem, sourceId, page, prefs) }
                }
                "getLatestUpdates" -> {
                    val page = call.argument<Int>("page") ?: 1
                    launchIo { ExtensionHostRuntime.getLatestUpdates(this, pkgName, ecosystem, sourceId, page, prefs) }
                }
                "search" -> {
                    val query = call.argument<String>("query").orEmpty()
                    val page = call.argument<Int>("page") ?: 1
                    val filters = call.argument<List<Map<String, Any?>>>("filters")
                    launchIo { ExtensionHostRuntime.search(this, pkgName, ecosystem, sourceId, query, page, filters, prefs) }
                }
                "getDetail" -> {
                    val url = call.argument<String>("url").orEmpty()
                    launchIo { ExtensionHostRuntime.getDetail(this, pkgName, ecosystem, sourceId, url, prefs) }
                }
                "getPageList" -> {
                    val url = call.argument<String>("url").orEmpty()
                    launchIo { ExtensionHostRuntime.getPageList(this, pkgName, sourceId, url, prefs) }
                }
                "getVideoList" -> {
                    val url = call.argument<String>("url").orEmpty()
                    launchIo { ExtensionHostRuntime.getVideoList(this, pkgName, sourceId, url, prefs) }
                }
                "getFilterList" -> {
                    launchIo { ExtensionHostRuntime.getFilterList(this, pkgName, ecosystem, sourceId) }
                }
                "getSourcePreferences" -> {
                    launchIo { ExtensionHostRuntime.getSourcePreferences(this, pkgName, ecosystem, sourceId, prefs) }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun installApk(filePath: String) {
        val file = java.io.File(filePath)
        if (!file.exists()) {
            throw java.io.FileNotFoundException("APK file not found at: $filePath")
        }

        val intent = Intent(Intent.ACTION_VIEW)
        intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val apkUri = androidx.core.content.FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file
            )
            intent.setDataAndType(apkUri, "application/vnd.android.package-archive")
        } else {
            intent.setDataAndType(android.net.Uri.fromFile(file), "application/vnd.android.package-archive")
        }
        startActivity(intent)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S && isVideoPlaying) {
            enterPipMode()
        }
    }

    private fun enterPipMode() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            updatePipParams(isVideoPlaying)
            enterPictureInPictureMode()
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            enterPictureInPictureMode()
        }
    }

    private fun updatePipParams(isPlaying: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val actions = ArrayList<RemoteAction>()

            val rewindIntent = PendingIntent.getBroadcast(
                this, 1, Intent(ACTION_REWIND).setPackage(packageName), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val rewindIcon = Icon.createWithResource(this, android.R.drawable.ic_media_rew)
            val rewindAction = RemoteAction(rewindIcon, "Rewind 10s", "Rewind 10s", rewindIntent)
            actions.add(rewindAction)

            val playPauseIntent = PendingIntent.getBroadcast(
                this, 2, Intent(ACTION_PLAY_PAUSE).setPackage(packageName), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val playPauseIcon = if (isPlaying) {
                Icon.createWithResource(this, android.R.drawable.ic_media_pause)
            } else {
                Icon.createWithResource(this, android.R.drawable.ic_media_play)
            }
            val playPauseAction = RemoteAction(playPauseIcon, if (isPlaying) "Pause" else "Play", if (isPlaying) "Pause" else "Play", playPauseIntent)
            actions.add(playPauseAction)

            val forwardIntent = PendingIntent.getBroadcast(
                this, 3, Intent(ACTION_FORWARD).setPackage(packageName), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            val forwardIcon = Icon.createWithResource(this, android.R.drawable.ic_media_ff)
            val forwardAction = RemoteAction(forwardIcon, "Forward 10s", "Forward 10s", forwardIntent)
            actions.add(forwardAction)

            val builder = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .setActions(actions)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                builder.setAutoEnterEnabled(isPlaying)
            }

            setPictureInPictureParams(builder.build())
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode) {
            val reorderIntent = Intent(this, MainActivity::class.java)
            reorderIntent.flags = Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            startActivity(reorderIntent)
        }
    }

    override fun onResume() {
        super.onResume()
        if (isVideoPlaying && (Build.VERSION.SDK_INT < Build.VERSION_CODES.N || !isInPictureInPictureMode)) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (!isInPictureInPictureMode && isVideoPlaying) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        channel?.invokeMethod("onPipModeChanged", isInPictureInPictureMode)
    }

    private val activeNotificationIds = mutableSetOf<Int>()
    private var isServiceRunning = false

    private fun showDownloadingNotification(id: Int, title: String, progress: Int) {
        DownloadForegroundService.createNotificationChannel(this)
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 1002)
                return
            }
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, DownloadForegroundService.CHANNEL_ID)
        } else {
            Notification.Builder(this)
        }
        
        val intent = Intent(Intent.ACTION_VIEW, android.net.Uri.parse("zenbu://update")).apply {
            setPackage(packageName)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        builder.setContentTitle(title)
            .setContentText("Downloading... $progress%")
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .setProgress(100, progress, progress == 0)
            .setOnlyAlertOnce(true)
            .setContentIntent(pendingIntent)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }

        val notification = builder.build()

        if (!isServiceRunning) {
            val serviceIntent = Intent(this, DownloadForegroundService::class.java).apply {
                putExtra("id", id)
                putExtra("title", title)
                putExtra("progress", progress)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(serviceIntent)
            } else {
                startService(serviceIntent)
            }
            isServiceRunning = true
        } else {
            notificationManager.notify(id, notification)
        }

        activeNotificationIds.add(id)
    }

    private fun dismissDownloadingNotification(id: Int) {
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        notificationManager.cancel(id)
        activeNotificationIds.remove(id)

        if (activeNotificationIds.isEmpty() && isServiceRunning) {
            val serviceIntent = Intent(this, DownloadForegroundService::class.java).apply {
                putExtra("isDone", true)
            }
            startService(serviceIntent)
            isServiceRunning = false
        }
    }

}
