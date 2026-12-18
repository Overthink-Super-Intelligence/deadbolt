package com.deadbolt.app

import android.Manifest
import android.app.admin.DevicePolicyManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import org.json.JSONArray

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Ink.bg.toArgb()),
            navigationBarStyle = SystemBarStyle.dark(Ink.bg.toArgb()),
        )
        BlockStore.init(this)
        setContent { DeadboltTheme { DeadboltApp() } }
    }
}

/** A named set of apps, sites and words, so it can be loaded again in one tap. */
data class SavedList(val name: String, val blocklist: Blocklist)

/** What's picked on the setup screen, kept between launches. */
class SetupPrefs(ctx: Context) {
    private val p = ctx.getSharedPreferences("deadbolt_setup", Context.MODE_PRIVATE)
    val apps = mutableStateListOf<String>().apply { addAll(read("apps")) }
    val sites = mutableStateListOf<String>().apply { addAll(read("sites")) }
    val keywords = mutableStateListOf<String>().apply { addAll(read("keywords")) }
    var hours by mutableIntStateOf(p.getInt("hours", 1))
    var minutes by mutableIntStateOf(p.getInt("minutes", 0))
    var passwordMode by mutableStateOf(p.getBoolean("passwordMode", false))
    val saved = mutableStateListOf<SavedList>().apply { addAll(readSaved()) }

    private fun readSaved(): List<SavedList> = try {
        val a = JSONArray(p.getString("saved", "[]"))
        List(a.length()) { i ->
            val o = a.getJSONObject(i)
            SavedList(o.getString("name"), Blocklist.fromJson(o.optJSONObject("list")))
        }
    } catch (_: Exception) {
        emptyList()
    }

    /** The list last loaded or saved, so "Update" knows what to overwrite. */
    var loadedName by mutableStateOf<String?>(null)

    /** The saved list identical to the current picks, if any. */
    val matching: SavedList?
        get() = saved.firstOrNull {
            it.blocklist.apps.toSet() == apps.toSet() && it.blocklist.sites.toSet() == sites.toSet() &&
                it.blocklist.keywords.toSet() == keywords.toSet()
        }

    /** Saves the current picks under [name], replacing a list with the same name in place. */
    fun saveCurrentAs(name: String) {
        val list = SavedList(name, blocklist)
        val i = saved.indexOfFirst { it.name.equals(name, ignoreCase = true) }
        if (i >= 0) saved[i] = list else saved += list
        loadedName = name
        save()
    }

    fun delete(list: SavedList) {
        saved.removeAll { it.name == list.name }
        if (loadedName == list.name) loadedName = null
        save()
    }

    fun load(list: SavedList) {
        loadedName = list.name
        apps.clear(); apps.addAll(list.blocklist.apps)
        sites.clear(); sites.addAll(list.blocklist.sites)
        keywords.clear(); keywords.addAll(list.blocklist.keywords)
        save()
    }

    private fun read(key: String): List<String> =
        p.getString(key, null)?.let { s -> JSONArray(s).let { a -> List(a.length()) { a.getString(it) } } } ?: emptyList()

    fun save() {
        p.edit()
            .putString("apps", JSONArray(apps.toList()).toString())
            .putString("sites", JSONArray(sites.toList()).toString())
            .putString("keywords", JSONArray(keywords.toList()).toString())
            .putInt("hours", hours)
            .putInt("minutes", minutes)
            .putBoolean("passwordMode", passwordMode)
            .putString(
                "saved",
                JSONArray(saved.map { org.json.JSONObject().put("name", it.name).put("list", it.blocklist.toJson()) }).toString(),
            )
            .apply()
    }

    val durationMs get() = (hours * 3600L + minutes * 60L) * 1000L
    val blocklist get() = Blocklist(apps.toList(), sites.toList(), keywords.toList())
}

@Composable
fun DeadboltApp() {
    val ctx = LocalContext.current
    val state by BlockStore.state.collectAsState()
    var perms by remember { mutableStateOf(Protection.status(ctx)) }
    LaunchedEffect(Unit) {
        while (true) {
            BlockStore.tick(ctx)
            perms = Protection.status(ctx)
            delay(1000)
        }
    }

    Box(Modifier.fillMaxSize().background(Ink.bg).grain()) {
        Column(
            Modifier.fillMaxSize().systemBarsPadding().imePadding().verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 24.dp),
            verticalArrangement = Arrangement.spacedBy(30.dp),
        ) {
            if (state.active) ActiveScreen(state, perms) else SetupScreen(perms)
            Spacer(Modifier.size(8.dp))
        }
    }
}

// MARK: - Setup

@Composable
fun SetupScreen(perms: Protection.Status) {
    val ctx = LocalContext.current
    val setup = remember { SetupPrefs(ctx) }
    var picking by remember { mutableStateOf(false) }
    var confirming by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var password by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    val passwordOk = password.length >= BlockStore.MIN_PASSWORD && password == confirm
    val timeOk = setup.passwordMode || setup.durationMs >= 60_000

    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        LockDial(0.7f, Modifier.size(width = 34.dp, height = 47.dp))
        Text("Deadbolt", fontSize = 32.sp, fontWeight = FontWeight.Black, letterSpacing = (-0.8).sp)
    }

    if (!perms.ready || !perms.notifications || !perms.battery) PermissionsSection(perms)

    if (setup.saved.isNotEmpty()) {
        Section("Saved lists") {
            for (list in setup.saved.toList()) {
                SavedListRow(list, loaded = setup.matching?.name == list.name, onLoad = { setup.load(list) }, onDelete = { setup.delete(list) })
            }
        }
    }

    Section("How long") {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            PrintButton("Timer", { setup.passwordMode = false; setup.save() }, kind = if (!setup.passwordMode) Kind.Selected else Kind.Plain)
            PrintButton("Until a password", { setup.passwordMode = true; setup.save() }, kind = if (setup.passwordMode) Kind.Selected else Kind.Plain)
        }
        if (setup.passwordMode) {
            Text(
                "The block stays on until this password is entered. Best if someone else types it, so you don't know it. " +
                    "If it's forgotten, there's no way to unlock early.",
                fontSize = 13.sp, lineHeight = 18.sp, color = Ink.muted,
            )
            PasswordField(password, { password = it }, "Password (at least ${BlockStore.MIN_PASSWORD} characters)")
            PasswordField(confirm, { confirm = it }, "Type it again")
            if (confirm.isNotEmpty() && confirm != password) Text("Those don't match.", fontSize = 13.sp, color = Ink.red)
        } else {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                DurationPart(setup.hours, "h", { setup.hours = (setup.hours + it).coerceIn(0, 72); setup.save() })
                DurationPart(setup.minutes, "m", { setup.minutes = (setup.minutes + it * 5).coerceIn(0, 55); setup.save() })
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((mins, label) in listOf(25 to "25m", 60 to "1h", 120 to "2h", 240 to "4h", 480 to "8h")) {
                    val selected = setup.hours * 60 + setup.minutes == mins
                    PrintButton(label, {
                        setup.hours = mins / 60; setup.minutes = mins % 60; setup.save()
                    }, kind = if (selected) Kind.Selected else Kind.Plain)
                }
            }
        }
    }

    Section("Apps") {
        ChipList(setup.apps.map { appLabel(ctx, it) }) { i -> setup.apps.removeAt(i); setup.save() }
        PrintButton("Choose apps…", { picking = true })
    }

    Section("Websites", "Subdomains too — youtube.com also blocks m.youtube.com.") {
        ChipList(setup.sites) { i -> setup.sites.removeAt(i); setup.save() }
        AddField("e.g. youtube.com") { text ->
            val d = Blocklist.normalizeDomain(text) ?: return@AddField false
            if (d !in setup.sites) setup.sites += d
            setup.save(); true
        }
    }

    Section(
        "Searches & words",
        "Blocked when they appear in a browser's address bar or are typed into a search box — Google, YouTube, Play Store and the rest. Browsers Deadbolt can't read are closed while words or sites are blocked.",
    ) {
        ChipList(setup.keywords) { i -> setup.keywords.removeAt(i); setup.save() }
        AddField("e.g. minecraft") { text ->
            val w = text.trim().lowercase()
            if (w.isEmpty()) return@AddField false
            if (w !in setup.keywords) setup.keywords += w
            setup.save(); true
        }
    }

    DeviceOwnerSection(perms)

    SaveListBar(setup)

    error?.let { Notice(it) }

    PrintButton({ confirming = true }, Modifier.fillMaxWidth(), Kind.Primary,
        enabled = perms.ready && timeOk && (!setup.passwordMode || passwordOk) && !setup.blocklist.isEmpty) {
        Text("Start block")
        Spacer(Modifier.weight(1f))
        Text(if (setup.passwordMode) "until password" else formatDuration(setup.durationMs), fontFamily = Mono)
    }
    if (!perms.ready) {
        Text("Finish the setup above to start a block.", fontSize = 13.sp, color = Ink.muted)
    }

    if (picking) {
        AppPicker(setup.apps.toSet(), onDone = { picked ->
            setup.apps.clear(); setup.apps.addAll(picked); setup.save(); picking = false
        }, onDismiss = { picking = false })
    }

    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            containerColor = Ink.raised,
            title = {
                Text(
                    if (setup.passwordMode) "Start a block until the password is entered?"
                    else "Start a ${formatDuration(setup.durationMs)} block?",
                    fontWeight = FontWeight.Bold,
                )
            },
            text = {
                Text(
                    if (setup.passwordMode) "Only that password ends it. Restarting your phone won't. Wrong guesses make you wait longer each time."
                    else "Once it starts there's no stop button. Restarting your phone or changing the clock won't end it early.",
                    color = Ink.muted,
                )
            },
            confirmButton = {
                TextButton({
                    confirming = false
                    val started = if (setup.passwordMode) BlockStore.startWithPassword(ctx, password, setup.blocklist)
                    else BlockStore.start(ctx, setup.durationMs, setup.blocklist)
                    error = if (started) null else "Couldn't start: pick something to block and a time or password."
                    if (started) { password = ""; confirm = "" }
                }) { Text("Start — I can't undo this", color = Ink.red, fontWeight = FontWeight.Bold) }
            },
            dismissButton = { TextButton({ confirming = false }) { Text("Cancel", color = Ink.cream) } },
        )
    }
}

@Composable
fun DurationPart(value: Int, unit: String, change: (Int) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        PrintButton({ change(-1) }, square = true) { Text("−", fontSize = 20.sp) }
        Row(verticalAlignment = Alignment.Bottom, modifier = Modifier.width(if (unit == "h") 62.dp else 76.dp)) {
            Text(if (unit == "m") "%02d".format(value) else "$value", fontFamily = Mono, fontSize = 40.sp, fontWeight = FontWeight.Bold)
            Text(unit, fontFamily = Mono, fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Ink.muted, modifier = Modifier.padding(bottom = 6.dp))
        }
        PrintButton({ change(1) }, square = true) { Text("+", fontSize = 20.sp) }
    }
}

@Composable
fun PermissionsSection(perms: Protection.Status) {
    val ctx = LocalContext.current
    val notifLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}

    Section("Before your first block", "Deadbolt needs these so a block can't be switched off halfway through.") {
        PermissionRow(
            "Accessibility", "Sees which app or page is open so it can block it.", perms.accessibility,
        ) { ctx.startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)) }
        if (!perms.accessibility) {
            Text(
                "If Android says it's a “restricted setting”: open App info → ⋮ → Allow restricted settings, then try again.",
                fontSize = 12.sp, color = Ink.muted, lineHeight = 17.sp,
            )
            PrintButton("Open App info", {
                ctx.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${ctx.packageName}")))
            })
        }
        PermissionRow("Display over apps", "Covers the screen if Deadbolt is ever switched off mid-block.", perms.overlay) {
            ctx.startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, Uri.parse("package:${ctx.packageName}")))
        }
        PermissionRow("Device admin", "Stops Deadbolt being uninstalled during a block.", perms.admin) {
            ctx.startActivity(
                Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN)
                    .putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, Protection.admin(ctx))
                    .putExtra(DevicePolicyManager.EXTRA_ADD_EXPLANATION, "Stops Deadbolt being uninstalled while a block is running."),
            )
        }
        PermissionRow("Notifications", "Shows the countdown. Optional.", perms.notifications) {
            if (Build.VERSION.SDK_INT >= 33) notifLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
        }
        PermissionRow("No battery limits", "Stops Android pausing the timer. Optional.", perms.battery) {
            ctx.startActivity(
                Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:${ctx.packageName}")),
            )
        }
    }
}

@Composable
fun PermissionRow(title: String, detail: String, done: Boolean, onSetUp: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) {
            Text(title, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            Text(detail, fontSize = 12.sp, color = Ink.muted, lineHeight = 16.sp)
        }
        if (done) Text("✓ On", color = Ink.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp)
        else PrintButton("Set up", onSetUp)
    }
}

@Composable
fun DeviceOwnerSection(perms: Protection.Status) {
    val ctx = LocalContext.current
    if (perms.deviceOwner) {
        Section("Device Owner mode", "On. During a block, safe mode, factory reset and uninstalling are also disabled.") {
            PrintButton("Turn off Device Owner mode", { Protection.removeDeviceOwner(ctx) })
        }
    }
}

@Composable
fun Notice(text: String) {
    Row(Modifier.fillMaxWidth().background(Ink.raised, RoundedCornerShape(6.dp))) {
        Box(Modifier.width(4.dp).padding(vertical = 0.dp).background(Ink.red).size(width = 4.dp, height = 44.dp))
        Text(text, fontSize = 14.sp, modifier = Modifier.padding(12.dp))
    }
}

// MARK: - Running block

@Composable
fun ActiveScreen(state: BlockState, perms: Protection.Status) {
    val ctx = LocalContext.current
    val fraction by animateFloatAsState(state.fractionLeft, tween(900), label = "dial")

    if (!perms.accessibility) {
        Notice("Deadbolt's Accessibility permission is off, so your phone is covered until it's back on.")
    }

    val passwordMode = state.mode == Mode.PASSWORD
    Column(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        LockDial(fraction, Modifier.size(width = 190.dp, height = 264.dp))
        Spacer(Modifier.size(20.dp))
        if (passwordMode) {
            Text("LOCKED", fontFamily = Mono, fontSize = 54.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.size(8.dp))
            Label("Until the password is entered · ${formatDuration(state.lockedMs)} so far")
        } else {
            Text(formatDuration(state.remainingMs), fontFamily = Mono, fontSize = 54.sp, fontWeight = FontWeight.Bold)
            Spacer(Modifier.size(8.dp))
            Label("Left in this block")
        }
    }

    if (passwordMode) UnlockSection(state)

    val list = state.blocklist
    Section("Blocked") {
        if (list.apps.isNotEmpty()) Row2("Apps", list.apps.joinToString(", ") { appLabel(ctx, it) })
        if (list.sites.isNotEmpty()) Row2("Sites", list.sites.joinToString(", "))
        if (list.keywords.isNotEmpty()) Row2("Words", list.keywords.joinToString(", "))
    }

    var picking by remember { mutableStateOf(false) }
    val setup = remember { SetupPrefs(ctx) }
    Section(
        "Make it stricter",
        if (passwordMode) "You can add things to a running block. Never remove them."
        else "You can add time or things to a running block. Never remove them.",
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (!passwordMode) {
                for ((mins, label) in listOf(15 to "+15m", 30 to "+30m", 60 to "+1h")) {
                    PrintButton(label, { BlockStore.extend(ctx, mins * 60_000L) })
                }
            }
            PrintButton("Add apps…", { picking = true })
        }
        if (setup.saved.isNotEmpty()) {
            Text("Add a saved list:", fontSize = 13.sp, color = Ink.muted)
            ChipList(setup.saved.map { it.name }, onClick = { i -> BlockStore.add(ctx, setup.saved[i].blocklist) }, onRemove = null)
        }
        AddField("Add a website") { text ->
            val d = Blocklist.normalizeDomain(text) ?: return@AddField false
            BlockStore.add(ctx, Blocklist(sites = listOf(d))); true
        }
        AddField("Add a word") { text ->
            if (text.isBlank()) return@AddField false
            BlockStore.add(ctx, Blocklist(keywords = listOf(text))); true
        }
    }
    if (picking) {
        AppPicker(state.blocklist.apps.toSet(), lockedIn = state.blocklist.apps.toSet(), onDone = { picked ->
            BlockStore.add(ctx, Blocklist(apps = picked)); picking = false
        }, onDismiss = { picking = false })
    }
}

/** One saved list: name and what's in it. Tap to load; the loaded one is outlined in red. */
@Composable
fun SavedListRow(list: SavedList, loaded: Boolean, onLoad: () -> Unit, onDelete: () -> Unit) {
    val shape = RoundedCornerShape(8.dp)
    val b = list.blocklist
    fun n(c: Int, w: String) = "$c $w" + if (c == 1) "" else "s"
    Row(
        Modifier.fillMaxWidth().background(Ink.raised, shape)
            .border(if (loaded) 1.5.dp else 1.dp, if (loaded) Ink.red else Ink.line, shape)
            .clickable(onClick = onLoad).padding(start = 14.dp, top = 11.dp, bottom = 11.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(list.name, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            Text("${n(b.apps.size, "app")} · ${n(b.sites.size, "site")} · ${n(b.keywords.size, "word")}", fontSize = 12.sp, color = Ink.muted)
        }
        if (loaded) Label("Loaded", Ink.red)
        Text("×", fontSize = 20.sp, color = Ink.muted, modifier = Modifier.clickable(onClick = onDelete).padding(horizontal = 12.dp, vertical = 4.dp))
    }
}

/** Under the picks: says which list they match, or offers to save / update one. */
@Composable
fun SaveListBar(setup: SetupPrefs) {
    var naming by remember { mutableStateOf(false) }
    if (setup.blocklist.isEmpty) return
    val match = setup.matching
    when {
        match != null -> Text("✓ Saved as “${match.name}”", fontSize = 14.sp, color = Ink.muted)
        naming -> Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            AddField("List name, e.g. Lock in") { name ->
                if (name.isBlank()) return@AddField false
                setup.saveCurrentAs(name.trim()); naming = false; true
            }
            PrintButton("Cancel", { naming = false })
        }
        else -> Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val loaded = setup.loadedName?.takeIf { n -> setup.saved.any { it.name == n } }
            if (loaded != null) PrintButton("Update “$loaded”", { setup.saveCurrentAs(loaded) })
            PrintButton("Save as new list…", { naming = true })
        }
    }
}

@Composable
fun UnlockSection(state: BlockState) {
    val ctx = LocalContext.current
    var password by remember { mutableStateOf("") }
    var message by remember { mutableStateOf<String?>(null) }
    val waitMs = (state.retryAtLockedMs - state.lockedMs).coerceAtLeast(0)
    Section("Unlock") {
        PasswordField(password, { password = it }, "Password")
        PrintButton("Unlock", {
            message = when (val r = BlockStore.unlock(ctx, password)) {
                UnlockResult.Unlocked, UnlockResult.NotLocked -> null
                is UnlockResult.Wrong -> if (r.waitMs > 0) "Wrong password. Try again in ${formatDuration(r.waitMs)}." else "Wrong password."
                is UnlockResult.Wait -> "Too many wrong guesses. Try again in ${formatDuration(r.waitMs)}."
            }
            password = ""
        }, enabled = password.isNotEmpty() && waitMs == 0L)
        if (waitMs > 0) Text("Next try in ${formatDuration(waitMs)}", fontSize = 13.sp, color = Ink.red, fontFamily = Mono)
        else message?.let { Text(it, fontSize = 13.sp, color = Ink.red) }
    }
}

fun appLabel(ctx: Context, pkg: String): String = try {
    ctx.packageManager.getApplicationLabel(ctx.packageManager.getApplicationInfo(pkg, 0)).toString()
} catch (_: Exception) {
    pkg
}

@Suppress("unused")
private fun Modifier.outline() = border(1.dp, Ink.line, RoundedCornerShape(7.dp))
