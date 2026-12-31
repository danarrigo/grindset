package app.grindset

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TrackingRuntimeTest {
    private val never: () -> Boolean = { throw AssertionError("checked after an earlier issue") }

    @Test
    fun usageAccessComesFirst() {
        assertEquals("Usage Access is required for background tracking.", permissionIssue(false, never, never))
    }

    @Test
    fun notificationsComeBeforeTheChannel() {
        assertEquals("Allow notifications so background tracking stays visible.", permissionIssue(true, { false }, never))
        assertEquals("Allow the background activity tracking notification channel.", permissionIssue(true, { true }, { true }))
        assertNull(permissionIssue(true, { true }, { false }))
    }

    @Test
    fun aCheckFromBeforeGoHomeIsDropped() {
        assertNull(currentSource(999L, 1_000L, "android:com.example.video"))
        assertEquals("android:com.example.video", currentSource(1_000L, 1_000L, "android:com.example.video"))
        assertNull(currentSource(2_000L, 1_000L, null))
    }

    @Test
    fun blockTimesDefaultToMinusOne() {
        assertEquals(-1L, blockTime(null))
        assertEquals(1_700_000_000_000L, blockTime(1_700_000_000_000L))
        assertEquals(42L, blockTime(42))
        assertEquals(42L, blockTime(42.9))
    }

    @Test
    fun usageRangeAcceptsOnlyAPositiveRange() {
        assertEquals(1L to 2L, usageRange(1, 2L))
        for ((from, until) in listOf<Pair<Number?, Number?>>(null to 2L, 1L to null, 2L to 2L, 3L to 2L)) {
            try {
                usageRange(from, until)
                throw AssertionError("accepted $from..$until")
            } catch (error: IllegalArgumentException) {
                assertEquals("Choose a positive usage range.", error.message)
            }
        }
    }

    @Test
    fun aReadIsInterruptedByAnyChange() {
        assertFalse(readInterrupted(null, { true }, { true }, 3L, { 3L }))
        assertTrue(readInterrupted("issue", never, never, 3L, { throw AssertionError() }))
        assertTrue(readInterrupted(null, { false }, never, 3L, { throw AssertionError() }))
        assertTrue(readInterrupted(null, { true }, { false }, 3L, { throw AssertionError() }))
        assertTrue(readInterrupted(null, { true }, { true }, 3L, { 4L }))
    }

    private class FakeLock : AwakeLock {
        val calls = mutableListOf<String>()
        override fun acquire(millis: Long) { calls += "acquire $millis" }
        override fun release() { calls += "release" }
    }

    @Test
    fun stayingAwakeHoldsOneLockUntilItIsLetGo() {
        val made = mutableListOf<FakeLock>()
        val hold = AwakeHold()
        val create = { FakeLock().also { made += it } }
        hold.letGo()
        hold.keep(60_000L, create)
        hold.keep(30_000L, create)
        assertEquals(1, made.size)
        hold.letGo()
        hold.letGo()
        assertEquals(listOf("acquire 60000", "acquire 30000", "release"), made.single().calls)
        hold.keep(1L, create)
        assertEquals(listOf("acquire 1"), made[1].calls)
    }

    @Test
    fun stayingAwakeNeedsAPositiveTime() {
        val hold = AwakeHold()
        for (millis in listOf(0L, -1L, Long.MIN_VALUE)) {
            try {
                hold.keep(millis) { throw AssertionError("took a lock") }
                throw AssertionError("accepted $millis")
            } catch (error: IllegalArgumentException) {
                assertEquals("Choose how long to stay awake.", error.message)
            }
        }
    }

    @Test
    fun onlyANewScreenOnARunningEngineAsksDartAgain() {
        assertEquals(LaunchStep.NONE, launchStep(restored = false, engineWasRunning = false))
        assertEquals(LaunchStep.ANNOUNCE, launchStep(restored = false, engineWasRunning = true))
        assertEquals(LaunchStep.FORGET, launchStep(restored = true, engineWasRunning = true))
        assertEquals(LaunchStep.FORGET, launchStep(restored = true, engineWasRunning = false))
    }
}
