package com.deadbolt.app

import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.PowerManager
import android.os.UserManager
import android.provider.Settings
import android.telecom.TelecomManager
import androidx.core.app.NotificationManagerCompat

/** Permission checks and the extra locks available in Device Owner mode. */
object Protection {
    fun admin(ctx: Context) = ComponentName(ctx, DeadboltAdmin::class.java)
    private fun dpm(ctx: Context) = ctx.getSystemService(DevicePolicyManager::class.java)

    fun isAdminActive(ctx: Context) = dpm(ctx).isAdminActive(admin(ctx))
    fun isDeviceOwner(ctx: Context) = dpm(ctx).isDeviceOwnerApp(ctx.packageName)

    fun isAccessibilityOn(ctx: Context): Boolean {
        val enabled = Settings.Secure.getString(ctx.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        val me = ComponentName(ctx, BlockerService::class.java)
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == me }
    }

    fun canOverlay(ctx: Context) = Settings.canDrawOverlays(ctx)
    fun notificationsOn(ctx: Context) = NotificationManagerCompat.from(ctx).areNotificationsEnabled()
    fun batteryUnrestricted(ctx: Context) =
        ctx.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(ctx.packageName)

    /** In Device Owner mode a block also disables safe mode, factory reset and uninstalling. */
    private val ownerRestrictions = listOf(UserManager.DISALLOW_SAFE_BOOT, UserManager.DISALLOW_FACTORY_RESET)

    fun applyDeviceOwnerLocks(ctx: Context, on: Boolean) {
        if (!isDeviceOwner(ctx)) return
        val d = dpm(ctx)
        val a = admin(ctx)
        try {
            d.setUninstallBlocked(a, ctx.packageName, on)
            for (r in ownerRestrictions) if (on) d.addUserRestriction(a, r) else d.clearUserRestriction(a, r)
        } catch (_: SecurityException) {
        }
    }

    /** Only allowed when no block is running; otherwise Device Owner mode can't be removed. */
    fun removeDeviceOwner(ctx: Context) {
        if (BlockStore.current.active || !isDeviceOwner(ctx)) return
        applyDeviceOwnerLocks(ctx, false)
        @Suppress("DEPRECATION")
        dpm(ctx).clearDeviceOwnerApp(ctx.packageName)
    }

    /** Never blocked, whatever is picked: blocking these would break the phone, not block anything. */
    fun protectedPackages(ctx: Context): Set<String> {
        val pm = ctx.packageManager
        val set = mutableSetOf(
            ctx.packageName, "com.android.systemui", "com.android.phone", "com.android.emergency",
            "com.android.server.telecom",
        )
        pm.resolveActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo?.packageName?.let { set += it }
        try {
            ctx.getSystemService(TelecomManager::class.java)?.defaultDialerPackage?.let { set += it }
        } catch (_: Exception) {
        }
        return set
    }

    data class Status(
        val accessibility: Boolean,
        val overlay: Boolean,
        val admin: Boolean,
        val notifications: Boolean,
        val battery: Boolean,
        val deviceOwner: Boolean,
    ) {
        /** What has to be on before a block can start. */
        val ready get() = accessibility && overlay && admin
    }

    fun status(ctx: Context) = Status(
        accessibility = isAccessibilityOn(ctx),
        overlay = canOverlay(ctx),
        admin = isAdminActive(ctx),
        notifications = Build.VERSION.SDK_INT < 33 || notificationsOn(ctx),
        battery = batteryUnrestricted(ctx),
        deviceOwner = isDeviceOwner(ctx),
    )
}

/** Device admin: while active, Android won't uninstall Deadbolt without turning this off first. */
class DeadboltAdmin : DeviceAdminReceiver() {
    override fun onDisableRequested(context: Context, intent: Intent): CharSequence {
        BlockStore.init(context)
        return if (BlockStore.current.active) {
            "A block is running. Turning this off won't end it, and the timer keeps going."
        } else {
            "Without this, Deadbolt can be uninstalled in the middle of a block."
        }
    }
}
