package com.yatu.zip_squeezer

import java.io.File
import java.io.IOException
import java.io.OutputStream

/** 已创建的一条 MediaStore 输出记录。 */
internal interface MediaStoreRecord {
    fun openOutputStream(): OutputStream?

    /** 清除 IS_PENDING 标记；返回是否成功。 */
    fun markComplete(): Boolean

    /** 删除本条记录（仅用于清理本次创建的记录）。 */
    fun delete()
}

internal object MediaSave {
    /**
     * 将 [src] 完整写入 [record]。
     *
     * 只有写入、关闭、标记完成全部成功才返回 true；任何一步失败都会删除该记录并返回 false，
     * 避免残留空文件或不完整的输出。
     */
    fun write(record: MediaStoreRecord, src: File): Boolean {
        try {
            if (!src.exists()) throw IOException("source not found")
            val out = record.openOutputStream() ?: throw IOException("open output failed")
            out.use { o ->
                src.inputStream().use { input -> input.copyTo(o, 256 * 1024) }
                o.flush()
            }
            if (!record.markComplete()) throw IOException("mark complete failed")
            return true
        } catch (_: Exception) {
            try {
                record.delete()
            } catch (_: Exception) {
            }
            return false
        }
    }
}
