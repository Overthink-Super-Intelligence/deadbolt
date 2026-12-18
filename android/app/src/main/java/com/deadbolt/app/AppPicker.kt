package com.deadbolt.app

import android.content.Intent
import androidx.compose.foundation.Image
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.core.graphics.drawable.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private data class AppEntry(val pkg: String, val label: String)

/**
 * Full-screen list of installed apps with checkboxes. [lockedIn] apps (already part of a
 * running block) are shown ticked and can't be unticked.
 */
@Composable
fun AppPicker(
    selected: Set<String>,
    lockedIn: Set<String> = emptySet(),
    onDone: (List<String>) -> Unit,
    onDismiss: () -> Unit,
) {
    val ctx = LocalContext.current
    val picked = remember { mutableStateListOf<String>().apply { addAll(selected) } }
    var apps by remember { mutableStateOf<List<AppEntry>?>(null) }
    var query by remember { mutableStateOf("") }

    LaunchedEffect(Unit) {
        apps = withContext(Dispatchers.IO) {
            val pm = ctx.packageManager
            val protected = Protection.protectedPackages(ctx)
            pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0)
                .map { it.activityInfo.packageName }
                .distinct()
                .filter { it !in protected }
                .map { AppEntry(it, appLabel(ctx, it)) }
                .sortedBy { it.label.lowercase() }
        }
    }

    Dialog(onDismiss, DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.fillMaxSize().background(Ink.bg).grain().systemBarsPadding().padding(20.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Choose apps", fontSize = 26.sp, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
                PrintButton("Done", { onDone(picked.toList()) }, kind = Kind.Selected)
            }
            Spacer(Modifier.size(16.dp))
            BasicTextField(
                value = query,
                onValueChange = { query = it },
                singleLine = true,
                textStyle = TextStyle(color = Ink.cream, fontSize = 15.sp),
                cursorBrush = SolidColor(Ink.cream),
                modifier = Modifier.fillMaxWidth(),
                decorationBox = { inner ->
                    Box(
                        Modifier.background(Ink.raised, RoundedCornerShape(7.dp))
                            .border(1.dp, Ink.line, RoundedCornerShape(7.dp)).padding(12.dp),
                    ) {
                        if (query.isEmpty()) Text("Search apps", color = Ink.cream.copy(alpha = 0.26f), fontSize = 15.sp)
                        inner()
                    }
                },
            )
            Spacer(Modifier.size(8.dp))
            val list = apps
            if (list == null) {
                Text("Loading…", color = Ink.muted, modifier = Modifier.padding(top = 20.dp))
            } else {
                val shown = list.filter { query.isBlank() || it.label.contains(query.trim(), ignoreCase = true) }
                LazyColumn(Modifier.fillMaxWidth()) {
                    items(shown, key = { it.pkg }) { app ->
                        val on = app.pkg in picked
                        val locked = app.pkg in lockedIn
                        Row(
                            Modifier.fillMaxWidth()
                                .clickable(enabled = !locked) { if (on) picked.remove(app.pkg) else picked.add(app.pkg) }
                                .padding(vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            AppIcon(app.pkg)
                            Text(app.label, fontSize = 16.sp, modifier = Modifier.weight(1f))
                            Box(
                                Modifier.size(22.dp)
                                    .background(if (on) Ink.red else Ink.raised, RoundedCornerShape(5.dp))
                                    .border(1.dp, if (on) Ink.red else Ink.line, RoundedCornerShape(5.dp)),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (on) Text(if (locked) "•" else "✓", fontSize = 13.sp, fontWeight = FontWeight.Black)
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun AppIcon(pkg: String) {
    val ctx = LocalContext.current
    val icon: ImageBitmap? = remember(pkg) {
        runCatching { ctx.packageManager.getApplicationIcon(pkg).toBitmap(96, 96).asImageBitmap() }.getOrNull()
    }
    if (icon != null) Image(icon, null, Modifier.size(36.dp)) else Spacer(Modifier.size(36.dp))
}
