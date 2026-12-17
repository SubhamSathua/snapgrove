package com.prism.snapgrove

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.BatteryManager
import android.provider.DocumentsContract
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import kotlinx.coroutines.*

class MainActivity: FlutterFragmentActivity() {
    private val CHANNEL = "com.snapgrove.organizer/saf_utils"
    private val BATTERY_CHANNEL = "com.snapgrove.organizer/battery"
    private val ioScope = CoroutineScope(Dispatchers.IO + SupervisorJob())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, BATTERY_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getBatteryLevel") {
                try {
                    val batteryManager = getSystemService(Context.BATTERY_SERVICE) as? BatteryManager
                    if (batteryManager != null) {
                        val batteryLevel = batteryManager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                        if (batteryLevel in 0..100) {
                            result.success(batteryLevel)
                        } else {
                            result.success(null)
                        }
                    } else {
                        result.success(null)
                    }
                } catch (e: Exception) {
                    result.error("ERROR", e.message, null)
                }
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getThumbnail") {
                val uriStr = call.argument<String>("uri")
                val width = call.argument<Int>("width") ?: 350
                val height = call.argument<Int>("height") ?: 350

                if (uriStr != null) {
                    // Fossify Strategy: Run heavy IO and Bitmap processing on a background thread
                    ioScope.launch {
                        val thumbnail = getThumbnail(uriStr, width, height)
                        withContext(Dispatchers.Main) {
                            if (thumbnail != null) {
                                result.success(thumbnail)
                            } else {
                                result.error("UNAVAILABLE", "Could not generate thumbnail", null)
                            }
                        }
                    }
                } else {
                    result.error("INVALID_ARGUMENT", "URI was null", null)
                }
            } else if (call.method == "copyImageToClipboard") {
                val pathStr = call.argument<String>("path")
                if (pathStr != null) {
                    ioScope.launch {
                        val ok = copyImageToClipboard(pathStr)
                        withContext(Dispatchers.Main) {
                            result.success(ok)
                        }
                    }
                } else {
                    result.success(false)
                }
            } else if (call.method == "openInFileManager") {
                val uriStr = call.argument<String>("uri")
                if (uriStr != null) {
                    result.success(openInFileManager(uriStr))
                } else {
                    result.success(false)
                }
            } else if (call.method == "openWith") {
                val pathStr = call.argument<String>("path")
                if (pathStr != null) {
                    result.success(openImageWith(pathStr))
                } else {
                    result.success(false)
                }
            } else if (call.method == "writeBytesToUri") {
                val uriStr = call.argument<String>("uri")
                val data = call.argument<ByteArray>("data")
                if (uriStr != null && data != null) {
                    ioScope.launch {
                        val ok = try {
                            val uri = Uri.parse(uriStr)
                            val stream = contentResolver.openOutputStream(uri, "wt")
                            if (stream == null) {
                                false
                            } else {
                                stream.use { out ->
                                    out.write(data)
                                    out.flush()
                                }
                                true
                            }
                        } catch (e: Exception) {
                            false
                        }
                        withContext(Dispatchers.Main) {
                            result.success(ok)
                        }
                    }
                } else {
                    result.success(false)
                }
            } else {
                result.notImplemented()
            }
        }
    }

    private fun openImageWith(pathStr: String): Boolean {
        return try {
            val contentUri = if (pathStr.startsWith("content://")) {
                Uri.parse(pathStr)
            } else {
                val file = File(pathStr)
                if (!file.exists()) return false
                FileProvider.getUriForFile(
                    this,
                    "${applicationContext.packageName}.snapgrove_fileprovider",
                    file
                )
            }
            val lower = pathStr.lowercase()
            val mimeType = when {
                lower.endsWith(".png") -> "image/png"
                lower.endsWith(".webp") -> "image/webp"
                lower.endsWith(".jpg") || lower.endsWith(".jpeg") -> "image/jpeg"
                else -> "image/*"
            }
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, mimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(viewIntent, "Open with").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun openInFileManager(uriStr: String): Boolean {
        val uri = try {
            Uri.parse(uriStr)
        } catch (_: Exception) {
            return false
        }

        val intents = listOf(
            Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, DocumentsContract.Document.MIME_TYPE_DIR)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            },
            Intent(Intent.ACTION_VIEW).apply {
                data = uri
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        )

        for (intent in intents) {
            try {
                startActivity(intent)
                return true
            } catch (_: Exception) {
                // Try next fallback
            }
        }
        return false
    }

    private fun getThumbnail(uriStr: String, width: Int, height: Int): ByteArray? {
        return try {
            val uri = Uri.parse(uriStr)
            
            // Native Android Thumbnailing (DocumentsContract)
            val bitmap = DocumentsContract.getDocumentThumbnail(
                contentResolver,
                uri,
                android.graphics.Point(width, height),
                null
            )

            if (bitmap != null) {
                val stream = ByteArrayOutputStream()
                // Fossify uses JPEG for small thumbnails to save memory
                bitmap.compress(Bitmap.CompressFormat.JPEG, 80, stream)
                val byteArray = stream.toByteArray()
                bitmap.recycle() // CRITICAL: Free GPU memory immediately
                byteArray
            } else {
                null
            }
        } catch (e: Exception) {
            null
        }
    }

    private fun copyImageToClipboard(pathStr: String): Boolean {
        return try {
            val clipboardDir = File(cacheDir, "clipboard")
            if (!clipboardDir.exists()) clipboardDir.mkdirs()

            val ext = pathStr.substringAfterLast('.', "png").lowercase().let {
                if (it in listOf("png", "jpg", "jpeg", "webp")) it else "png"
            }
            val destFile = File(clipboardDir, "copied_image.$ext")

            if (pathStr.startsWith("content://")) {
                val uri = Uri.parse(pathStr)
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(destFile).use { output ->
                        input.copyTo(output)
                    }
                } ?: return false
            } else {
                val srcFile = File(pathStr)
                if (!srcFile.exists()) return false
                srcFile.copyTo(destFile, overwrite = true)
            }

            val contentUri = FileProvider.getUriForFile(
                this,
                "${applicationContext.packageName}.snapgrove_fileprovider",
                destFile
            )
            val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
            val clip = ClipData.newUri(contentResolver, "Image", contentUri)
            clipboard.setPrimaryClip(clip)
            true
        } catch (e: Exception) {
            false
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        ioScope.cancel()
    }
}
