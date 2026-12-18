package com.deadbolt.app

import android.content.Context
import android.content.SharedPreferences
import android.os.SystemClock
import android.provider.Settings
import android.util.Base64
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.PBEKeySpec
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONObject

enum class Mode { TIMER, PASSWORD }

data class BlockState(
    val active: Boolean = false,
    val mode: Mode = Mode.TIMER,
    /** Timer mode: counted down with elapsedRealtime, so changing the clock does nothing. */
    val remainingMs: Long = 0,
    val totalMs: Long = 0,
    /** How long this block has been running (both modes). */
    val lockedMs: Long = 0,
    val blocklist: Blocklist = Blocklist(),
    /** Password mode: salted PBKDF2 hash. The password itself is never stored. */
    val passwordHash: String = "",
    val passwordSalt: String = "",
    val failedAttempts: Int = 0,
    /** No unlock attempts until [lockedMs] reaches this (backs off after wrong guesses). */
    val retryAtLockedMs: Long = 0,
    /** elapsedRealtime at the last tick, and which boot it belongs to. */
    val lastElapsed: Long = 0,
    val bootCount: Int = -1,
) {
    val fractionLeft: Float
        get() = when {
            mode == Mode.PASSWORD -> 1f
            totalMs > 0 -> (remainingMs.toFloat() / totalMs).coerceIn(0f, 1f)
            else -> 0f
        }

    /** Short human status: "12:34 left" or "Locked until the password is entered". */
    val statusLine: String
        get() = if (mode == Mode.PASSWORD) "Locked until the password is entered" else "${formatDuration(remainingMs)} left"
}

sealed interface UnlockResult {
    data object Unlocked : UnlockResult
    data class Wrong(val waitMs: Long) : UnlockResult
    data class Wait(val waitMs: Long) : UnlockResult
    data object NotLocked : UnlockResult
}

/**
 * The single source of truth for the running block. Every component calls [tick];
 * it's idempotent (it only ever counts the time since the last tick), so having
 * several tickers just makes the countdown more reliable.
 *
 * There is deliberately no stop(): a timer block ends only when [tick] runs it down,
 * and a password block only when [unlock] gets the right password.
 */
object BlockStore {
    private const val MAX_MS = 30L * 24 * 3600 * 1000
    private const val MIN_MS = 60_000L
    const val MIN_PASSWORD = 4

    private val _state = MutableStateFlow(BlockState())
    val state: StateFlow<BlockState> = _state
    val current: BlockState get() = _state.value

    private var prefs: SharedPreferences? = null

    @Synchronized
    fun init(ctx: Context) {
        if (prefs != null) return
        val p = ctx.applicationContext.getSharedPreferences("deadbolt_state", Context.MODE_PRIVATE)
        prefs = p
        _state.value = p.getString("state", null)?.let(::fromJson) ?: BlockState()
    }

    private fun bootCount(ctx: Context) =
        Settings.Global.getInt(ctx.contentResolver, Settings.Global.BOOT_COUNT, 0)

    @Synchronized
    fun tick(ctx: Context) {
        init(ctx)
        val s = _state.value
        val now = SystemClock.elapsedRealtime()
        val boot = bootCount(ctx)
        // After a reboot elapsedRealtime restarts from zero: time spent switched off
        // doesn't count, so turning the phone off and on doesn't shorten a block.
        val delta = if (boot == s.bootCount && now >= s.lastElapsed) now - s.lastElapsed else 0L
        if (!s.active) {
            _state.value = s.copy(lastElapsed = now, bootCount = boot)
            return
        }
        val next = s.copy(lockedMs = s.lockedMs + delta, lastElapsed = now, bootCount = boot)
        if (s.mode == Mode.TIMER) {
            val remaining = s.remainingMs - delta
            if (remaining <= 0) return finish(ctx, now, boot)
            save(next.copy(remainingMs = remaining))
        } else {
            save(next)
        }
    }

    private fun finish(ctx: Context, now: Long, boot: Int) {
        save(BlockState(lastElapsed = now, bootCount = boot))
        Protection.applyDeviceOwnerLocks(ctx, false)
        BlockService.notifyFinished(ctx)
    }

    /** Starts a timer block, or, if one is already running, merges into it (never weakening it). */
    @Synchronized
    fun start(ctx: Context, durationMs: Long, list: Blocklist): Boolean {
        tick(ctx)
        val l = clean(ctx, list)
        val d = durationMs.coerceIn(0, MAX_MS)
        val s = _state.value
        if (s.active) {
            if (s.mode == Mode.TIMER) {
                val remaining = maxOf(s.remainingMs, d)
                save(s.copy(blocklist = s.blocklist.merged(l), remainingMs = remaining, totalMs = maxOf(s.totalMs, remaining)))
            } else {
                save(s.copy(blocklist = s.blocklist.merged(l)))
            }
        } else {
            if (d < MIN_MS || l.isEmpty) return false
            save(BlockState(active = true, remainingMs = d, totalMs = d, blocklist = l, lastElapsed = s.lastElapsed, bootCount = s.bootCount))
        }
        began(ctx)
        return true
    }

    /** Starts a block that lasts until [password] is entered. */
    @Synchronized
    fun startWithPassword(ctx: Context, password: String, list: Blocklist): Boolean {
        tick(ctx)
        val l = clean(ctx, list)
        val s = _state.value
        if (s.active || l.isEmpty || password.length < MIN_PASSWORD) return false
        val salt = ByteArray(16).also { SecureRandom().nextBytes(it) }
        save(
            BlockState(
                active = true, mode = Mode.PASSWORD, blocklist = l,
                passwordHash = hash(password, salt), passwordSalt = b64(salt),
                lastElapsed = s.lastElapsed, bootCount = s.bootCount,
            ),
        )
        began(ctx)
        return true
    }

    @Synchronized
    fun unlock(ctx: Context, password: String): UnlockResult {
        tick(ctx)
        val s = _state.value
        if (!s.active || s.mode != Mode.PASSWORD) return UnlockResult.NotLocked
        if (s.lockedMs < s.retryAtLockedMs) return UnlockResult.Wait(s.retryAtLockedMs - s.lockedMs)
        val salt = Base64.decode(s.passwordSalt, Base64.NO_WRAP)
        val ok = MessageDigest.isEqual(hash(password, salt).toByteArray(), s.passwordHash.toByteArray())
        if (ok) {
            finish(ctx, s.lastElapsed, s.bootCount)
            return UnlockResult.Unlocked
        }
        // 3 free tries, then 30s, 1m, 2m, 4m… capped at 15 minutes between guesses.
        val failed = s.failedAttempts + 1
        val wait = if (failed < 3) 0L else minOf(30_000L shl (failed - 3).coerceAtMost(5), 15 * 60_000L)
        save(s.copy(failedAttempts = failed, retryAtLockedMs = s.lockedMs + wait))
        return UnlockResult.Wrong(wait)
    }

    @Synchronized
    fun extend(ctx: Context, ms: Long) {
        tick(ctx)
        val s = _state.value
        if (!s.active || s.mode != Mode.TIMER || ms <= 0) return
        save(s.copy(remainingMs = minOf(s.remainingMs + ms, MAX_MS), totalMs = s.totalMs + ms))
        BlockService.refresh(ctx)
    }

    @Synchronized
    fun add(ctx: Context, list: Blocklist) {
        tick(ctx)
        val s = _state.value
        if (!s.active) return
        save(s.copy(blocklist = s.blocklist.merged(clean(ctx, list))))
    }

    private fun began(ctx: Context) {
        Protection.applyDeviceOwnerLocks(ctx, true)
        BlockService.start(ctx)
    }

    private fun clean(ctx: Context, list: Blocklist): Blocklist {
        val n = list.normalized()
        val protected = Protection.protectedPackages(ctx)
        return n.copy(apps = n.apps.filter { it !in protected })
    }

    private fun hash(password: String, salt: ByteArray): String {
        val spec = PBEKeySpec(password.toCharArray(), salt, 120_000, 256)
        return b64(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).encoded)
    }

    private fun b64(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)

    private fun save(s: BlockState) {
        _state.value = s
        prefs?.edit()?.putString("state", toJson(s).toString())?.apply()
    }

    private fun toJson(s: BlockState) = JSONObject()
        .put("active", s.active)
        .put("mode", s.mode.name)
        .put("remainingMs", s.remainingMs)
        .put("totalMs", s.totalMs)
        .put("lockedMs", s.lockedMs)
        .put("blocklist", s.blocklist.toJson())
        .put("passwordHash", s.passwordHash)
        .put("passwordSalt", s.passwordSalt)
        .put("failedAttempts", s.failedAttempts)
        .put("retryAtLockedMs", s.retryAtLockedMs)
        .put("lastElapsed", s.lastElapsed)
        .put("bootCount", s.bootCount)

    private fun fromJson(text: String): BlockState? = try {
        val o = JSONObject(text)
        BlockState(
            active = o.optBoolean("active"),
            mode = runCatching { Mode.valueOf(o.optString("mode", "TIMER")) }.getOrDefault(Mode.TIMER),
            remainingMs = o.optLong("remainingMs"),
            totalMs = o.optLong("totalMs"),
            lockedMs = o.optLong("lockedMs"),
            blocklist = Blocklist.fromJson(o.optJSONObject("blocklist")),
            passwordHash = o.optString("passwordHash"),
            passwordSalt = o.optString("passwordSalt"),
            failedAttempts = o.optInt("failedAttempts"),
            retryAtLockedMs = o.optLong("retryAtLockedMs"),
            lastElapsed = o.optLong("lastElapsed"),
            bootCount = o.optInt("bootCount", -1),
        )
    } catch (_: Exception) {
        null
    }
}

fun formatDuration(ms: Long): String {
    val s = ((ms + 999) / 1000).coerceAtLeast(0)
    val h = s / 3600
    val m = (s % 3600) / 60
    val sec = s % 60
    return if (h > 0) "%d:%02d:%02d".format(h, m, sec) else "%02d:%02d".format(m, sec)
}
