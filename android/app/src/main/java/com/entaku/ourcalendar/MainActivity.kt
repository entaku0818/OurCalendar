package com.entaku.ourcalendar

import android.Manifest
import android.content.ContentUris
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.CalendarContract.Events
import android.provider.Settings
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.*
import java.time.format.DateTimeFormatter
import java.util.Locale

class MainActivity : ComponentActivity() {
    private var granted by mutableStateOf(false)
    private var busy by mutableStateOf(false)
    private var state by mutableStateOf(Snapshot())
    private var error by mutableStateOf("")
    private val repository by lazy { CalendarRepository(applicationContext) }

    private fun refresh(change: CalendarRepository.() -> Unit = {}) {
        granted = allowed()
        if (!granted) {
            state = Snapshot()
            return
        }
        if (busy) return
        busy = true
        error = ""
        lifecycleScope.launch {
            try {
                state = withContext(Dispatchers.IO) {
                    repository.change()
                    repository.read()
                }
            } catch (_: Exception) {
                error = "状態が変わったか、処理できませんでした。更新して共有先を確認してください。"
            } finally {
                busy = false
            }
        }
    }

    override fun onResume() {
        super.onResume()
        refresh()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            val permissions = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { refresh() }
            MaterialTheme(colorScheme = lightColorScheme(
                primary = Color(0xff175d63), primaryContainer = Color(0xffc6eeeb),
                surfaceContainerHigh = Color(0xffeef4f3), background = Color(0xfffafbf9)
            )) {
                Scaffold { insets ->
                    Column(Modifier.padding(insets).padding(horizontal = 16.dp)) {
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text("OurCalendar", style = MaterialTheme.typography.headlineSmall,
                                modifier = Modifier.padding(vertical = 8.dp))
                            if (granted) TextButton({ refresh() }, enabled = !busy) { Text("更新") }
                        }
                        if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                        if (error.isNotBlank()) Text(error, color = MaterialTheme.colorScheme.error)
                        if (!granted) {
                            Spacer(Modifier.height(36.dp))
                            Text("家族に伝える予定を選ぶ", style = MaterialTheme.typography.headlineSmall)
                            Text("端末に同期された予定を読み、選んだ共有先にだけコピーします。家族はいつものカレンダーで確認できます。",
                                Modifier.padding(vertical = 16.dp))
                            Button({ permissions.launch(calendarPermissions) }) { Text("カレンダーへのアクセスを許可") }
                            TextButton({ startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName"))) }) { Text("端末の設定を開く") }
                        } else if (state.books.isNotEmpty() || !busy) {
                            CalendarApp(state, busy,
                                save = { source, targets, notify -> refresh { configure(source, targets, notify) } },
                                act = { row, mode -> refresh { apply(row, mode) } })
                        }
                    }
                }
            }
        }
    }
}

private fun Slot.date(at: Long = start) = Instant.ofEpochMilli(at)
    .atZone(if (allDay) ZoneOffset.UTC else ZoneId.systemDefault())

private fun Slot.whenText(): String {
    val format = DateTimeFormatter.ofPattern(if (allDay) "M/d(E)" else "M/d(E) HH:mm", Locale.JAPAN)
    val first = date().format(format)
    val last = date(if (allDay) end - 1 else end).format(format)
    return first + (if (first == last) "" else " 〜 $last") + if (allDay) " 終日" else ""
}

@Composable
private fun CalendarApp(state: Snapshot, busy: Boolean,
    save: (Book, Set<Book>, Boolean) -> Unit, act: (Row, Mode) -> Unit) {
    var tab by remember(state.source, state.targets) { mutableIntStateOf(if (state.targets.isEmpty()) 2 else 0) }
    val count = state.rows.count { it.status.pending }
    Row {
        listOf("仕分け $count", "週の予定", "共有設定").forEachIndexed { i, label ->
            FilterChip(selected = i == tab, onClick = { tab = i }, label = { Text(label) },
                modifier = Modifier.padding(end = 6.dp))
        }
    }
    if (state.unavailable) Text("選んだカレンダーが利用できません。共有設定を確認してください。")
    when (tab) {
        0 -> Inbox(state, busy, act)
        1 -> Week(state)
        else -> Setup(state, busy, save)
    }
}

@Composable
private fun Setup(state: Snapshot, busy: Boolean, save: (Book, Set<Book>, Boolean) -> Unit) {
    var source by remember(state.source) { mutableStateOf(state.source) }
    var targets by remember(state.targets) { mutableStateOf(state.targets.toSet()) }
    val context = LocalContext.current
    var notify by remember(state.notify) { mutableStateOf(state.notify && context.canNotify()) }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { notify = it }
    var confirm by remember { mutableStateOf(false) }
    LazyColumn(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        item {
            Text("個人カレンダー", style = MaterialTheme.typography.titleLarge)
            Text("端末に同期された予定を過去7日から今後90日まで確認します。")
        }
        items(state.books) { book ->
            Row(Modifier.fillMaxWidth().clickable { source = book; targets -= book },
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                RadioButton(source == book, { source = book; targets -= book })
                Text(book.name)
            }
        }
        item {
            Text("共有先を選択", style = MaterialTheme.typography.titleLarge)
            Text("共有相手は判定できません。標準カレンダー等で家族やグループに共有済みのものを選んでください。")
            if (state.books.none { it.writable && it != source }) Text("利用できる書き込み先がありません。端末の同期設定を確認してください。")
        }
        items(state.books.filter { it.writable && it != source }) { book ->
            Row(Modifier.fillMaxWidth().clickable { targets = if (book in targets) targets - book else targets + book },
                verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Checkbox(book in targets, { targets = if (it) targets + book else targets - book })
                Text(book.name)
            }
        }
        item {
            Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
                Switch(notify, { enabled ->
                    if (enabled && Build.VERSION.SDK_INT >= 33 && !context.canNotify())
                        permission.launch(Manifest.permission.POST_NOTIFICATIONS)
                    else notify = enabled
                })
                Text("  共有忘れを毎朝確認して通知")
            }
            Text("省電力設定により通知が遅れることがあります。共有先を外しても既存のコピーは残ります。")
            Button({ confirm = true }, enabled = !busy && source != null && targets.isNotEmpty()) { Text("設定を確認") }
        }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("共有先を確認") },
        text = { Text("元の予定\n${source?.name}\n\n共有先\n${targets.joinToString("\n") { it.name }}\n\nこの段階ではコピーされません。") },
        confirmButton = { TextButton({ confirm = false; save(checkNotNull(source), targets, notify) }) { Text("保存") } },
        dismissButton = { TextButton({ confirm = false }) { Text("戻る") } })
}

@Composable
private fun Inbox(state: Snapshot, busy: Boolean, act: (Row, Mode) -> Unit) {
    var all by remember { mutableStateOf(false) }
    var choice by remember { mutableStateOf<Row?>(null) }
    var confirmation by remember { mutableStateOf<Pair<Row, Mode>?>(null) }
    val rows = state.rows.filter { all || it.status != Status.DONE }
    LazyColumn(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Text("← 非公開　　右へフリックで共有 →", style = MaterialTheme.typography.titleMedium)
            FilterChip(selected = all, onClick = { all = !all }, label = { Text("仕分け済みも表示") })
            if (state.targets.isEmpty()) Text("まず共有設定でカレンダーを選びましょう。")
            else if (rows.isEmpty()) Text("確認が必要な予定はありません。")
        }
        items(rows, key = { it.key }) { row ->
            var dx by remember { mutableFloatStateOf(0f) }
            val slot = row.event?.slot ?: row.copy
            Card(Modifier.fillMaxWidth().offset { androidx.compose.ui.unit.IntOffset(dx.toInt(), 0) }
                .pointerInput(row, busy) {
                    if (!busy && row.status.permits(Mode.DETAIL)) detectHorizontalDragGestures(
                        onDragCancel = { dx = 0f },
                        onDragEnd = {
                            when (flick(dx / density, row.status)) {
                                Flick.CHOOSE -> choice = row
                                Flick.PRIVATE -> confirmation = row to Mode.PRIVATE
                                Flick.NONE -> Unit
                            }
                            dx = 0f
                        }
                    ) { change, offset -> change.consume(); dx += offset }
                }) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(row.status.label + (row.link?.let { " ・ ${it.mode.label}" } ?: ""),
                        color = MaterialTheme.colorScheme.primary)
                    Text(slot?.title?.ifBlank { "無題" } ?: "予定を確認できません", style = MaterialTheme.typography.titleLarge)
                    slot?.let { Text(it.whenText()) }
                    Text("共有先　${row.target.name}")
                    if (row.status == Status.CONFLICT || row.status == Status.DUPLICATE) {
                        Text("自動で上書きしません。標準カレンダーで共有先を確認してください。")
                    } else {
                        Row {
                            Mode.entries.filter { row.status.permits(it) }.forEach { mode ->
                                TextButton({ confirmation = row to mode }, enabled = !busy) { Text(mode.label) }
                            }
                        }
                    }
                }
            }
        }
    }
    choice?.let { row ->
        AlertDialog(onDismissRequest = { choice = null }, title = { Text("共有する内容") },
            text = { Text("${row.event?.slot?.title}\n→ ${row.target.name}") },
            confirmButton = {
                TextButton({ choice = null; confirmation = row to Mode.DETAIL }) { Text("詳細") }
                TextButton({ choice = null; confirmation = row to Mode.BUSY }) { Text("時間のみ") }
            }, dismissButton = { TextButton({ choice = null }) { Text("戻る") } })
    }
    confirmation?.let { (row, mode) ->
        val slot = row.event?.slot
        val preview = when (mode) {
            Mode.DETAIL, Mode.BUSY -> {
                val copy = checkNotNull(slot).project(mode)
                listOf(copy.title, copy.whenText(), copy.location).filter { it.isNotEmpty() }.joinToString("\n") +
                    if (row.copy != null) "\n\n共有先のコピーを更新します。" else "\n\n共有先にコピーを作成します。"
            }
            Mode.PRIVATE -> if (row.copy == null) "この予定を共有しません。" else "共有先のコピーを削除し、非公開にします。"
            Mode.REMOVE -> "元の予定が期間外または未同期の可能性があります。共有先のコピーだけを削除します。"
        }
        AlertDialog(onDismissRequest = { confirmation = null }, title = { Text("${mode.label}で確定しますか？") },
            text = { Text("共有先　${row.target.name}\n\n" +
                (if (mode == Mode.PRIVATE || mode == Mode.REMOVE) "${(slot ?: row.copy)?.title}\n${(slot ?: row.copy)?.whenText()}\n" else "") + preview) },
            confirmButton = { TextButton({ confirmation = null; act(row, mode) }, enabled = !busy) { Text("確定") } },
            dismissButton = { TextButton({ confirmation = null }) { Text("キャンセル") } })
    }
}

@Composable
private fun Week(state: Snapshot) {
    val context = LocalContext.current
    var offset by remember { mutableIntStateOf(0) }
    val first = LocalDate.now().plusWeeks(offset.toLong())
    fun openCalendar(intent: Intent) {
        runCatching { context.startActivity(intent) }.onFailure {
            Toast.makeText(context, "カレンダーを開けませんでした", Toast.LENGTH_SHORT).show()
        }
    }
    Row {
        TextButton({ offset-- }, enabled = offset > -1) { Text("前週") }
        TextButton({ offset = 0 }) { Text("今日") }
        TextButton({ offset++ }, enabled = offset < 12) { Text("翌週") }
        TextButton({ openCalendar(Intent(Intent.ACTION_INSERT, Events.CONTENT_URI)) }) { Text("予定追加") }
    }
    LazyColumn {
        repeat(7) { day ->
            val date = first.plusDays(day.toLong())
            item {
                HorizontalDivider()
                Text(date.format(DateTimeFormatter.ofPattern("M/d(E)", Locale.JAPAN)),
                    Modifier.padding(vertical = 10.dp), style = MaterialTheme.typography.titleMedium)
            }
            items(state.agenda.filter { (_, event) ->
                val slot = event.slot
                slot.date().toLocalDate() <= date && slot.date(maxOf(slot.start, slot.end - 1)).toLocalDate() >= date
            }) { (book, event) ->
                Column(Modifier.fillMaxWidth().clickable {
                    openCalendar(Intent(Intent.ACTION_VIEW, ContentUris.withAppendedId(Events.CONTENT_URI, event.id)))
                }.padding(bottom = 12.dp)) {
                    Text(event.slot.title, style = MaterialTheme.typography.titleMedium)
                    Text(event.slot.whenText())
                    Text(book.name, color = MaterialTheme.colorScheme.primary)
                }
            }
        }
    }
}
