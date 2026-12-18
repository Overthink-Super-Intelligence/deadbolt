package com.deadbolt.app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat

/**
 * Foreground service for the length of a block: keeps the countdown ticking, shows it
 * in a notification, and — if the blocker's Accessibility permission gets switched off —
 * covers the whole screen until it's switched back on. No blocker, no phone.
 */
class BlockService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var ticks = 0
    private var overlay: View? = null
    private var overlayText: TextView? = null
    private var snoozedUntil = 0L

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        running = true
        BlockStore.init(this)
        createChannels(this)
        val n = buildNotification(BlockStore.current)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(ONGOING_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(ONGOING_ID, n)
        }
        handler.post(loop)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_REFRESH) ticks = 0 // re-post the notification next tick
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        handler.removeCallbacksAndMessages(null)
        removeOverlay()
        super.onDestroy()
    }

    private val loop = object : Runnable {
        override fun run() {
            BlockStore.tick(this@BlockService)
            val s = BlockStore.current
            if (!s.active) {
                removeOverlay()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return
            }
            if (ticks++ % 15 == 0) {
                getSystemService(NotificationManager::class.java).notify(ONGOING_ID, buildNotification(s))
            }
            guard(s)
            handler.postDelayed(this, 1000)
        }
    }

    private fun guard(s: BlockState) {
        val off = !Protection.isAccessibilityOn(this)
        if (off && Protection.canOverlay(this) && SystemClock.elapsedRealtime() > snoozedUntil) {
            showOverlay()
            overlayText?.text = "A block is still running (${s.statusLine.lowercase()}). " +
                "Turn Deadbolt back on in Accessibility settings to use your phone."
        } else if (!off) {
            removeOverlay()
        }
    }

    private fun showOverlay() {
        if (overlay != null) return
        val dp = resources.displayMetrics.density
        val title = TextView(this).apply {
            text = "Deadbolt is switched off"
            setTextColor(CREAM)
            textSize = 26f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
        }
        val body = TextView(this).apply {
            setTextColor(MUTED)
            textSize = 16f
            gravity = Gravity.CENTER
            setPadding(0, (14 * dp).toInt(), 0, (28 * dp).toInt())
        }
        val button = TextView(this).apply {
            text = "Turn it back on"
            setTextColor(CREAM)
            textSize = 17f
            typeface = Typeface.DEFAULT_BOLD
            gravity = Gravity.CENTER
            setPadding((24 * dp).toInt(), (16 * dp).toInt(), (24 * dp).toInt(), (16 * dp).toInt())
            background = GradientDrawable().apply { setColor(RED); cornerRadius = 10 * dp }
            setOnClickListener {
                // Give them a moment to flip the switch, then cover the screen again if they didn't.
                snoozedUntil = SystemClock.elapsedRealtime() + 25_000
                removeOverlay()
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            }
        }
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(BG)
            setPadding((32 * dp).toInt(), 0, (32 * dp).toInt(), 0)
            addView(title)
            addView(body)
            addView(button)
        }
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
            PixelFormat.OPAQUE,
        )
        try {
            getSystemService(WindowManager::class.java).addView(root, params)
            overlay = root
            overlayText = body
        } catch (_: Exception) {
        }
    }

    private fun removeOverlay() {
        overlay?.let { runCatching { getSystemService(WindowManager::class.java).removeView(it) } }
        overlay = null
        overlayText = null
    }

    private fun buildNotification(s: BlockState): android.app.Notification {
        val timer = s.mode == Mode.TIMER
        return NotificationCompat.Builder(this, CHANNEL_ONGOING)
            .setSmallIcon(R.drawable.ic_stat_lock)
            .setContentTitle("Block running")
            .setContentText(if (timer) "Ends when the timer runs out" else "Locked until the password is entered")
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(timer)
            .setWhen(System.currentTimeMillis() + s.remainingMs)
            .setUsesChronometer(timer)
            .setChronometerCountDown(timer)
            .setColor(RED)
            .setContentIntent(openApp(this))
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    companion object {
        @Volatile var running = false
        private const val ONGOING_ID = 1
        private const val DONE_ID = 2
        private const val CHANNEL_ONGOING = "block"
        private const val CHANNEL_DONE = "done"
        private const val ACTION_REFRESH = "refresh"

        private const val BG = 0xFF171513.toInt()
        private const val CREAM = 0xFFEFE5CF.toInt()
        private const val MUTED = 0x99EFE5CF.toInt()
        private const val RED = 0xFFE5432A.toInt()

        fun start(ctx: Context) {
            if (running) return
            try {
                ContextCompat.startForegroundService(ctx, Intent(ctx, BlockService::class.java))
            } catch (_: Exception) {
                // Android can refuse a background start; the accessibility service keeps
                // enforcing and ticking regardless, and retries this every second.
            }
        }

        fun refresh(ctx: Context) {
            if (!running) return start(ctx)
            runCatching { ctx.startService(Intent(ctx, BlockService::class.java).setAction(ACTION_REFRESH)) }
        }

        fun notifyFinished(ctx: Context) {
            createChannels(ctx)
            val n = NotificationCompat.Builder(ctx, CHANNEL_DONE)
                .setSmallIcon(R.drawable.ic_stat_lock)
                .setContentTitle("Block finished")
                .setContentText("Everything is unblocked.")
                .setColor(RED)
                .setAutoCancel(true)
                .setContentIntent(openApp(ctx))
                .build()
            runCatching { ctx.getSystemService(NotificationManager::class.java).notify(DONE_ID, n) }
        }

        private fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(
            ctx, 0, Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        private fun createChannels(ctx: Context) {
            val nm = ctx.getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_ONGOING, "Running block", NotificationManager.IMPORTANCE_LOW)
                    .apply { setShowBadge(false) },
            )
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL_DONE, "Block finished", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
    }
}

/** Resumes a block after a restart or an app update. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        BlockStore.init(context)
        BlockStore.tick(context)
        if (BlockStore.current.active) {
            Protection.applyDeviceOwnerLocks(context, true)
            BlockService.start(context)
        }
    }
}
