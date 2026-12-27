package com.entaku.ourcalendar

import org.junit.Assert.*
import org.junit.Test

class PolicyTest {
    private val original = Slot(100, 200, false, "Asia/Tokyo", "通院", "病院")
    private val busy = original.project(Mode.BUSY)
    private val link = Link("pair", Mode.BUSY, busy.signature(), 8, "safe", 100, 200)

    @Test fun flickOnlyOpensChoiceOrPrivateOnEligibleRows() {
        assertEquals(Flick.CHOOSE, flick(56f, Status.NEW))
        assertEquals(Flick.PRIVATE, flick(-80f, Status.CHANGED))
        assertEquals(Flick.NONE, flick(44f, Status.DONE))
        listOf(Status.CONFLICT, Status.DUPLICATE, Status.MISSING).forEach {
            assertEquals(Flick.NONE, flick(-100f, it))
            assertEquals(Flick.NONE, flick(100f, it))
        }
    }

    @Test fun busyHidesDetails() {
        assertEquals("予定あり", busy.title)
        assertEquals("", busy.location)
        assertEquals(original.start, busy.start)
        assertEquals(original, original.project(Mode.DETAIL))
        assertTrue(runCatching { original.project(Mode.PRIVATE) }.isFailure)
    }

    @Test fun protectedCopiesCannotBeOverwrittenOrDeleted() {
        listOf(null, "different").forEach { changed ->
            val protected = status(link, original, changed, false)
            assertEquals(Status.CONFLICT, protected)
            assertFalse(Mode.entries.any { protected.permits(it) })
            assertEquals(Status.CONFLICT, status(link, null, changed, false))
        }
    }

    @Test fun missingOnlyPermitsExplicitRemoval() {
        val missing = status(link, null, "safe", false)
        assertEquals(Status.MISSING, missing)
        assertEquals(listOf(Mode.REMOVE), Mode.entries.filter { missing.permits(it) })
        assertFalse(Status.NEW.permits(Mode.REMOVE))
    }

    @Test fun duplicateDetection() {
        assertTrue(original.matches(busy))
        assertTrue(original.matches(original))
        assertFalse(original.matches(original.copy(start = 111)))
        assertEquals(Status.DUPLICATE, status(null, original, null, true))
        assertEquals(Status.NEW, status(null, original, null, false))
        assertFalse(Mode.entries.any { Status.DUPLICATE.permits(it) })
    }

    @Test fun changeDetectionUsesOnlySharedFields() {
        assertEquals(Status.DONE, status(link, original.copy(title = "秘密"), "safe", false))
        assertEquals(Status.CHANGED, status(link, original.copy(start = 115), "safe", false))
        assertEquals(Status.DONE, status(link.copy(mode = Mode.PRIVATE), original, null, false))
    }

    @Test fun groupAndOccurrenceKeysAreIndependent() {
        assertNotEquals(hash("a", "b"), hash("a", "c"))
        assertNotEquals(hash("a", "bc"), hash("ab", "c"))
        assertNotEquals(hash("abc", 1), hash("abc", 2))
    }
}
