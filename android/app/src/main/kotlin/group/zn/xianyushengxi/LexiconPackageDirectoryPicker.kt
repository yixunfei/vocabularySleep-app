package group.zn.xianyushengxi

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors

internal class LexiconPackageDirectoryPicker(private val activity: Activity) {
    private enum class Purpose { PACKAGE, COLLECTION, RESTORE, DESTINATION }
    private data class Request(val result: MethodChannel.Result, val purpose: Purpose)

    private val worker = Executors.newSingleThreadExecutor()
    private val backupTrees = ConcurrentHashMap<String, LexiconDocumentTree>()
    private val destinations = ConcurrentHashMap<String, LexiconBackupDocumentWriter>()
    private var pending: Request? = null
    private val resolver get() = activity.contentResolver
    private val cache get() = File(activity.cacheDir.canonicalFile, "lexicon-package-picker")

    fun register(messenger: BinaryMessenger) {
        worker.execute {
            runCatching {
                val directory = cache
                if (directory.isDirectory) LexiconPickerCache.open(directory)
            }
        }
        MethodChannel(messenger, "vocabulary_sleep/lexicon_package_directory")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pick" -> pick(result, Purpose.PACKAGE)
                    "pickCollection" -> pick(result, Purpose.COLLECTION)
                    "pickBackup" -> pick(result, Purpose.RESTORE)
                    "pickBackupDestination" -> pick(result, Purpose.DESTINATION)
                    "copyBackupMedia" -> work(result, "directory_read_failed") {
                        val token = requireNotNull(call.argument<String>("token"))
                        val source = backupTrees.getValue(token)
                        val files = requireNotNull(call.argument<Map<*, *>>("files"))
                        source.stageFrozenMedia(ownedCache(token), files)
                        null
                    }
                    "publishBackup", "publishCollection" -> work(result, "directory_write_failed") {
                        val token = requireNotNull(call.argument<String>("token"))
                        val name = requireNotNull(call.argument<String>("name"))
                        val writer = destinations.getValue(token)
                        if (call.method == "publishCollection") {
                            writer.publishCollection(ownedCache(token), name)
                        } else writer.publish(ownedCache(token), name)
                    }
                    "release" -> if (worker.isShutdown) result.success(null) else {
                        work(result, "directory_release_failed") {
                            release(call.arguments as String)
                            null
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun work(result: MethodChannel.Result, errorCode: String, action: () -> Any?) {
        if (worker.isShutdown) {
            result.error(errorCode, null, null)
            return
        }
        worker.execute {
            try {
                result.success(action())
            } catch (_: Exception) {
                result.error(errorCode, null, null)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun pick(result: MethodChannel.Result, purpose: Purpose) {
        if (pending != null) {
            result.error("directory_picker_busy", null, null)
            return
        }
        pending = Request(result, purpose)
        try {
            val flags = Intent.FLAG_GRANT_READ_URI_PERMISSION or
                if (purpose == Purpose.DESTINATION) Intent.FLAG_GRANT_WRITE_URI_PERMISSION else 0
            activity.startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(flags),
                requestCode,
            )
        } catch (_: Exception) {
            pending = null
            result.error("directory_picker_unavailable", null, null)
        }
    }

    fun onActivityResult(request: Int, code: Int, data: Intent?): Boolean {
        if (request != requestCode) return false
        val selection = pending ?: return true
        val result = selection.result
        val tree = data?.data
        if (code != Activity.RESULT_OK || tree == null) {
            pending = null
            result.success(null)
            return true
        }
        worker.execute {
            val selected = runCatching { stage(tree, selection.purpose) }
            activity.runOnUiThread {
                if (pending === selection) {
                    pending = null
                    selected.fold(result::success) { result.error("directory_read_failed", null, null) }
                } else {
                    selected.getOrNull()?.get("token")?.let { token ->
                        Thread { runCatching { release(token) } }.start()
                    }
                }
            }
        }
        return true
    }

    fun close() {
        pending?.result?.success(null)
        pending = null
        worker.shutdown()
    }

    private fun stage(tree: Uri, purpose: Purpose): Map<String, String?> {
        val source = LexiconDocumentTree(resolver, tree)
        val parent = LexiconPickerCache.open(cache)
        val token = UUID.randomUUID().toString()
        val directory = File(parent, token)
        check(directory.mkdir())
        try {
            val label = source.label()
            var frozen = false
            when (purpose) {
                Purpose.PACKAGE -> source.stagePackage(directory)
                Purpose.COLLECTION -> source.stageCollection(directory)
                Purpose.RESTORE -> {
                    frozen = source.stageBackup(directory)
                    if (frozen) backupTrees[token] = source
                }
                Purpose.DESTINATION -> destinations[token] = LexiconBackupDocumentWriter(resolver, tree)
            }
            return mapOf("path" to directory.path, "name" to label, "token" to token,
                "frozen" to if (frozen) "1" else null)
        } catch (error: Exception) {
            runCatching { LexiconPickerCache.remove(directory) }
            throw error
        }
    }

    private fun ownedCache(token: String): File = LexiconPickerCache.owned(cache, token)

    private fun release(token: String) {
        backupTrees.remove(token)
        destinations.remove(token)
        check(LexiconPickerCache.remove(ownedCache(token)))
    }

    private companion object {
        const val requestCode = 44106
    }
}
