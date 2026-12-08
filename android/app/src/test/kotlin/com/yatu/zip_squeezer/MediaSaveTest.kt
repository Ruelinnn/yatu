package com.yatu.zip_squeezer

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

private class FakeRecord(
    private val out: (() -> OutputStream?)? = null,
    private val completeResult: Boolean = true,
    private val deleteThrows: Boolean = false,
) : MediaStoreRecord {
    var deleted = 0
    var completed = 0

    override fun openOutputStream(): OutputStream? = out?.invoke()

    override fun markComplete(): Boolean {
        completed++
        return completeResult
    }

    override fun delete() {
        deleted++
        if (deleteThrows) throw IOException("delete failed")
    }
}

class MediaSaveTest {
    private fun tempFile(content: String = "payload"): File {
        val f = File.createTempFile("mediasave", ".zip")
        f.writeText(content)
        f.deleteOnExit()
        return f
    }

    @Test
    fun successWritesContentAndMarksComplete() {
        val buf = ByteArrayOutputStream()
        val record = FakeRecord(out = { buf })
        assertTrue(MediaSave.write(record, tempFile("hello-zip")))
        assertEquals("hello-zip", buf.toString())
        assertEquals(1, record.completed)
        assertEquals(0, record.deleted)
    }

    @Test
    fun openOutputStreamNullDeletesRecord() {
        val record = FakeRecord(out = { null })
        assertFalse(MediaSave.write(record, tempFile()))
        assertEquals(1, record.deleted)
        assertEquals(0, record.completed)
    }

    @Test
    fun markCompleteFailureDeletesRecord() {
        val record = FakeRecord(out = { ByteArrayOutputStream() }, completeResult = false)
        assertFalse(MediaSave.write(record, tempFile()))
        assertEquals(1, record.deleted)
    }

    @Test
    fun writeFailureDeletesRecord() {
        val failing = object : OutputStream() {
            override fun write(b: Int) {
                throw IOException("disk full")
            }
        }
        val record = FakeRecord(out = { failing })
        assertFalse(MediaSave.write(record, tempFile("some-data")))
        assertEquals(1, record.deleted)
        assertEquals(0, record.completed)
    }

    @Test
    fun missingSourceDeletesRecord() {
        val record = FakeRecord(out = { ByteArrayOutputStream() })
        assertFalse(MediaSave.write(record, File("/definitely/not/exists.zip")))
        assertEquals(1, record.deleted)
    }

    @Test
    fun deleteFailureDoesNotThrow() {
        val record = FakeRecord(out = { null }, deleteThrows = true)
        assertFalse(MediaSave.write(record, tempFile()))
        assertEquals(1, record.deleted)
    }
}
