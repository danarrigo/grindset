package app.grindset

import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ExportFileTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val export = "new".toByteArray()

    private fun older() = folder.newFile().apply { writeText("an older, longer file") }

    // As Android's "w" may do: writes from the start and keeps the rest.
    private fun writeOver(target: File) = RandomAccessFile(target, "rw").use { file ->
        FileOutputStream(file.fd).use { output ->
            output.write(export)
            cutToLength(output.channel, export.size.toLong())
        }
    }

    @Test
    fun theEndOfALongerFileIsCutOff() {
        val target = older()
        writeOver(target)
        assertArrayEquals(export, target.readBytes())
    }

    @Test
    fun aNewFileIsLeftAsWritten() {
        val target = folder.newFile()
        writeOver(target)
        assertArrayEquals(export, target.readBytes())
    }

    @Test
    fun aFileThatCannotBeCutFails() {
        val target = older()
        RandomAccessFile(target, "r").use { file ->
            assertThrows(Exception::class.java) { cutToLength(file.channel, 3) }
        }
    }

    @Test
    fun aPipeIsNotCut() {
        val pipe = File(folder.root, "pipe")
        assumeTrue(runCatching { ProcessBuilder("mkfifo", pipe.path).start().waitFor() == 0 }.getOrDefault(false))
        // Open for reading too, so that opening does not wait for a reader.
        RandomAccessFile(pipe, "rw").use { file ->
            val output = FileOutputStream(file.fd)
            output.write(export)
            cutToLength(output.channel, export.size.toLong())
            val read = ByteArray(export.size)
            file.readFully(read)
            assertEquals("new", String(read))
        }
    }
}
