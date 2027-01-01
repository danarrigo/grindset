package app.grindset

import android.app.usage.UsageEvents
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AppBlockerTest {
    @Test
    fun blockedPeriodsRoundTrip() {
        val periods = listOf(Triple("com.example.video", 1_000L, 2_000L), Triple("com.example.chat", 3_000L, 4_000L))
        assertEquals("com.example.video,1000,2000;com.example.chat,3000,4000", encodeBlockedPeriods(periods))
        assertEquals(periods, parseBlockedPeriods(encodeBlockedPeriods(periods)))
    }

    @Test
    fun parsingSkipsDamagedEntries() {
        assertEquals(emptyList<Triple<String, Long, Long>>(), parseBlockedPeriods(""))
        assertEquals(
            listOf(Triple("com.example.ok", 5L, 6L)),
            parseBlockedPeriods("com.example.short,1;com.example.text,a,2;com.example.ok,5,6;com.example.long,1,2,3;com.example.end,1,"),
        )
    }

    @Test
    fun recordingKeepsOnlyRecentClosedPeriods() {
        val keep = 3 * 86_400_000L
        val end = 10 * 86_400_000L
        val existing = listOf(
            Triple("com.example.old", 0L, end - keep),
            Triple("com.example.recent", end - keep, end - keep + 1),
            Triple("com.example.open", end - 10L, Long.MAX_VALUE),
        )
        assertEquals(
            listOf(Triple("com.example.recent", end - keep, end - keep + 1), Triple("com.example.new", end - 5L, end)),
            withRecordedPeriod(existing, "com.example.new", end - 5L, end, keep),
        )
    }

    @Test
    fun theNewestResumedActivityIsInFront() {
        val resumed = ResumedActivities(stopEvents = true)
        assertTrue(resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.example.app", "com.example.app/Main", 1L))
        assertTrue(resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.launcher", "com.launcher/Home", 2L))
        assertEquals("com.launcher", resumed.packages.last())
        assertTrue(resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.example.app", "com.example.app/Main", 3L))
        assertEquals("com.example.app", resumed.packages.last())
        assertTrue(resumed.apply(UsageEvents.Event.ACTIVITY_PAUSED, "com.example.app", "com.example.app/Main", 4L))
        assertEquals("com.launcher", resumed.packages.last())
    }

    @Test
    fun shutdownAndStartupForgetEveryActivity() {
        for (type in listOf(UsageEvents.Event.DEVICE_SHUTDOWN, UsageEvents.Event.DEVICE_STARTUP)) {
            val resumed = ResumedActivities(stopEvents = true)
            resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.example.app", "com.example.app/Main", 1L)
            assertTrue(resumed.apply(type, null, "", 2L))
            assertTrue(resumed.packages.isEmpty())
        }
    }

    @Test
    fun otherEventsChangeNothing() {
        val resumed = ResumedActivities(stopEvents = true)
        resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.example.app", "com.example.app/Main", 1L)
        assertFalse(resumed.apply(UsageEvents.Event.SCREEN_NON_INTERACTIVE, "android", "android/null", 2L))
        assertFalse(resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, null, "null/null", 3L))
        assertEquals(listOf("com.example.app"), resumed.packages)
    }

    @Test
    fun anActivityOpeningItsOwnClassStaysResumed() {
        val resumed = ResumedActivities(stopEvents = true)
        val key = "com.example.app/Main"
        resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.example.app", key, 1L)
        resumed.apply(UsageEvents.Event.ACTIVITY_PAUSED, "com.example.app", key, 2L)
        resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.example.app", key, 3L)
        assertTrue(resumed.apply(UsageEvents.Event.ACTIVITY_STOPPED, "com.example.app", key, 4L))
        assertEquals(listOf("com.example.app"), resumed.packages)
        resumed.apply(AppBlocker.EVENT_ACTIVITY_DESTROYED, "com.example.app", key, 5L)
        assertEquals(listOf("com.example.app"), resumed.packages)
        resumed.apply(UsageEvents.Event.ACTIVITY_PAUSED, "com.example.app", key, 6L)
        resumed.apply(UsageEvents.Event.ACTIVITY_STOPPED, "com.example.app", key, 7L)
        assertTrue(resumed.packages.isEmpty())
    }

    @Test
    fun stopsChangeNothingBeforeAndroid10() {
        val resumed = ResumedActivities(stopEvents = false)
        resumed.apply(UsageEvents.Event.ACTIVITY_RESUMED, "com.example.app", "com.example.app/Main", 1L)
        assertFalse(resumed.apply(UsageEvents.Event.ACTIVITY_STOPPED, "com.example.app", "com.example.app/Main", 2L))
        assertEquals(listOf("com.example.app"), resumed.packages)
    }

    private fun event(type: Int, activity: String, at: Long) = ActivityEvent(type, activity, activity.substringBefore('/'), at)
    private fun resume(activity: String, at: Long) = event(UsageEvents.Event.ACTIVITY_RESUMED, activity, at)
    private fun pause(activity: String, at: Long) = event(UsageEvents.Event.ACTIVITY_PAUSED, activity, at)
    private fun stop(activity: String, at: Long) = event(UsageEvents.Event.ACTIVITY_STOPPED, activity, at)
    private fun inFront(vararg events: ActivityEvent) = ResumedActivities(stopEvents = true).replay(events.toList(), 0L).packages

    // The sequences below were recorded on Android 16.
    private val home = "com.launcher/Home"
    private val main = "com.example.app/Main"

    private val crashInFront = arrayOf(pause(home, 0L), resume(main, 52L), stop(home, 742L), stop(main, 8_809L), resume(home, 8_811L))
    private val crashAfterADialog = arrayOf(
        resume(main, 263L), pause(main, 9_499L), resume("com.example.app/Dialog", 9_510L), pause("com.example.app/Dialog", 11_099L),
        resume(main, 11_182L), stop("com.example.app/Dialog", 11_696L), stop(main, 11_698L), resume(home, 11_698L),
    )
    private val opensItsClassTwice = arrayOf(
        resume(main, 13L), pause(main, 5_249L), resume(main, 5_423L), pause(main, 5_689L), resume(main, 5_841L), stop(main, 6_144L), stop(main, 6_855L),
    )
    private val opensItsClassThroughAnother = arrayOf(
        resume(main, 51L), pause(main, 3_376L), resume("com.example.app/Hop", 3_494L), pause("com.example.app/Hop", 3_664L),
        resume(main, 3_668L), stop("com.example.app/Hop", 4_429L), stop(main, 4_429L),
    )
    private val opensItsClassThenCrashes = arrayOf(
        resume(main, 462L), pause(main, 9_328L), resume(main, 9_339L), stop(main, 9_953L), stop(main, 11_432L),
    )

    @Test
    fun anActivityThatCrashesInFrontIsGone() {
        assertEquals(emptyList<String>(), inFront(*crashInFront.dropLast(1).toTypedArray()))
        assertEquals(listOf("com.launcher"), inFront(*crashInFront))
    }

    @Test
    fun aCrashRightAfterADialogClosedIsGone() {
        assertEquals(listOf("com.launcher"), inFront(*crashAfterADialog))
    }

    @Test
    fun aCrashLongAfterADialogIsGoneOnceTheNextActivityResumes() {
        val crash = arrayOf(resume(main, 0L), pause(main, 1_000L), resume(main, 2_000L), stop(main, 21_001L))
        // Until then it may be an older activity of its class that stopped late.
        assertEquals(listOf("com.example.app"), inFront(*crash))
        assertEquals(listOf("com.launcher"), inFront(*crash, resume(home, 21_003L)))
    }

    @Test
    fun anOlderActivityThatStopsLateLeavesTheNewOneInFront() {
        for (late in listOf(19_000L, 20_001L, 60_000L, 7_200_000L)) {
            val events = arrayOf(resume(main, 0L), pause(main, 1_000L), resume(main, 1_100L), stop(main, 1_000L + late))
            assertEquals("$late ms", listOf("com.example.app"), inFront(*events))
            // Nor does its end, which can come later still.
            val destroyed = event(AppBlocker.EVENT_ACTIVITY_DESTROYED, main, 1_000L + 2 * late)
            assertEquals("$late ms", listOf("com.example.app"), inFront(*events, destroyed))
            // Another app opened much later does not make it look like a crash.
            assertEquals("$late ms", listOf("com.example.app", "com.launcher"), inFront(*events, resume(home, 11_001L + late)))
            // Once it is left itself, it is gone.
            assertEquals(emptyList<String>(), inFront(*events, pause(main, 1_001L + late), stop(main, 1_500L + late)))
        }
    }

    @Test
    fun severalOlderActivitiesThatStopLateLeaveTheNewOneInFront() {
        assertEquals(
            listOf("com.example.app"),
            inFront(
                resume(main, 0L), pause(main, 1_000L), resume(main, 1_100L), pause(main, 2_000L), resume(main, 2_100L),
                stop(main, 40_000L), stop(main, 50_000L),
            ),
        )
        // One more stop than there were older ones is its own.
        assertEquals(
            emptyList<String>(),
            inFront(resume(main, 0L), pause(main, 1_000L), resume(main, 1_100L), stop(main, 40_000L), stop(main, 50_000L)),
        )
    }

    @Test
    fun aBlockLastsAsLongAsItWasUpWhateverTheClockSays() {
        val start = 1_000_000L
        assertEquals(start + 30_000L, blockEnd(start, 30_000L, start + 30_000L))
        // Set 5 hours ahead while the block screen was up for 30 seconds.
        assertEquals(start + 30_000L, blockEnd(start, 30_000L, start + 5 * 3_600_000L))
        // Set back: never after now.
        assertEquals(start + 10_000L, blockEnd(start, 30_000L, start + 10_000L))
        assertEquals(start - 60_000L, blockEnd(start, 30_000L, start - 60_000L))
    }

    @Test
    fun periodsThatEndInTheFutureAreDropped() {
        val now = 10 * 3_600_000L
        val past = Triple("com.example.video", now - 60_000L, now)
        val corrected = Triple("com.example.video", now - 60_000L, now + 2_000L)
        assertEquals(
            listOf(past, corrected),
            pastPeriods(
                listOf(
                    past, corrected,
                    Triple("com.example.video", now - 60_000L, now + 5 * 3_600_000L),
                    Triple("com.example.video", now + 3_600_000L, now + 7_200_000L),
                    Triple("com.example.video", now - 60_000L, Long.MAX_VALUE),
                    Triple("com.example.video", now, now),
                ),
                now,
            ),
        )
    }

    @Test
    fun replacedActivitiesLeaveTheNewestInFront() {
        assertEquals(listOf("com.example.app"), inFront(*opensItsClassTwice))
        assertEquals(listOf("com.example.app"), inFront(*opensItsClassThroughAnother))
    }

    @Test
    fun aReplacementThatCrashesIsGone() {
        assertEquals(
            listOf("com.launcher"),
            inFront(resume(main, 467L), pause(main, 9_624L), resume(main, 9_650L), stop(main, 9_790L), stop(main, 9_795L), resume(home, 9_796L)),
        )
        assertEquals(emptyList<String>(), inFront(*opensItsClassThenCrashes))
        // Android then opens the one underneath again.
        assertEquals(listOf("com.example.app"), inFront(*opensItsClassThenCrashes, resume(main, 11_648L)))
    }

    @Test
    fun openingRecentsAWhileAfterAReplacementKeepsTheAppInFront() {
        assertEquals(listOf("com.example.app", "com.launcher"), inFront(*opensItsClassTwice, resume(home, 16_856L)))
    }

    @Test
    fun readingTheLastEventsAgainGivesTheSameAnswer() {
        for (events in listOf(crashInFront, crashAfterADialog, opensItsClassTwice, opensItsClassThroughAnother, opensItsClassThenCrashes)) {
            val settled = ResumedActivities(stopEvents = true)
            var from = 0L
            for (now in 500L..30_000L step 500L) {
                val seen = settled.replay(events.filter { it.timestamp in from until now }, now - 5_000L)
                assertEquals(inFront(*events.filter { it.timestamp < now }.toTypedArray()), seen.packages)
                from = maxOf(0L, now - 5_000L)
            }
        }
    }

    @Test
    fun everyResumedAppInSplitScreenIsInFront() {
        val system = setOf("com.launcher", "app.grindset")
        assertEquals(
            listOf("android:com.example.chat", "android:com.example.video"),
            frontSources("com.example.chat", listOf("com.example.video", "com.launcher", "com.example.chat"), system),
        )
        assertEquals(
            listOf("android:com.example.video"),
            frontSources("app.grindset", listOf("com.example.video", "app.grindset"), system),
        )
        assertEquals(listOf("android:com.example.noted"), frontSources("com.example.noted", emptyList(), system))
        assertEquals(emptyList<String>(), frontSources(null, emptyList(), system))
    }

    private val video = "com.example.video/Player"
    private val chat = "com.example.chat/Main"

    private fun sources(foreground: String?, covered: String?, now: Long, vararg events: ActivityEvent): List<String> {
        val onScreen = ResumedActivities(stopEvents = true).replay(events.toList(), 0L).onScreen(now, covered)
        return frontSources(foreground, onScreen, setOf("com.launcher", "app.grindset"))
    }

    @Test
    fun anAppInPictureInPictureStaysInFront() {
        val events = arrayOf(resume(video, 0L), pause(video, 10_000L), resume(home, 10_050L))
        assertEquals(listOf("android:com.example.video"), sources("com.launcher", null, 12_000L, *events))
        assertEquals(
            listOf("android:com.example.chat", "android:com.example.video"),
            sources("com.example.chat", null, 60_000L, *events, pause(home, 20_000L), resume(chat, 20_050L), stop(home, 20_500L)),
        )
        assertEquals(emptyList<String>(), sources("com.launcher", null, 60_000L, *events, stop(video, 30_000L)))
    }

    @Test
    fun anAppThatIsClosingIsNotInFront() {
        val events = arrayOf(resume(video, 0L), pause(video, 10_000L), resume(home, 10_050L))
        assertEquals(emptyList<String>(), sources("com.launcher", null, 11_999L, *events))
        // Its block screen stays up while it only shrinks to picture-in-picture.
        assertEquals(listOf("android:com.example.video"), sources("com.launcher", "com.example.video", 10_100L, *events))
        assertEquals(emptyList<String>(), sources("com.launcher", "com.example.video", 10_600L, *events, stop(video, 10_500L)))
    }

    @Test
    fun aPausedAppStaysInFrontAcrossScans() {
        val settled = ResumedActivities(stopEvents = true)
        settled.replay(listOf(resume(video, 0L), pause(video, 1_000L)), 5_000L)
        assertEquals(listOf("com.example.video"), settled.replay(emptyList(), 60_000L).onScreen(60_000L, null))
    }

    @Test
    fun aWindowInOnePaneKeepsTheOtherPaneInFront() {
        val split = listOf("com.example.video", "com.example.chat")
        assertEquals(split, besideNoted("com.example.chat", split))
        assertEquals(
            listOf("android:com.example.chat", "android:com.example.video"),
            frontSources("com.example.chat", besideNoted("com.example.chat", split), emptySet()),
        )
        // An app opened over another one replaces it before usage history knows.
        assertEquals(emptyList<String>(), besideNoted("com.example.chat", listOf("com.example.video")))
        assertEquals(emptyList<String>(), besideNoted(null, split))
    }

    @Test
    fun aClosedBlockReopensOnlyForTheSameAppAfterItClosed() {
        val lead = 2_000L
        val closed = "com.example.video" to 10_000L
        assertFalse(reopened(null, "com.example.video", 20_000L, 20_000L, lead))
        assertFalse(reopened(closed, "com.example.chat", 20_000L, 20_000L, lead))
        assertTrue(reopened(closed, "com.example.video", 10_001L, 10_001L, lead))
        assertFalse(reopened(closed, "com.example.video", 0L, 11_000L, lead))
        assertTrue(reopened(closed, "com.example.video", 0L, 12_001L, lead))
    }

    @Test
    fun systemPackagesAreNeverRestricted() {
        val system = setOf("com.android.settings", "app.grindset")
        assertNull(restrictableSource("com.android.settings", system))
        assertNull(restrictableSource("app.grindset", system))
        assertEquals("android:com.example.video", restrictableSource("com.example.video", system))
    }

    @Test
    fun progressFillsFromStartToEnd() {
        assertEquals(1f, blockProgress(-1L, 5_000L, 0L), 0f)
        assertEquals(0f, blockProgress(1_000L, 2_000L, 500L), 0f)
        assertEquals(0.25f, blockProgress(1_000L, 5_000L, 2_000L), 0.0001f)
        assertEquals(1f, blockProgress(1_000L, 2_000L, 9_000L), 0f)
        assertEquals(0f, blockProgress(1_000L, 1_000L, 1_000L), 0f)
    }

    @Test
    fun detailSaysHowLongIsLeft() {
        val minute = 60_000L
        assertEquals("Opens again tomorrow", blockDetail(-1L, 90 * minute, 0L, "9:00"))
        assertEquals("Under a minute left · ends 9:00", blockDetail(0L, 59_999L, 0L, "9:00"))
        assertEquals("1 min left · ends 9:00", blockDetail(0L, minute, 0L, "9:00"))
        assertEquals("59 min left · ends 9:00", blockDetail(0L, 59 * minute + 59_999L, 0L, "9:00"))
        assertEquals("2 hr left · ends 9:00", blockDetail(0L, 120 * minute, 0L, "9:00"))
        assertEquals("1 hr 5 min left · ends 9:00", blockDetail(0L, 65 * minute, 0L, "9:00"))
        assertEquals("Under a minute left · ends 9:00", blockDetail(0L, 1_000L, 5_000L, "9:00"))
    }

    @Test
    fun anOrphanedBlockEndsWhenItWasLastSeen() {
        val raw = AppBlocker.activeBlockValue("com.example.video", 1_000L, 31_000L)
        assertEquals(Triple("com.example.video", 1_000L, 31_000L), AppBlocker.orphanedPeriod(raw, 14_400_000L))
        assertEquals(Triple("com.example.video", 1_000L, 20_000L), AppBlocker.orphanedPeriod(raw, 20_000L))
    }

    @Test
    fun anOldOrphanedBlockCountsForOneRefreshAtMost() {
        val end = 1_000L + AppBlocker.ACTIVE_BLOCK_REFRESH_MS
        assertEquals(Triple("com.example.video", 1_000L, end), AppBlocker.orphanedPeriod("com.example.video,1000", 14_400_000L))
    }

    @Test
    fun damagedOrphanedBlocksAreDropped() {
        assertNull(AppBlocker.orphanedPeriod("com.example.video", 5_000L))
        assertNull(AppBlocker.orphanedPeriod(",1000,2000", 5_000L))
        assertNull(AppBlocker.orphanedPeriod("com.example.video,abc,2000", 5_000L))
        assertNull(AppBlocker.orphanedPeriod("com.example.video,2000,1000", 5_000L))
        assertNull(AppBlocker.orphanedPeriod("com.example.video,0,1000", 5_000L))
    }
}
