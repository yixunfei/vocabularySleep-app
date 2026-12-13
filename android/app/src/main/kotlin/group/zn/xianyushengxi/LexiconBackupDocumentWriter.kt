package group.zn.xianyushengxi

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import org.json.JSONObject
import java.io.DataInputStream
import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest

/** Publishes a verified private export into a directory explicitly chosen through SAF. */
internal class LexiconBackupDocumentWriter(private val resolver: ContentResolver, private val tree: Uri) {
    private val root = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))

    fun publish(workspace: File, name: String): String {
        require(backupName.matches(name))
        val source = directory(File(workspace, name))
        val file = manifestFile(source)
        val manifest = manifestBytes(file)
        val envelope = JSONObject(manifest.toString(Charsets.UTF_8))
        val format = envelope.getString("format")
        require(format in LexiconDocumentTree.backupFormats)
        require(envelope.get("release_allowed") == false)
        return publishDirectory(name, file, manifest) { target ->
            val database = envelope.getJSONObject("database")
            require(database.getString("path") == "application.sqlite")
            writeDeclared(target, source, database)
            val content = create(target, "content", Document.MIME_TYPE_DIR)
            val localContent = directory(File(source, "content"))
            publishVersions(content, localContent, envelope)
            if (format != "lexicon.application-backup.v1") publishFrozenMedia(content, localContent)
        }
    }

    fun publishCollection(workspace: File, name: String): String {
        require(collectionName.matches(name))
        val source = directory(File(workspace, name))
        val file = manifestFile(source)
        val manifest = manifestBytes(file)
        val envelope = JSONObject(manifest.toString(Charsets.UTF_8))
        require(envelope.getString("format") == "lexicon.collection-export.v2")
        require(envelope.get("release_allowed") == false)
        return publishDirectory(name, file, manifest) { target ->
            for ((key, expected) in listOf("payload" to "items.jsonl", "source_packages" to "packages.jsonl")) {
                val record = envelope.getJSONObject(key)
                require(record.getString("path") == expected)
                writeDeclared(target, source, record, allowEmpty = true)
            }
        }
    }

    private fun publishDirectory(name: String, file: File, manifest: ByteArray, payload: (Uri) -> Unit): String {
        val selected = displayName(root)
        require(!containsName(root, name))
        val target = requireNotNull(DocumentsContract.createDocument(resolver, root, Document.MIME_TYPE_DIR, name))
        try {
            require(displayName(target) == name)
            payload(target)
            // Restore requires this file. Until all payloads have passed a readback,
            // there is no manifest for an interrupted export to be selected as a backup.
            writeFile(target, file, manifest.size.toLong(), hash(manifest))
            return if (selected.isNullOrBlank()) name else "$selected/$name"
        } catch (failure: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, target) }
            throw failure
        }
    }

    private fun publishVersions(target: Uri, source: File, envelope: JSONObject) {
        val packages = envelope.getJSONArray("packages")
        require(packages.length() <= LexiconDocumentTree.maxMembers)
        if (packages.length() == 0) return
        val versions = create(target, "versions", Document.MIME_TYPE_DIR)
        val books = mutableMapOf<String, Uri>()
        val seen = mutableSetOf<Pair<String, String>>()
        for (index in 0 until packages.length()) {
            val entry = packages.getJSONObject(index)
            val book = entry.getString("book_id")
            val version = entry.getString("package_id")
            require(LexiconDocumentTree.bookId.matches(book) && LexiconDocumentTree.digest.matches(version))
            require(seen.add(book to version))
            val remoteBook = books.getOrPut(book) { create(versions, book, Document.MIME_TYPE_DIR) }
            val remoteVersion = create(remoteBook, version, Document.MIME_TYPE_DIR)
            val local = directory(File(source, "versions/$book/$version"))
            val manifest = manifestFile(local)
            val bytes = manifestBytes(manifest)
            require(hash(bytes) == version)
            val files = JSONObject(bytes.toString(Charsets.UTF_8)).getJSONArray("files")
            require(files.length() in 1..LexiconDocumentTree.maxMembers)
            val members = mutableSetOf<String>()
            for (file in 0 until files.length()) {
                val declared = files.getJSONObject(file)
                val name = declared.getString("path")
                require(LexiconDocumentTree.payloadName.matches(name) && members.add(name))
                writeDeclared(remoteVersion, local, declared)
            }
            writeFile(remoteVersion, manifest, bytes.size.toLong(), version)
        }
    }

    private fun publishFrozenMedia(target: Uri, content: File) {
        val local = directory(File(content, "media"))
        val files = checkNotNull(local.listFiles()).sortedBy { it.name }
        require(files.size in 1..LexiconDocumentTree.maxMembers)
        val output = create(target, "media", Document.MIME_TYPE_DIR)
        var total = 0L
        for (file in files) {
            require(LexiconDocumentTree.digest.matches(file.name))
            val length = file.length()
            require(length in 0L..LexiconDocumentTree.mediaLimit)
            total += length
            require(total <= LexiconDocumentTree.packageLimit)
            writeFile(output, file, length, file.name)
        }
    }

    private fun writeDeclared(target: Uri, directory: File, record: JSONObject, allowEmpty: Boolean = false) {
        val expected = record.getString("sha256")
        val length = LexiconDocumentTree.integer(record.get("bytes"))
        require(LexiconDocumentTree.digest.matches(expected) && (length > 0 || allowEmpty && length == 0L))
        writeFile(target, File(directory, record.getString("path")), length, expected)
    }

    private fun writeFile(parent: Uri, file: File, length: Long, expected: String) {
        require(file.canonicalFile == file && file.isFile && file.length() == length)
        val remote = create(parent, file.name, "application/octet-stream")
        file.inputStream().use { input ->
            checkNotNull(resolver.openOutputStream(remote, "w")).use { output ->
                transfer(input, output, length)
            }
        }
        val digest = checkNotNull(resolver.openInputStream(remote)).use { transfer(it, null, length) }
        require(digest == expected)
    }

    private fun transfer(input: InputStream, output: OutputStream?, length: Long): String? {
        val sha = if (output == null) MessageDigest.getInstance("SHA-256") else null
        val buffer = ByteArray(64 * 1024)
        var remaining = length
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            require(count <= remaining)
            output?.write(buffer, 0, count)
            sha?.update(buffer, 0, count)
            remaining -= count
        }
        require(remaining == 0L)
        return sha?.digest()?.let(::hex)
    }

    private fun directory(file: File): File {
        require(file.canonicalFile == file && file.isDirectory)
        return file
    }

    private fun manifestFile(parent: File) = File(parent, "manifest.json").also {
        require(it.canonicalFile == it && it.isFile)
    }

    private fun manifestBytes(file: File): ByteArray {
        val length = file.length()
        require(length in 1L..LexiconDocumentTree.manifestLimit)
        val bytes = ByteArray(length.toInt())
        DataInputStream(file.inputStream()).use {
            it.readFully(bytes)
            require(it.read() == -1)
        }
        return bytes
    }

    private fun create(parent: Uri, name: String, mime: String): Uri =
        requireNotNull(DocumentsContract.createDocument(resolver, parent, mime, name)).also {
            require(displayName(it) == name)
        }

    private fun displayName(uri: Uri): String? = resolver.query(
        uri, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null,
    )?.use { if (it.moveToFirst()) it.getString(0) else null }

    private fun containsName(parent: Uri, name: String): Boolean {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(parent))
        return checkNotNull(resolver.query(children, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)).use {
            while (it.moveToNext()) if (it.getString(0) == name) return true
            false
        }
    }

    private fun hash(bytes: ByteArray): String = hex(MessageDigest.getInstance("SHA-256").digest(bytes))

    private fun hex(bytes: ByteArray): String = bytes.joinToString("") { "%02x".format(it.toInt() and 255) }

    private companion object {
        val backupName = Regex("b-[a-f0-9]{32}\\.lxb")
        val collectionName = Regex("lexicon-[a-f0-9-]{36}\\.lexicon-export")
    }
}
