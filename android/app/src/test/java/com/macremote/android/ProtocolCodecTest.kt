package com.macremote.android

import com.macremote.android.model.BinaryFrameCodec
import org.junit.Assert.*
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

class ProtocolCodecTest {
    @Test
    fun fileChunkRoundTrip() {
        val tid = UUID.randomUUID()
        val payload = "MacRemoteAndroidChunk".toByteArray()
        val encoded = BinaryFrameCodec.encodeFileChunk(tid, 1024L, payload)
        val decoded = BinaryFrameCodec.decodeFileChunk(encoded)

        assertNotNull(decoded)
        assertEquals(tid, decoded!!.transferId)
        assertEquals(1024L, decoded.offset)
        assertArrayEquals(payload, decoded.data)
    }

    @Test
    fun screenFrameDecode() {
        val jpeg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 0x01, 0x02)
        val buf = ByteBuffer.allocate(21 + jpeg.size).order(ByteOrder.BIG_ENDIAN)
        buf.put(BinaryFrameCodec.TYPE_SCREEN_FRAME)
        buf.putInt(1280)
        buf.putInt(800)
        buf.putInt(42)
        buf.putLong(123456789L)
        buf.put(jpeg)

        val decoded = BinaryFrameCodec.decodeScreenFrame(buf.array())
        assertNotNull(decoded)
        assertEquals(1280, decoded!!.width)
        assertEquals(800, decoded.height)
        assertEquals(42L, decoded.seq)
        assertArrayEquals(jpeg, decoded.jpegBytes)
    }
}
