package com.entaku.ourcalendar

import java.security.MessageDigest
import java.util.Base64

internal fun hash(vararg data: Any?): String {
    val bytes = data.joinToString("") { value ->
        value?.toString()?.let { "${it.length}:$it" } ?: "-"
    }.toByteArray()
    return Base64.getUrlEncoder().withoutPadding()
        .encodeToString(MessageDigest.getInstance("SHA-256").digest(bytes))
}

internal enum class Mode(val label: String) {
    DETAIL("詳細"), BUSY("時間のみ"), PRIVATE("非公開"), REMOVE("コピー削除")
}

internal enum class Status(val label: String) {
    NEW("未仕分け"), CHANGED("元の予定に変更あり"), MISSING("元の予定が見つかりません"),
    CONFLICT("共有先が変更・削除されました"), DUPLICATE("同じ予定の可能性あり"), DONE("仕分け済み");

    fun permits(mode: Mode) = when (this) {
        NEW, CHANGED, DONE -> mode != Mode.REMOVE
        MISSING -> mode == Mode.REMOVE
        else -> false
    }

    val pending get() = this == NEW || this == CHANGED || this == MISSING
}

internal data class Slot(
    val start: Long, val end: Long, val allDay: Boolean, val zone: String,
    val title: String, val location: String
) {
    fun project(mode: Mode): Slot = when (mode) {
        Mode.DETAIL -> this
        Mode.BUSY -> copy(title = "予定あり", location = "")
        else -> error("非公開の予定は書き込めません")
    }

    fun matches(other: Slot) = start == other.start && end == other.end &&
        allDay == other.allDay && (other.title == title || other.title == "予定あり")

    fun signature() = hash(start, end, allDay, zone, title, location)
}

internal data class Link(
    val pair: String, val mode: Mode, val revision: String,
    val copyId: Long, val fingerprint: String, val start: Long, val end: Long
)

internal fun status(link: Link?, slot: Slot?, fingerprint: String?, duplicate: Boolean): Status {
    if (link != null && link.mode != Mode.PRIVATE) {
        if (fingerprint == null || link.fingerprint != fingerprint) return Status.CONFLICT
        if (slot == null) return Status.MISSING
    }
    if (duplicate) return Status.DUPLICATE
    if (link == null) return Status.NEW
    if (link.mode == Mode.PRIVATE) return Status.DONE
    return if (slot!!.project(link.mode).signature() == link.revision) Status.DONE else Status.CHANGED
}

internal enum class Flick { CHOOSE, PRIVATE, NONE }

internal fun flick(distanceDp: Float, status: Status) = when {
    !status.permits(Mode.DETAIL) -> Flick.NONE
    distanceDp >= 56f -> Flick.CHOOSE
    distanceDp <= -56f -> Flick.PRIVATE
    else -> Flick.NONE
}
