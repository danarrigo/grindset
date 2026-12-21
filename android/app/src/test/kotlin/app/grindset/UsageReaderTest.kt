package app.grindset

import android.app.usage.UsageEvents
import org.junit.Assert.assertEquals
import org.junit.Test

class UsageReaderTest {
    @Test
    fun unblockedTimeIsKept() {
        assertEquals(listOf(10L to 20L), withoutBlocked("com.example.video", 10L, 20L, emptyList()))
    }

    @Test
    fun otherAppsBlocksAreIgnored() {
        assertEquals(listOf(10L to 20L), withoutBlocked("com.example.video", 10L, 20L, listOf(Triple("com.example.chat", 12L, 15L))))
    }

    @Test
    fun aBlockInsideSplitsTheInterval() {
        assertEquals(listOf(10L to 12L, 15L to 20L), withoutBlocked("com.example.video", 10L, 20L, listOf(Triple("com.example.video", 12L, 15L))))
    }

    @Test
    fun blocksAtTheEdgesTrimTheInterval() {
        val pkg = "com.example.video"
        assertEquals(listOf(15L to 20L), withoutBlocked(pkg, 10L, 20L, listOf(Triple(pkg, 5L, 15L))))
        assertEquals(listOf(10L to 15L), withoutBlocked(pkg, 10L, 20L, listOf(Triple(pkg, 15L, 25L))))
    }

    @Test
    fun aCoveringOrOpenBlockRemovesEverything() {
        val pkg = "com.example.video"
        assertEquals(emptyList<Pair<Long, Long>>(), withoutBlocked(pkg, 10L, 20L, listOf(Triple(pkg, 10L, 20L))))
        assertEquals(emptyList<Pair<Long, Long>>(), withoutBlocked(pkg, 10L, 20L, listOf(Triple(pkg, 5L, Long.MAX_VALUE))))
    }

    @Test
    fun severalBlocksLeaveTheGapsBetweenThem() {
        val pkg = "com.example.video"
        assertEquals(
            listOf(0L to 10L, 20L to 30L, 40L to 50L),
            withoutBlocked(pkg, 0L, 50L, listOf(Triple(pkg, 10L, 20L), Triple(pkg, 30L, 40L), Triple(pkg, 60L, 70L))),
        )
    }

    @Test
    fun anEmptyOrBackwardBlockRemovesNothing() {
        val pkg = "com.example.video"
        assertEquals(listOf(10L to 20L), withoutBlocked(pkg, 10L, 20L, listOf(Triple(pkg, 15L, 15L))))
        assertEquals(listOf(10L to 20L), withoutBlocked(pkg, 10L, 20L, listOf(Triple(pkg, 18L, 12L))))
    }

    private fun replay(vararg events: Triple<Int, String?, Long>): List<Triple<String, Long, Long>> {
        val records = mutableListOf<Triple<String, Long, Long>>()
        val replay = ForegroundReplay(ResumedActivities(stopEvents = true)) { pkg, start, end -> records.add(Triple(pkg, start, end)) }
        for ((type, pkg, at) in events) replay.apply(type, pkg, "$pkg/Main", at)
        replay.close(1_000L)
        return records
    }

    @Test
    fun aRebootWithoutShutdownEndsUseAtTheLastEvent() {
        val pkg = "com.example.video"
        assertEquals(
            listOf(Triple(pkg, 10L, 40L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 10L),
                Triple(UsageEvents.Event.USER_INTERACTION, pkg, 40L),
                Triple(UsageEvents.Event.DEVICE_STARTUP, null, 500L),
            ),
        )
    }

    @Test
    fun aShutdownStillEndsUseWhenItHappens() {
        val pkg = "com.example.video"
        assertEquals(
            listOf(Triple(pkg, 10L, 60L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 10L),
                Triple(UsageEvents.Event.DEVICE_SHUTDOWN, null, 60L),
                Triple(UsageEvents.Event.DEVICE_STARTUP, null, 500L),
            ),
        )
    }

    @Test
    fun anActivityOpeningItsOwnClassKeepsBeingTracked() {
        val pkg = "com.example.reader"
        assertEquals(
            listOf(Triple(pkg, 10L, 20L), Triple(pkg, 21L, 1_000L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 10L),
                Triple(UsageEvents.Event.ACTIVITY_PAUSED, pkg, 20L),
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 21L),
                Triple(UsageEvents.Event.ACTIVITY_STOPPED, pkg, 22L),
            ),
        )
    }
}
