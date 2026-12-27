package com.entaku.ourcalendar

import android.Manifest
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.provider.CalendarContract.Calendars as C
import android.provider.CalendarContract.Events as E
import android.provider.CalendarContract.Instances as I
import org.json.JSONObject
import java.time.LocalDate
import java.time.ZoneId
import java.util.TimeZone

internal val calendarPermissions = arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR)
internal fun Context.allowed() = calendarPermissions.all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

internal data class Book(val id: Long, val key: String, val name: String, val writable: Boolean)
internal data class Event(val id: Long, val identity: String, val slot: Slot)
internal data class Row(
    val key: String, val target: Book, val event: Event?, val link: Link?,
    val status: Status, val copy: Slot?
)
internal data class Snapshot(
    val books: List<Book> = emptyList(), val source: Book? = null,
    val targets: List<Book> = emptyList(), val rows: List<Row> = emptyList(),
    val agenda: List<Pair<Book, Event>> = emptyList(), val notify: Boolean = false,
    val unavailable: Boolean = false
)

private fun Cursor.text(column: String) = getString(getColumnIndexOrThrow(column)).orEmpty()
private fun Cursor.number(column: String) = getLong(getColumnIndexOrThrow(column))
private fun Cursor.slot(begin: String, end: String): Slot {
    val allDay = number(E.ALL_DAY) != 0L
    return Slot(number(begin), number(end), allDay,
        if (allDay) "UTC" else text(E.EVENT_TIMEZONE).ifBlank { TimeZone.getDefault().id },
        text(E.TITLE), text(E.EVENT_LOCATION))
}

private fun Link.json() = JSONObject().put("pair", pair).put("mode", mode.name)
    .put("revision", revision).put("id", copyId).put("fingerprint", fingerprint)
    .put("start", start).put("end", end).toString()

private fun decode(raw: String) = JSONObject(raw).run {
    Link(getString("pair"), Mode.valueOf(getString("mode")), getString("revision"),
        getLong("id"), getString("fingerprint"), getLong("start"), getLong("end"))
}

private val common = arrayOf(E.ALL_DAY, E.EVENT_TIMEZONE, E.TITLE, E.EVENT_LOCATION)
private val observed = common + arrayOf(
    E._ID, E.CALENDAR_ID, E.DTSTART, E.DTEND, E.DESCRIPTION, E.RRULE, E.RDATE, E.DURATION,
    E.EXRULE, E.EXDATE, E.DELETED, E.HAS_ALARM, E.HAS_ATTENDEE_DATA, E.STATUS,
    E.AVAILABILITY, E.ACCESS_LEVEL, E.ORGANIZER, E.CUSTOM_APP_URI, E.EVENT_END_TIMEZONE
)

// Compare the observed row again in the UPDATE/DELETE statement.
private data class Copy(val slot: Slot, val columns: Map<String, String?>) {
    val fingerprint = hash(*columns.values.toTypedArray())
    val where = columns.entries.joinToString(" AND ") { (k, v) -> if (v == null) "$k IS NULL" else "$k = ?" }
    val args = columns.values.filterNotNull().toTypedArray()
}

internal class CalendarRepository(private val context: Context) {
    private val resolver = context.contentResolver
    private val prefs = context.getSharedPreferences("deviceSharing", Context.MODE_PRIVATE)

    private fun <T> query(uri: Uri, projection: Array<String>, where: String? = null,
                          args: Array<String>? = null, parse: (Cursor) -> T): List<T> =
        checkNotNull(resolver.query(uri, projection, where, args, null)).use { cursor ->
            buildList { while (cursor.moveToNext()) add(parse(cursor)) }
        }

    private fun books() = query(C.CONTENT_URI, arrayOf(C._ID, C.ACCOUNT_NAME, C.ACCOUNT_TYPE,
        C.CALENDAR_DISPLAY_NAME, C.CALENDAR_ACCESS_LEVEL, C.OWNER_ACCOUNT),
        "${C.CALENDAR_ACCESS_LEVEL} >= ${C.CAL_ACCESS_READ} AND ${C.SYNC_EVENTS} = 1") {
        val id = it.number(C._ID)
        val account = it.text(C.ACCOUNT_NAME)
        Book(id, hash(id, account, it.text(C.ACCOUNT_TYPE), it.text(C.OWNER_ACCOUNT)),
            "${it.text(C.CALENDAR_DISPLAY_NAME)} · $account (#$id)",
            it.number(C.CALENDAR_ACCESS_LEVEL) >= C.CAL_ACCESS_CONTRIBUTOR)
    }

    private fun events(book: Book, start: Long, end: Long): List<Event> {
        val uri = I.CONTENT_URI.buildUpon().apply {
            ContentUris.appendId(this, start)
            ContentUris.appendId(this, end)
        }.build()
        return query(uri, common + arrayOf(I.EVENT_ID, I.BEGIN, I.END, E.RRULE, E.RDATE,
            E.ORIGINAL_ID, E.ORIGINAL_INSTANCE_TIME),
            "${I.CALENDAR_ID} = ? AND ${E.DELETED} = 0 AND (${E.STATUS} IS NULL OR ${E.STATUS} != ${E.STATUS_CANCELED})",
            arrayOf(book.id.toString())) {
            val id = it.number(I.EVENT_ID)
            val slot = it.slot(I.BEGIN, I.END)
            val series = it.text(E.ORIGINAL_ID).ifBlank { id.toString() }
            val occurrence = when {
                it.text(E.ORIGINAL_INSTANCE_TIME).isNotEmpty() -> it.number(E.ORIGINAL_INSTANCE_TIME)
                it.text(E.RRULE).isNotEmpty() || it.text(E.RDATE).isNotEmpty() -> slot.start
                else -> 0L
            }
            Event(id, hash(series, occurrence), slot)
        }.distinctBy { it.identity }
    }

    private fun copy(book: Book, id: Long): Copy? {
        if (id <= 0L) return null
        return query(ContentUris.withAppendedId(E.CONTENT_URI, id), observed) { c ->
            if (c.number(E.CALENDAR_ID) != book.id || c.number(E.DELETED) != 0L ||
                c.text(E.RRULE).isNotBlank() || c.text(E.RDATE).isNotBlank()) null
            else Copy(c.slot(E.DTSTART, E.DTEND), observed.associateWith { c.getString(c.getColumnIndexOrThrow(it)) })
        }.singleOrNull()
    }

    fun read(): Snapshot {
        check(context.allowed())
        val books = books()
        val source = books.find { it.key == prefs.getString("source", "") }
        val selected = prefs.getStringSet("targets", emptySet()).orEmpty()
        val targets = books.filter { it.key in selected && it.writable && it != source }
        val base = Snapshot(books, source, targets, notify = prefs.getBoolean("notify", false),
            unavailable = selected.isNotEmpty() && (source == null || targets.size != selected.size))
        if (source == null) return base
        val today = LocalDate.now()
        val from = today.minusDays(7).atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val until = today.plusDays(91).atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli()
        val links = prefs.all.filterKeys { it.startsWith("link:") }.mapValues { decode(it.value as String) }
        // Never treat a previously managed copy as a new personal event on direction reversal.
        val managedIds = links.values.mapNotNull { it.copyId.takeIf { id -> id > 0L } }.toSet()
        val originals = events(source, from, until).filterNot { it.id in managedIds }
        val agenda = originals.map { source to it }.toMutableList()
        val rows = mutableListOf<Row>()
        for (target in targets) {
            val others = events(target, from, until)
            agenda += others.map { target to it }
            val pair = hash(source.key, target.key)
            val seen = mutableSetOf<String>()
            for (event in originals) {
                val key = "link:" + hash(pair, event.identity)
                seen += key
                val link = links[key]
                val saved = link?.let { copy(target, it.copyId) }
                val duplicate = others.any { it.id != link?.copyId && event.slot.matches(it.slot) }
                rows += Row(key, target, event, link, status(link, event.slot, saved?.fingerprint, duplicate), saved?.slot)
            }
            for ((key, link) in links) {
                if (key in seen || pair != link.pair || link.mode == Mode.PRIVATE ||
                    link.start >= until || link.end <= from) continue
                val saved = copy(target, link.copyId)
                rows += Row(key, target, null, link, status(link, null, saved?.fingerprint, false), saved?.slot)
            }
        }
        return base.copy(rows = rows.sortedBy { it.event?.slot?.start ?: it.link?.start },
            agenda = agenda.sortedBy { it.second.slot.start })
    }

    fun configure(source: Book, targets: Set<Book>, notify: Boolean) {
        val current = books()
        require(source in current && targets.isNotEmpty() &&
            targets.all { it.writable && it in current && it != source })
        check(prefs.edit().putString("source", source.key)
            .putStringSet("targets", targets.map { it.key }.toSet())
            .putBoolean("notify", notify).commit())
        ReminderWorker.schedule(context, notify)
    }

    fun apply(row: Row, mode: Mode) = synchronized(writeLock) {
        val snapshot = read()
        val source = checkNotNull(snapshot.source)
        check(snapshot.rows.singleOrNull { it.key == row.key } == row && row.status.permits(mode))
        val previous = row.link?.takeIf { it.mode != Mode.PRIVATE }
        val saved = previous?.let { link ->
            checkNotNull(copy(row.target, link.copyId)).also { check(it.fingerprint == link.fingerprint) }
        }
        val editor = prefs.edit()
        if (mode == Mode.REMOVE || mode == Mode.PRIVATE) {
            if (saved != null) {
                check(resolver.delete(E.CONTENT_URI, saved.where, saved.args) == 1)
            }
            if (mode == Mode.REMOVE) {
                check(editor.remove(row.key).commit())
                return@synchronized
            }
        }
        val slot = checkNotNull(row.event).slot
        var link = Link(hash(source.key, row.target.key), mode, "", 0L, "", slot.start, slot.end)
        if (mode != Mode.PRIVATE) {
            val projected = slot.project(mode)
            val values = ContentValues().apply {
                put(E.TITLE, projected.title)
                put(E.EVENT_LOCATION, projected.location)
                put(E.ALL_DAY, if (slot.allDay) 1 else 0)
                put(E.DTSTART, slot.start)
                put(E.DTEND, slot.end)
                put(E.EVENT_TIMEZONE, slot.zone)
            }
            val id = if (saved == null) {
                values.put(E.CALENDAR_ID, row.target.id)
                ContentUris.parseId(checkNotNull(resolver.insert(E.CONTENT_URI, values)))
            } else {
                check(resolver.update(E.CONTENT_URI, values, saved.where, saved.args) == 1)
                checkNotNull(previous).copyId
            }
            val result = copy(row.target, id)
            val fingerprint = result?.takeIf { it.slot == projected }?.fingerprint.orEmpty()
            link = link.copy(copyId = id, revision = projected.signature(), fingerprint = fingerprint)
        }
        check(editor.putString(row.key, link.json()).commit())
    }

    companion object {
        private val writeLock = Any()
    }
}
