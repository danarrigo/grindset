package app.grindset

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
}
