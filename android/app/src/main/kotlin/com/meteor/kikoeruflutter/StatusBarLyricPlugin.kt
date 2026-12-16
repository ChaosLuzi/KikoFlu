package com.meteor.kikoeruflutter

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

/**
 * 魅族 Flyme 状态栏歌词插件
 * 通过 Flyme 通知标志位将当前歌词推送至状态栏 Ticker 显示（免 Root）。
 */
class StatusBarLyricPlugin private constructor(private val context: Context) : MethodCallHandler {
    companion object {
        const val CHANNEL = "com.kikoeru.flutter/status_bar_lyric"

        // Flyme 状态栏歌词专用通知标志位
        private const val FLAG_ALWAYS_SHOW_TICKER = 0x01000000
        private const val FLAG_ONLY_UPDATE_TICKER = 0x02000000

        private const val LYRIC_CHANNEL_ID = "com.meteor.kikoeruflutter.channel.status_bar_lyric"
        private const val LYRIC_CHANNEL_NAME = "状态栏歌词"
        private const val LYRIC_NOTIFICATION_ID = 20260401

        @Volatile
        private var instance: StatusBarLyricPlugin? = null

        fun getInstance(context: Context): StatusBarLyricPlugin {
            return instance ?: synchronized(this) {
                instance ?: StatusBarLyricPlugin(context.applicationContext).also { instance = it }
            }
        }
    }

    private val notificationManager: NotificationManager =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private var lastLyric: String? = null
    private var channelCreated = false

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "updateLyric" -> {
                val rawText = call.argument<String>("text") ?: ""
                val title = call.argument<String>("title") ?: "KikoFlu"
                result.success(updateLyric(rawText, title))
            }
            "clear" -> {
                clear()
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun ensureNotificationChannel() {
        if (channelCreated || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val channel = NotificationChannel(
            LYRIC_CHANNEL_ID,
            LYRIC_CHANNEL_NAME,
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "魅族 Flyme 状态栏歌词显示通道"
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
            setShowBadge(false)
        }
        notificationManager.createNotificationChannel(channel)
        channelCreated = true
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun buildContentIntent(): PendingIntent? {
        val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
            ?: return null
        launchIntent.addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        return PendingIntent.getActivity(context, LYRIC_NOTIFICATION_ID, launchIntent, flags)
    }

    private fun updateLyric(rawText: String, title: String): Boolean {
        val lyric = rawText.replace(Regex("\\s+"), " ").trim()
        if (lyric.isEmpty()) {
            clear()
            return true
        }
        if (lyric == lastLyric) {
            return true
        }
        if (!hasNotificationPermission()) {
            return false
        }

        return try {
            ensureNotificationChannel()

            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, LYRIC_CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }

            builder
                .setSmallIcon(R.drawable.ic_status_bar_lyric)
                .setTicker(lyric)
                .setContentTitle(title)
                .setContentText(lyric)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setCategory(Notification.CATEGORY_TRANSPORT)

            buildContentIntent()?.let { builder.setContentIntent(it) }

            val notification = builder.build().apply {
                extras.putInt("ticker_icon", R.drawable.ic_status_bar_lyric)
                extras.putBoolean("ticker_icon_switch", false)
                flags = flags or
                    FLAG_ALWAYS_SHOW_TICKER or
                    FLAG_ONLY_UPDATE_TICKER or
                    Notification.FLAG_ONGOING_EVENT
            }

            notificationManager.notify(LYRIC_NOTIFICATION_ID, notification)
            lastLyric = lyric
            true
        } catch (_: SecurityException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    fun clear() {
        lastLyric = null
        try {
            notificationManager.cancel(LYRIC_NOTIFICATION_ID)
        } catch (_: Exception) {
            // 忽略取消通知时的异常
        }
    }
}
