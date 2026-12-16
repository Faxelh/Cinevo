package com.faxel.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Cancel
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.faxel.app.R
import com.faxel.app.data.Prefs
import com.faxel.app.data.SubtitleFormat
import com.faxel.app.data.VideoQuiz

/** Quiz sur la vidéo en cours, construit avec ses sous-titres. */
@Composable
fun VideoQuizDialog(cues: List<SubtitleFormat.Cue>, onReplay: (Long) -> Unit, onDismiss: () -> Unit) {
    val moments = listOf(stringResource(R.string.vq_start), stringResource(R.string.vq_middle), stringResource(R.string.vq_end))
    var questions by remember { mutableStateOf(VideoQuiz.make(cues, moments)) }
    var index by remember { mutableIntStateOf(0) }
    var picked by remember { mutableStateOf<Int?>(null) }
    var score by remember { mutableIntStateOf(0) }
    var streak by remember { mutableIntStateOf(0) }
    var bestStreak by remember { mutableIntStateOf(0) }
    val accent = MaterialTheme.colorScheme.primary

    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.close)) } },
        title = { Text(stringResource(R.string.vq_title)) },
        text = {
            Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                when {
                    questions.isEmpty() -> {
                        Text(stringResource(R.string.vq_empty_title), color = Ink, fontWeight = FontWeight.Bold)
                        Text(stringResource(R.string.vq_empty), color = Muted, fontSize = 13.sp)
                    }
                    index >= questions.size -> {
                        val best = Prefs.prefs.getInt("videoQuizBest", 0)
                        Text("🏆", fontSize = 48.sp, modifier = Modifier.align(Alignment.CenterHorizontally))
                        Text(stringResource(R.string.vq_score, score), color = Ink, fontSize = 26.sp, fontWeight = FontWeight.Bold,
                            modifier = Modifier.align(Alignment.CenterHorizontally))
                        Text(stringResource(R.string.vq_best_streak, bestStreak), color = Muted, modifier = Modifier.align(Alignment.CenterHorizontally))
                        Text(stringResource(R.string.vq_record, best), color = Muted, modifier = Modifier.align(Alignment.CenterHorizontally))
                        Button(onClick = {
                            questions = VideoQuiz.make(cues, moments)
                            index = 0; score = 0; streak = 0; bestStreak = 0; picked = null
                        }, modifier = Modifier.fillMaxWidth()) { Text(stringResource(R.string.vq_again)) }
                    }
                    else -> {
                        val q = questions[index]
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(stringResource(R.string.vq_question_n, index + 1, questions.size), color = Muted, fontSize = 13.sp, modifier = Modifier.weight(1f))
                            if (streak >= 2) Text("🔥 $streak  ", color = Color(0xFFFF9F0A), fontWeight = FontWeight.Bold, fontSize = 13.sp)
                            Text(stringResource(R.string.vq_score, score), color = Ink, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                        }
                        LinearProgressIndicator(progress = { index.toFloat() / questions.size }, modifier = Modifier.fillMaxWidth())
                        Text(
                            stringResource(when (q.kind) {
                                VideoQuiz.Kind.Blank -> R.string.vq_blank
                                VideoQuiz.Kind.Next -> R.string.vq_next
                                VideoQuiz.Kind.Moment -> R.string.vq_moment
                            }),
                            color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold,
                        )
                        Text("« ${q.context} »", color = Ink, fontStyle = FontStyle.Italic, fontSize = 15.sp,
                            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Ink.copy(alpha = 0.07f)).padding(12.dp))
                        q.options.forEachIndexed { i, option ->
                            val bgColor = when {
                                picked == null -> Ink.copy(alpha = 0.06f)
                                i == q.answer -> Color(0x3834C759)
                                i == picked -> Color(0x33FF453A)
                                else -> Ink.copy(alpha = 0.06f)
                            }
                            Row(
                                Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(bgColor)
                                    .clickable(enabled = picked == null) {
                                        picked = i
                                        if (i == q.answer) {
                                            streak++
                                            bestStreak = maxOf(bestStreak, streak)
                                            score += 10 + minOf(streak - 1, 5) * 2
                                        } else streak = 0
                                    }
                                    .padding(12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(option, color = Ink, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, modifier = Modifier.weight(1f))
                                if (picked != null && i == q.answer) Icon(Icons.Rounded.CheckCircle, null, tint = Color(0xFF34C759))
                                else if (picked == i) Icon(Icons.Rounded.Cancel, null, tint = Color(0xFFFF453A))
                            }
                        }
                        if (picked != null) {
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                OutlinedButton(onClick = { onReplay(q.timeMs) }) { Text(stringResource(R.string.vq_replay)) }
                                Spacer(Modifier.weight(1f))
                                Button(onClick = {
                                    picked = null
                                    index++
                                    if (index >= questions.size) {
                                        val best = Prefs.prefs.getInt("videoQuizBest", 0)
                                        if (score > best) Prefs.prefs.edit().putInt("videoQuizBest", score).apply()
                                    }
                                }) { Text(stringResource(if (index + 1 < questions.size) R.string.vq_following else R.string.vq_result)) }
                            }
                        }
                    }
                }
            }
        },
    )
}
