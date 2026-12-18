package com.deadbolt.app

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/** Shown over anything that gets blocked. Leaving it always goes to the home screen. */
class BlockedActivity : ComponentActivity() {
    private val reason = mutableStateOf("")

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge(SystemBarStyle.dark(Ink.bg.toArgb()), SystemBarStyle.dark(Ink.bg.toArgb()))
        BlockStore.init(this)
        reason.value = intent.getStringExtra(EXTRA_REASON).orEmpty()
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() = goHome()
        })
        setContent {
            DeadboltTheme {
                val state by BlockStore.state.collectAsState()
                LaunchedEffect(Unit) {
                    while (true) {
                        BlockStore.tick(this@BlockedActivity)
                        if (!BlockStore.current.active) finish()
                        delay(1000)
                    }
                }
                Box(Modifier.fillMaxSize().background(Ink.bg).grain()) {
                    Column(
                        Modifier.fillMaxSize().systemBarsPadding().padding(28.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                    ) {
                        LockDial(state.fractionLeft, Modifier.size(width = 130.dp, height = 181.dp))
                        Spacer(Modifier.size(28.dp))
                        Label("Blocked", Ink.red)
                        Spacer(Modifier.size(12.dp))
                        Text(
                            reason.value.ifEmpty { "This is blocked" },
                            fontSize = 22.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, lineHeight = 28.sp,
                        )
                        Spacer(Modifier.size(10.dp))
                        Text(
                            state.statusLine,
                            fontFamily = Mono, fontSize = 18.sp, color = Ink.muted,
                        )
                        Spacer(Modifier.size(40.dp))
                        PrintButton("Back to home", ::goHome, Modifier.fillMaxWidth(), Kind.Primary)
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        reason.value = intent.getStringExtra(EXTRA_REASON).orEmpty()
    }

    private fun goHome() {
        startActivity(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        finish()
    }

    companion object {
        private const val EXTRA_REASON = "reason"

        fun show(ctx: Context, reason: String) {
            ctx.startActivity(
                Intent(ctx, BlockedActivity::class.java)
                    .putExtra(EXTRA_REASON, reason)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            )
        }
    }
}
