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

    private fun replay(vararg events: Triple<Int, String?, Long>, stopEvents: Boolean = true): List<Triple<String, Long, Long>> {
        val records = mutableListOf<Triple<String, Long, Long>>()
        val replay = ForegroundReplay(ResumedActivities(stopEvents)) { pkg, start, end -> records.add(Triple(pkg, start, end)) }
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
            listOf(Triple(pkg, 10L, 1_000L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 10L),
                Triple(UsageEvents.Event.ACTIVITY_PAUSED, pkg, 20L),
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 21L),
                Triple(UsageEvents.Event.ACTIVITY_STOPPED, pkg, 22L),
            ),
        )
    }

    @Test
    fun bothAppsInSplitScreenAreCounted() {
        val video = "com.example.video"
        val browser = "com.example.browser"
        assertEquals(
            listOf(Triple(video, 10L, 41L), Triple(browser, 20L, 1_000L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, video, 10L),
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, browser, 20L),
                Triple(UsageEvents.Event.ACTIVITY_PAUSED, video, 40L),
                Triple(UsageEvents.Event.ACTIVITY_STOPPED, video, 41L),
            ),
        )
    }

    @Test
    fun pictureInPictureCountsUntilItCloses() {
        val video = "com.example.video"
        assertEquals(
            listOf(Triple(video, 10L, 60L), Triple("com.launcher", 20L, 1_000L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, video, 10L),
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, "com.launcher", 20L),
                Triple(UsageEvents.Event.ACTIVITY_PAUSED, video, 21L),
                Triple(UsageEvents.Event.ACTIVITY_STOPPED, video, 60L),
            ),
        )
    }

    @Test
    fun anOlderActivityThatStopsLateKeepsTheNewOneTracked() {
        val pkg = "com.example.reader"
        val records = mutableListOf<Triple<String, Long, Long>>()
        val replay = ForegroundReplay(ResumedActivities(stopEvents = true)) { app, start, end -> records.add(Triple(app, start, end)) }
        for ((type, at) in listOf(
            UsageEvents.Event.ACTIVITY_RESUMED to 1_000L,
            UsageEvents.Event.ACTIVITY_PAUSED to 2_000L,
            UsageEvents.Event.ACTIVITY_RESUMED to 2_100L,
            UsageEvents.Event.ACTIVITY_STOPPED to 32_000L,
        )) replay.apply(type, pkg, "$pkg/Main", at)
        replay.close(600_000L)
        assertEquals(listOf(Triple(pkg, 1_000L, 600_000L)), records)
    }

    @Test
    fun aBlockWithTheClockSetAheadRemovesOnlyTheTimeItCovered() {
        val pkg = "com.example.video"
        val block = Triple(pkg, 1_000L, blockEnd(1_000L, 30_000L, 18_001_000L))
        assertEquals(listOf(31_000L to 18_100_000L), withoutBlocked(pkg, 1_000L, 18_100_000L, listOf(block)))
    }

    @Test
    fun aBlockStillUpCoversItsTimeBeforeAndAfterTheClockWasSet() {
        val pkg = "com.example.video"
        fun used(start: Long, end: Long, now: Long) = withoutBlocked(pkg, start, end, openPeriods(pkg, 100_000L, 30_000L, now))
        assertEquals(listOf(90_000L to 100_000L), used(90_000L, 130_000L, 130_000L))
        // 2 seconds ahead, and then hours ahead.
        assertEquals(emptyList<Pair<Long, Long>>(), used(100_000L, 132_000L, 132_000L))
        assertEquals(listOf(130_000L to 18_070_000L), used(100_000L, 18_100_000L, 18_100_000L))
        // Set back.
        assertEquals(listOf(40_000L to 50_000L), used(40_000L, 80_000L, 80_000L))
    }

    @Test
    fun aCrashEndsUse() {
        val pkg = "com.example.video"
        assertEquals(
            listOf(Triple(pkg, 10L, 30L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 10L),
                Triple(UsageEvents.Event.ACTIVITY_STOPPED, pkg, 30L),
            ),
        )
    }

    @Test
    fun aDarkScreenEndsEveryAppOnIt() {
        val video = "com.example.video"
        val browser = "com.example.browser"
        assertEquals(
            listOf(Triple(video, 10L, 40L), Triple(browser, 20L, 40L), Triple(video, 60L, 1_000L), Triple(browser, 60L, 1_000L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, video, 10L),
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, browser, 20L),
                Triple(UsageEvents.Event.SCREEN_NON_INTERACTIVE, "android", 40L),
                Triple(UsageEvents.Event.SCREEN_INTERACTIVE, "android", 60L),
            ),
        )
    }

    @Test
    fun aCardScreenThatOpensByItselfStopsTheAppUnderIt() {
        val chat = "com.example.chat"
        val card = "com.vivo.seclient"
        assertEquals(
            listOf(Triple(chat, 10L, 20L), Triple(chat, 90L, 1_000L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, chat, 10L),
                // Paused but not stopped: still visible around the card.
                Triple(UsageEvents.Event.ACTIVITY_PAUSED, chat, 19L),
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, card, 20L),
                Triple(UsageEvents.Event.ACTIVITY_PAUSED, card, 90L),
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, chat, 91L),
                Triple(UsageEvents.Event.ACTIVITY_STOPPED, card, 92L),
            ),
        )
    }

    @Test
    fun aPauseEndsUseBeforeAndroid10() {
        val pkg = "com.example.video"
        assertEquals(
            listOf(Triple(pkg, 10L, 20L)),
            replay(
                Triple(UsageEvents.Event.ACTIVITY_RESUMED, pkg, 10L),
                Triple(UsageEvents.Event.ACTIVITY_PAUSED, pkg, 20L),
                stopEvents = false,
            ),
        )
    }
}
