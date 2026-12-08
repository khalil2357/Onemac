package com.macremote.android.ui.components

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

@Composable
fun MacRemoteLogo(
    modifier: Modifier = Modifier,
    size: Dp = 40.dp,
    darkTheme: Boolean = isSystemInDarkTheme()
) {
    Canvas(modifier = modifier.size(size)) {
        val w = this.size.width
        val h = this.size.height
        val bgGradient = if (darkTheme) {
            Brush.linearGradient(
                colors = listOf(Color(0xFF0D1F45), Color(0xFF0B7BB3)),
                start = Offset.Zero,
                end = Offset(w, h)
            )
        } else {
            Brush.linearGradient(
                colors = listOf(Color(0xFF1B4AD1), Color(0xFF0AA3D6)),
                start = Offset.Zero,
                end = Offset(w, h)
            )
        }

        val radius = w * 0.26f
        drawRoundRect(
            brush = bgGradient,
            cornerRadius = CornerRadius(radius, radius)
        )

        val borderColor = if (darkTheme) Color.White.copy(alpha = 0.24f) else Color.Black.copy(alpha = 0.08f)
        drawRoundRect(
            color = borderColor,
            cornerRadius = CornerRadius(radius, radius),
            style = Stroke(width = w * 0.03f)
        )

        // Mac display frame
        drawRoundRect(
            color = Color.White.copy(alpha = 0.94f),
            topLeft = Offset(w * 0.16f, h * 0.23f),
            size = Size(w * 0.52f, h * 0.35f),
            cornerRadius = CornerRadius(w * 0.06f, w * 0.06f),
            style = Stroke(width = w * 0.055f)
        )

        // Stand
        drawRoundRect(
            color = Color.White.copy(alpha = 0.88f),
            topLeft = Offset(w * 0.32f, h * 0.62f),
            size = Size(w * 0.20f, h * 0.045f),
            cornerRadius = CornerRadius(w * 0.02f, w * 0.02f)
        )

        // Overlapping Phone card
        val phoneLeft = w * 0.56f
        val phoneTop = h * 0.40f
        val phoneW = w * 0.28f
        val phoneH = h * 0.43f
        drawRoundRect(
            brush = Brush.verticalGradient(listOf(Color(0xFF28E0DB), Color(0xFF1278E8))),
            topLeft = Offset(phoneLeft, phoneTop),
            size = Size(phoneW, phoneH),
            cornerRadius = CornerRadius(w * 0.07f, w * 0.07f)
        )
        drawRoundRect(
            color = Color.White,
            topLeft = Offset(phoneLeft, phoneTop),
            size = Size(phoneW, phoneH),
            cornerRadius = CornerRadius(w * 0.07f, w * 0.07f),
            style = Stroke(width = w * 0.04f)
        )

        // Cursor pointer inside phone
        val cx = phoneLeft + phoneW * 0.36f
        val cy = phoneTop + phoneH * 0.32f
        val cursor = Path().apply {
            moveTo(cx, cy)
            lineTo(cx, cy + h * 0.14f)
            lineTo(cx + w * 0.045f, cy + h * 0.105f)
            lineTo(cx + w * 0.095f, cy + h * 0.145f)
            lineTo(cx + w * 0.115f, cy + h * 0.085f)
            close()
        }
        drawPath(cursor, color = Color.White)

        // Wireless arc
        drawArc(
            color = Color(0xFF7BEBFF),
            startAngle = -55f,
            sweepAngle = 70f,
            useCenter = false,
            topLeft = Offset(w * 0.30f, h * 0.30f),
            size = Size(w * 0.18f, h * 0.18f),
            style = Stroke(width = w * 0.035f, cap = StrokeCap.Round)
        )
    }
}
