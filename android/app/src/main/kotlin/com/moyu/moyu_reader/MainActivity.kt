package com.moyu.moyu_reader

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Native side of the reader.
 *
 * Keeps two responsibilities that Flutter cannot handle on its own:
 *  - reading files the user picks through the Storage Access Framework
 *  - catching TXT files pushed in from other apps ("open with" / share)
 *
 * Everything else (decode, chapters, pagination, UI) lives in Dart.
 */
class MainActivity : FlutterActivity() {

    private companion object {
        const val CHANNEL = "moyu/reader"
        const val PICK_REQUEST = 0x5F1A
    }

    private var channel: MethodChannel? = null
    private var pendingPickerResult: MethodChannel.Result? = null
    private val incoming = ArrayDeque<Map<String, String>>()
    private val copies = Executors.newSingleThreadExecutor()
    private var listening = false

    override fun onDestroy() {
        copies.shutdown()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "booksDir" -> result.success(booksDir().absolutePath)

                "pickAndImport" -> {
                    if (pendingPickerResult != null) {
                        result.error("busy", "文件选择器已经打开了", null)
                        return@setMethodCallHandler
                    }
                    pendingPickerResult = result
                    launchPicker()
                }

                "pendingFile" -> {
                    listening = true
                    result.success(incoming.removeFirstOrNull())
                }

                "brightness" -> {
                    val level = (call.arguments as? Number)?.toFloat() ?: -1f
                    window.attributes = window.attributes.apply {
                        screenBrightness = if (level < 0) -1f else level.coerceIn(0.03f, 1f)
                    }
                    result.success(null)
                }

                "setKeepScreenOn" -> {
                    val enabled = call.arguments as? Boolean ?: false
                    runOnUiThread {
                        if (enabled) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                    }
                    result.success(null)
                }

                else -> result.notImplemented()
            }
        }

        // Queue cold-start files until Dart registers its listener.
        captureIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureIntent(intent)
    }

    // ---------------------------------------------------------------------
    // Picking
    // ---------------------------------------------------------------------

    private fun launchPicker() {
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(
                Intent.EXTRA_MIME_TYPES,
                arrayOf("text/plain", "text/*", "application/octet-stream"),
            )
        }
        try {
            startActivityForResult(intent, PICK_REQUEST)
        } catch (error: Exception) {
            pendingPickerResult?.error("picker_unavailable", error.message, null)
            pendingPickerResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == PICK_REQUEST) {
            val result = pendingPickerResult
            pendingPickerResult = null
            val uri = data?.data
            if (resultCode == Activity.RESULT_OK && uri != null) {
                copyAsync(uri, result)
            } else {
                result?.success(null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    // ---------------------------------------------------------------------
    // "open with" / share
    // ---------------------------------------------------------------------

    private fun captureIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_VIEW && action != Intent.ACTION_SEND) return

        val uri: Uri? = if (action == Intent.ACTION_SEND) {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        } else {
            intent.data
        }
        if (uri == null) return

        copyAsync(uri, null)
    }

    private fun copyAsync(uri: Uri, result: MethodChannel.Result?) {
        copies.execute {
            try {
                val imported = importUri(uri)
                runOnUiThread {
                    if (result != null) result.success(imported)
                    else if (listening) channel?.invokeMethod("fileOpened", imported)
                    else incoming.addLast(imported)
                }
            } catch (error: Exception) {
                runOnUiThread {
                    if (result != null) result.error("import_failed", error.message, null)
                    else android.widget.Toast.makeText(this, "导入失败，请重新选择文件", android.widget.Toast.LENGTH_SHORT).show()
                }
            }
        }
    }

    // ---------------------------------------------------------------------
    // File plumbing
    // ---------------------------------------------------------------------

    private fun booksDir(): File {
        val dir = File(filesDir, "books")
        if (!dir.exists()) dir.mkdirs()
        return dir
    }

    private fun importUri(uri: Uri): Map<String, String> {
        val resolver = contentResolver
        val rawName = queryDisplayName(uri) ?: "book_${System.currentTimeMillis()}.txt"
        val displayName = sanitize(rawName)
        val target = uniqueFile(booksDir(), displayName)
        try {
            resolver.openInputStream(uri)?.use { input ->
                target.outputStream().use { output -> input.copyTo(output, 64 * 1024) }
            } ?: throw IllegalStateException("无法读取所选文件")
            if (target.length() == 0L) throw IllegalStateException("文件是空的")
        } catch (error: Exception) {
            target.delete()
            throw error
        }
        return mapOf(
            "path" to target.absolutePath,
            "name" to displayName,
            "size" to target.length().toString(),
        )
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (index >= 0) cursor.getString(index) else null
                    } else {
                        null
                    }
                }
        } catch (error: Exception) {
            null
        }
    }

    private fun sanitize(name: String): String {
        var cleaned = name.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001F]"), "_").trim()
        if (cleaned.isEmpty()) cleaned = "book_${System.currentTimeMillis()}.txt"
        if (!cleaned.contains('.')) cleaned = "$cleaned.txt"
        if (cleaned.length > 120) {
            val dot = cleaned.lastIndexOf('.')
            cleaned = cleaned.substring(0, 110) + cleaned.substring(dot)
        }
        return cleaned
    }

    private fun uniqueFile(dir: File, name: String): File {
        var candidate = File(dir, name)
        if (!candidate.exists()) return candidate
        val dot = name.lastIndexOf('.')
        val base = if (dot > 0) name.substring(0, dot) else name
        val ext = if (dot > 0) name.substring(dot) else ""
        var index = 2
        while (candidate.exists()) {
            candidate = File(dir, "$base ($index)$ext")
            index++
        }
        return candidate
    }
}
