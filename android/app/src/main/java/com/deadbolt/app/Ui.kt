package com.deadbolt.app

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PointMode
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.foundation.Canvas
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.cos
import kotlin.math.min
import kotlin.math.sin

/** The icon's inks, printed on black. Same values as the Mac app. */
object Ink {
    val bg = Color(0xFF171513)
    val raised = Color(0xFF221F1C)
    val face = Color(0xFF100E0D)
    val cream = Color(0xFFEFE5CF)
    val muted = cream.copy(alpha = 0.5f)
    val line = cream.copy(alpha = 0.14f)
    val red = Color(0xFFE5432A)
    val redShadow = Color(0xFF7A2214)
}

val Mono = FontFamily.Monospace

@Composable
fun DeadboltTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = darkColorScheme(
            primary = Ink.red, onPrimary = Ink.cream, background = Ink.bg, onBackground = Ink.cream,
            surface = Ink.raised, onSurface = Ink.cream, surfaceContainerHigh = Ink.raised,
            onSurfaceVariant = Ink.muted, outline = Ink.line, error = Ink.red,
        ),
    ) {
        CompositionLocalProvider(LocalContentColor provides Ink.cream, content = content)
    }
}

/** Static film grain, seeded so it doesn't shimmer. */
fun Modifier.grain(): Modifier = drawWithCache {
    val rnd = java.util.Random(0x4D6163426C6F636BL)
    val n = (size.width * size.height / 240f).toInt()
    val light = ArrayList<Offset>(n / 2)
    val dark = ArrayList<Offset>(n / 2)
    repeat(n) {
        val o = Offset(rnd.nextFloat() * size.width, rnd.nextFloat() * size.height)
        if (rnd.nextFloat() < 0.55f) light += o else dark += o
    }
    onDrawBehind {
        drawPoints(light, PointMode.Points, Color.White.copy(alpha = 0.035f), strokeWidth = 2.6f)
        drawPoints(dark, PointMode.Points, Color.Black.copy(alpha = 0.28f), strokeWidth = 2.6f)
    }
}

enum class Kind { Primary, Plain, Selected }

/** Flat button with a hard, unblurred offset shadow, like a misprinted second ink. */
@Composable
fun PrintButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    kind: Kind = Kind.Plain,
    enabled: Boolean = true,
    square: Boolean = false,
    content: @Composable RowScope.() -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val primary = kind == Kind.Primary
    val shape = RoundedCornerShape(if (primary) 10.dp else 7.dp)
    val shadow = if (pressed || !enabled) 0.dp else if (primary) 5.dp else 3.dp
    val press = if (pressed) 2.dp else 0.dp
    val fill = when (kind) { Kind.Primary -> Ink.red; Kind.Selected -> Ink.cream; Kind.Plain -> Ink.raised }
    val fg = if (kind == Kind.Selected) Ink.bg else Ink.cream

    Box(modifier.alpha(if (enabled) 1f else 0.35f)) {
        Box(
            Modifier.matchParentSize().offset(shadow, shadow)
                .background(if (primary) Ink.redShadow else Color.Black, shape),
        )
        Row(
            Modifier
                .then(if (primary) Modifier.fillMaxWidth() else Modifier)
                .then(if (square) Modifier.size(42.dp) else Modifier)
                .offset(press, press)
                .background(fill, shape)
                .border(1.dp, if (kind == Kind.Plain) Ink.line else Color.Transparent, shape)
                .clickable(source, null, enabled = enabled, onClick = onClick)
                .padding(
                    horizontal = if (square) 0.dp else if (primary) 22.dp else 14.dp,
                    vertical = if (square) 0.dp else if (primary) 18.dp else 10.dp,
                ),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = if (square) Arrangement.Center else Arrangement.Start,
        ) {
            CompositionLocalProvider(
                LocalContentColor provides fg,
                LocalTextStyle provides TextStyle(
                    color = fg,
                    fontSize = if (primary) 17.sp else 14.sp,
                    fontWeight = if (primary) FontWeight.Black else FontWeight.SemiBold,
                ),
                content = { content() },
            )
        }
    }
}

@Composable
fun PrintButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, kind: Kind = Kind.Plain, enabled: Boolean = true) =
    PrintButton(onClick, modifier, kind, enabled) { Text(text) }

/** Section with a printed-label heading and a hairline rule. */
@Composable
fun Section(label: String, caption: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Label(label)
            Box(Modifier.weight(1f).height(1.dp).background(Ink.line))
        }
        caption?.let { Text(it, fontSize = 13.sp, lineHeight = 18.sp, color = Ink.muted) }
        content()
    }
}

@Composable
fun Label(text: String, color: Color = Ink.muted) =
    Text(text.uppercase(), fontSize = 11.sp, fontWeight = FontWeight.Black, letterSpacing = 2.2.sp, color = color)

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ChipList(items: List<String>, onClick: ((Int) -> Unit)? = null, onRemove: ((Int) -> Unit)?) {
    if (items.isEmpty()) {
        Text("Nothing yet", fontSize = 14.sp, color = Ink.muted.copy(alpha = 0.3f))
        return
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
        items.forEachIndexed { i, item ->
            Row(
                Modifier.background(Ink.raised, CircleShape).border(1.dp, Ink.line, CircleShape)
                    .then(if (onClick != null) Modifier.clickable { onClick(i) } else Modifier)
                    .padding(start = 12.dp, end = if (onRemove != null) 6.dp else 12.dp, top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(item, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                if (onRemove != null) {
                    Text(
                        "×", fontSize = 16.sp, color = Ink.muted,
                        modifier = Modifier.clickable { onRemove(i) }.padding(horizontal = 6.dp),
                    )
                }
            }
        }
    }
}

@Composable
fun AddField(placeholder: String, onAdd: (String) -> Boolean) {
    var text by remember { mutableStateOf("") }
    val add = { if (onAdd(text)) text = "" }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        BasicTextField(
            value = text,
            onValueChange = { text = it },
            singleLine = true,
            textStyle = TextStyle(color = Ink.cream, fontSize = 15.sp),
            cursorBrush = SolidColor(Ink.cream),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { add() }),
            modifier = Modifier.weight(1f),
            decorationBox = { inner ->
                Box(
                    Modifier.background(Ink.raised, RoundedCornerShape(7.dp))
                        .border(1.dp, Ink.line, RoundedCornerShape(7.dp))
                        .padding(horizontal = 12.dp, vertical = 12.dp),
                ) {
                    if (text.isEmpty()) Text(placeholder, color = Ink.cream.copy(alpha = 0.26f), fontSize = 15.sp)
                    inner()
                }
            },
        )
        PrintButton("Add", add, enabled = text.isNotBlank())
    }
}

/**
 * The padlock whose body is a timer dial — the same drawing as the app icon, in dark inks.
 * [fraction] is the share of the block still to go; the red wedge shrinks clockwise.
 */
@Composable
fun LockDial(fraction: Float, modifier: Modifier = Modifier) {
    Canvas(modifier) {
        // Geometry in icon units: dial radius 250, whole lock 500 × 695.
        val u = min(size.width / 500f, size.height / 695f)
        val c = Offset(size.width / 2, (size.height - 695 * u) / 2 + 445 * u)
        fun pt(a: Double, r: Float, o: Offset = c) =
            Offset(o.x + (cos(a) * r * u).toFloat(), o.y + (sin(a) * r * u).toFloat())

        // Shackle
        val arcC = Offset(c.x, c.y - 296 * u)
        val shackle = Path().apply {
            moveTo(c.x - 116 * u, c.y - 120 * u)
            lineTo(c.x - 116 * u, arcC.y)
            arcTo(Rect(arcC, 116 * u), 180f, 180f, false)
            lineTo(c.x + 116 * u, c.y - 120 * u)
        }
        drawPath(shackle, Ink.cream, style = Stroke(width = 66 * u, cap = StrokeCap.Butt))

        // Body + face
        drawCircle(Ink.cream, 250 * u, c)
        drawCircle(Ink.face, 202 * u, c)

        // Time left: red wedge from 12 o'clock, running anticlockwise, slightly off-register.
        val f = fraction.coerceIn(0f, 1f).toDouble()
        val start = -Math.PI / 2
        val sweep = 2 * Math.PI * f
        if (f > 0.001) {
            val off = Offset(c.x + 5 * u, c.y + 4 * u)
            val steps = maxOf(2, (120 * f).toInt())
            val wedge = Path().apply {
                moveTo(off.x, off.y)
                for (i in 0..steps) {
                    val p = pt(start - sweep * i / steps, 168f, off)
                    lineTo(p.x, p.y)
                }
                close()
            }
            drawPath(wedge, Ink.red)
        }

        // Ticks
        for (i in 0 until 60) {
            val a = i / 60.0 * 2 * Math.PI - Math.PI / 2
            val major = i % 5 == 0
            drawLine(Ink.cream, pt(a, if (major) 172f else 184f), pt(a, 193f), strokeWidth = (if (major) 13 else 5) * u)
        }

        // Hand + hub
        drawLine(Ink.cream, c, pt(start - sweep, 142f), strokeWidth = 18 * u, cap = StrokeCap.Round)
        drawCircle(Ink.cream, 30 * u, c)
        drawCircle(Ink.face, 10 * u, c)
    }
}

@Composable
fun Row2(label: String, value: String) {
    Row(verticalAlignment = Alignment.Top) {
        Text(label, fontSize = 14.sp, color = Ink.muted, modifier = Modifier.width(92.dp))
        Text(value, fontSize = 15.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
fun PasswordField(value: String, onChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier) {
    BasicTextField(
        value = value,
        onValueChange = onChange,
        singleLine = true,
        textStyle = TextStyle(color = Ink.cream, fontSize = 16.sp, fontFamily = Mono),
        cursorBrush = SolidColor(Ink.cream),
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, imeAction = ImeAction.Done),
        modifier = modifier.fillMaxWidth(),
        decorationBox = { inner ->
            Box(
                Modifier.background(Ink.raised, RoundedCornerShape(7.dp))
                    .border(1.dp, Ink.line, RoundedCornerShape(7.dp))
                    .padding(horizontal = 12.dp, vertical = 12.dp),
            ) {
                if (value.isEmpty()) Text(placeholder, color = Ink.cream.copy(alpha = 0.26f), fontSize = 15.sp)
                inner()
            }
        },
    )
}
