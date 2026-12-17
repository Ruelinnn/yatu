package com.yatu.zip_squeezer

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickArchives" -> {
                        if (pendingPick != null) {
                            result.error("busy", "文件选择器已经打开", null)
                            return@setMethodCallHandler
                        }
                        pendingPick = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                            // 尽量让选择器优先显示压缩包
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "application/zip",
                                    "application/x-7z-compressed",
                                    "application/x-cbz",
                                    "application/vnd.comicbook+zip",
                                    "application/octet-stream",
                                    "*/*"
                                )
                            )
                        }
                        try {
                            startActivityForResult(intent, REQ_PICK)
                        } catch (e: Exception) {
                            pendingPick = null
                            result.error("pick_failed", e.message, null)
                        }
                    }
                    "saveToFolder" -> {
                        val sourcePath = call.argument<String>("sourcePath")
                        val fileName = call.argument<String>("fileName") ?: "output.zip"
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        val originalDocUri = call.argument<String>("originalDocUri")
                        if (sourcePath == null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        try {
                            val src = File(sourcePath)
                            // 优先写回原压缩包所在文件夹（仅“下载”及其子目录支持）；不行再存到 下载/压图。
                            val saved = saveToOriginalFolder(src, fileName, mimeType, originalDocUri)
                                ?: saveToDownloads(src, fileName, mimeType)
                            result.success(saved)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }
                    "deleteDocuments" -> {
                        val uris = call.argument<List<String>>("uris") ?: emptyList()
                        var ok = 0
                        for (u in uris) {
                            try {
                                if (contentResolver.delete(Uri.parse(u), null, null) > 0) ok++
                            } catch (_: Exception) {
                            }
                        }
                        result.success(ok)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQ_PICK) return
        val result = pendingPick ?: return
        pendingPick = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(mapOf("files" to emptyList<Map<String, Any>>(), "message" to ""))
            return
        }
        val uris = ArrayList<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).uri?.let { uris.add(it) }
            }
        } else {
            data.data?.let { uris.add(it) }
        }
        if (uris.isEmpty()) {
            result.success(mapOf("files" to emptyList<Map<String, Any>>(), "message" to ""))
            return
        }
        try {
            val out = ArrayList<Map<String, Any>>()
            val skipped = ArrayList<String>()
            val dir = File(cacheDir, "picked").apply { mkdirs() }
            for ((idx, uri) in uris.withIndex()) {
                val display = queryDisplayName(uri)
                var name = display ?: uri.lastPathSegment?.substringAfterLast('/') ?: ""
                if (name.isEmpty()) name = "archive_${System.currentTimeMillis()}_$idx.zip"
                val lower = name.lowercase()
                if (!lower.endsWith(".zip") && !lower.endsWith(".cbz") &&
                    !lower.endsWith(".7z") && !lower.endsWith(".cb7")
                ) {
                    skipped.add("「$name」不是 .zip / .cbz / .7z / .cb7 文件")
                    continue
                }
                // 申请可写权限（用于压缩完成后“删除原压缩包”），失败也不影响读取。
                try {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (_: Exception) {
                }
                // 复制一份到 App 缓存，供流式 zip 读取器随机读取。
                val dest = File(dir, "${System.currentTimeMillis()}_${idx}_$name")
                var copied = false
                try {
                    contentResolver.openInputStream(uri)?.use { input ->
                        dest.outputStream().use { output -> input.copyTo(output, 256 * 1024) }
                        copied = true
                    }
                } catch (e: Exception) {
                    copied = false
                    try {
                        dest.delete()
                    } catch (_: Exception) {
                    }
                    skipped.add("「$name」读取失败：${e.message ?: "被系统拒绝或缓存空间不足"}")
                }
                if (!copied) {
                    if (skipped.isEmpty() || !skipped.last().startsWith("「$name」")) {
                        skipped.add("「$name」读取失败：系统没有返回文件内容")
                    }
                    continue
                }
                out.add(
                    mapOf(
                        "path" to dest.absolutePath,
                        "name" to name,
                        "size" to dest.length(),
                        "uri" to uri.toString()
                    )
                )
            }
            val message = when {
                out.isEmpty() && skipped.isEmpty() -> "没有选中任何压缩包"
                out.isEmpty() -> "没有添加压缩包：" + skipped.joinToString("；")
                else -> if (skipped.isEmpty()) "" else "有 ${skipped.size} 个没加进来：" + skipped.joinToString("；")
            }
            result.success(mapOf("files" to out, "message" to message))
        } catch (e: Exception) {
            result.error("pick_failed", e.message, null)
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (i >= 0) return c.getString(i)
                }
            }
        } catch (_: Exception) {
        }
        return null
    }

    /**
     * 写回原压缩包所在的“下载”子文件夹（例如原包在 下载/漫画/001.cbz，就输出到 下载/漫画/001_compressed.cbz）。
     * MediaStore 只允许应用往 Download 及其子目录写，其他位置返回 null 由调用方兜底。
     */
    private fun saveToOriginalFolder(src: File, fileName: String, mimeType: String, docUriStr: String?): String? {
        if (docUriStr == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val uri = Uri.parse(docUriStr)
        if (uri.authority != "com.android.externalstorage.documents") return null
        val docId = try {
            DocumentsContract.getDocumentId(uri)
        } catch (e: Exception) {
            return null
        }
        val colon = docId.indexOf(':')
        if (colon < 0) return null
        if (docId.substring(0, colon) != "primary") return null
        val path = docId.substring(colon + 1) // 例如 Download/漫画/001.cbz
        val slash = path.lastIndexOf('/')
        if (slash <= 0) return null
        val parent = path.substring(0, slash) // Download/漫画
        if (parent != "Download" && !parent.startsWith("Download/")) return null
        return saveInto(src, fileName, mimeType, parent)
    }

    /** 存到公共“下载/压图”目录。 */
    private fun saveToDownloads(src: File, fileName: String, mimeType: String): String? {
        if (!src.exists()) return null
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        return saveInto(src, fileName, mimeType, "Download/$SUB_DIR")
    }

    private fun saveInto(src: File, fileName: String, mimeType: String, relativePath: String): String? {
        if (!src.exists()) return null
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, fileName)
            put(MediaStore.Downloads.MIME_TYPE, mimeType)
            put(MediaStore.Downloads.RELATIVE_PATH, relativePath)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = try {
            resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
        } catch (_: Exception) {
            null
        } ?: return null
        val record = object : MediaStoreRecord {
            override fun openOutputStream() = try {
                resolver.openOutputStream(uri)
            } catch (_: Exception) {
                null
            }

            override fun markComplete(): Boolean {
                return try {
                    val done = ContentValues().apply { put(MediaStore.Downloads.IS_PENDING, 0) }
                    resolver.update(uri, done, null, null) > 0
                } catch (_: Exception) {
                    false
                }
            }

            override fun delete() {
                resolver.delete(uri, null, null)
            }
        }
        // 写入失败时由 MediaSave 删除本次刚创建的记录，不会误删用户已有文件。
        if (!MediaSave.write(record, src)) return null
        // 若目录里已有同名文件，系统会自动改名（如 xxx (1).cbz），尽力查回真实文件名。
        var actualName = fileName
        try {
            resolver.query(uri, arrayOf(MediaStore.Downloads.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(MediaStore.Downloads.DISPLAY_NAME)
                    if (idx >= 0) actualName = c.getString(idx) ?: fileName
                }
            }
        } catch (_: Exception) {
        }
        val display = if (relativePath.startsWith("Download/")) {
            "下载/" + relativePath.removePrefix("Download/") + "/" + actualName
        } else {
            relativePath + "/" + actualName
        }
        return display
    }

    companion object {
        private const val CHANNEL = "com.yatu.zip_squeezer/storage"
        private const val SUB_DIR = "压图"
        private const val REQ_PICK = 4301

        // 放在静态字段里：选择文件期间页面被系统重建（暗色切换、进程回收等）时，
        // 新的 Activity 实例也能把结果回传给 Dart，不会“选了没反应”。
        @Volatile
        private var pendingPick: MethodChannel.Result? = null
    }
}