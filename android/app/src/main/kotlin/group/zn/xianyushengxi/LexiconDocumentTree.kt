package group.zn.xianyushengxi

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import org.json.JSONObject
import java.io.File

internal class LexiconDocumentTree(private val resolver: ContentResolver, private val tree: Uri) {
    private data class Child(val id: String, val directory: Boolean)
    private val root = DocumentsContract.getTreeDocumentId(tree)

    fun label(): String? = resolver.query(
        document(root), arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null,
    )?.use { if (it.moveToFirst()) it.getString(0) else null }

    fun stagePackage(directory: File) = stagePackage(root, directory)

    fun stageCollection(directory: File) {
        val expected = setOf("manifest.json", "items.jsonl", "packages.jsonl")
        val names = children(root, expected::contains, expected.size)
        val manifest = stageManifest(names, directory)
        require(manifest.getString("format") == "lexicon.collection-export.v2")
        require(manifest.get("release_allowed") == false)
        for ((key, name) in listOf("payload" to "items.jsonl", "source_packages" to "packages.jsonl")) {
            val entry = manifest.getJSONObject(key)
            val length = integer(entry.get("bytes"))
            require(entry.getString("path") == name && length in 0L..packageLimit)
            copyExact(names.getValue(name), File(directory, name), length)
        }
    }

    fun stageBackup(directory: File): Boolean {
        val names = children(root, backupNames::contains, backupNames.size)
        require(names.keys.none(sidecars::contains))
        val manifest = stageManifest(names, directory)
        val format = manifest.getString("format")
        require(format in backupFormats)
        require(manifest.get("release_allowed") == false)
        val database = manifest.getJSONObject("database")
        require(database.getString("path") == "application.sqlite")
        val length = integer(database.get("bytes"))
        require(length > 0)

        val packages = manifest.getJSONArray("packages")
        require(packages.length() <= maxMembers)
        val books = mutableMapOf<String, MutableSet<String>>()
        for (index in 0 until packages.length()) {
            val entry = packages.getJSONObject(index)
            val book = entry.getString("book_id")
            val version = entry.getString("package_id")
            require(bookId.matches(book) && digest.matches(version))
            require(books.getOrPut(book) { mutableSetOf() }.add(version))
        }
        copyExact(names.getValue("application.sqlite"), File(directory, "application.sqlite"), length)
        val content = File(directory, "content")
        check(content.mkdir())
        if (books.isNotEmpty()) {
            val contentId = folder(names, "content")
            val versionsId = folder(children(contentId, { it == "versions" }, 1), "versions")
            val remoteBooks = children(versionsId, books::containsKey, books.size)
            for ((book, versions) in books) {
                val remoteVersions = children(folder(remoteBooks, book), versions::contains, versions.size)
                for (version in versions) {
                    val destination = File(content, "versions/$book/$version")
                    check(destination.mkdirs())
                    stagePackage(folder(remoteVersions, version), destination)
                }
            }
        }
        return format != "lexicon.application-backup.v1"
    }

    fun stageFrozenMedia(directory: File, files: Map<*, *>) {
        require(files.size <= maxMembers)
        var total = 0L
        for ((name, bytes) in files) {
            require(name is String && digest.matches(name))
            val length = integer(bytes)
            require(length in 0L..mediaLimit)
            total += length
            require(total <= packageLimit)
        }
        if (files.isEmpty()) return
        val content = folder(children(root, { it == "content" }, 1), "content")
        val media = folder(children(content, { it == "media" }, 1), "media")
        val members = children(media, files::containsKey, files.size)
        val destination = File(directory, "content/media")
        check(destination.mkdir())
        for ((name, bytes) in files) {
            val filename = name as String
            copyExact(members.getValue(filename), File(destination, filename), integer(bytes))
        }
    }

    private fun stagePackage(parent: String, directory: File) {
        val names = children(parent, { it == "manifest.json" || payloadName.matches(it) }, maxMembers + 1)
        require(names.values.none { it.directory })
        val files = stageManifest(names, directory).getJSONArray("files")
        require(files.length() in 1..maxMembers)
        var total = 0L
        val seen = mutableSetOf<String>()
        for (index in 0 until files.length()) {
            val member = files.getJSONObject(index)
            val name = member.getString("path")
            val length = integer(member.get("bytes"))
            val limit = when {
                name == "content.sqlite" -> packageLimit
                name.startsWith("media-") -> mediaLimit
                else -> 8 * mib
            }
            require(payloadName.matches(name) && seen.add(name) && length in 1L..limit)
            total += length
            require(total <= packageLimit)
            copyExact(names.getValue(name), File(directory, name), length)
        }
    }

    private fun stageManifest(names: Map<String, Child>, directory: File): JSONObject {
        val manifest = File(directory, "manifest.json")
        copy(names.getValue("manifest.json"), manifest, manifestLimit)
        return JSONObject(manifest.readText(Charsets.UTF_8))
    }

    private fun document(id: String) = DocumentsContract.buildDocumentUriUsingTree(tree, id)

    private fun children(parent: String, accept: (String) -> Boolean, limit: Int): Map<String, Child> {
        val uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, parent)
        val columns = arrayOf(Document.COLUMN_DISPLAY_NAME, Document.COLUMN_DOCUMENT_ID, Document.COLUMN_MIME_TYPE)
        val names = mutableMapOf<String, Child>()
        resolver.query(uri, columns, null, null, null)?.use { rows ->
            while (rows.moveToNext()) {
                val name = rows.getString(0) ?: continue
                if (!accept(name)) continue
                val child = Child(rows.getString(1), rows.getString(2) == Document.MIME_TYPE_DIR)
                require(names.put(name, child) == null && names.size <= limit)
            }
        } ?: error("Could not list the chosen directory")
        return names
    }

    private fun folder(names: Map<String, Child>, name: String): String =
        names.getValue(name).also { require(it.directory) }.id

    private fun copyExact(child: Child, destination: File, length: Long) {
        require(copy(child, destination, length) == length)
    }

    private fun copy(child: Child, destination: File, limit: Long): Long {
        require(!child.directory)
        val input = resolver.openInputStream(document(child.id)) ?: error("Document is unreadable")
        var total = 0L
        input.use { source ->
            destination.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = source.read(buffer)
                    if (count < 0) break
                    require(count.toLong() <= limit - total)
                    output.write(buffer, 0, count)
                    total += count
                }
            }
        }
        return total
    }

    companion object {
        fun integer(value: Any?): Long {
            require(value is Int || value is Long)
            return (value as Number).toLong()
        }

        // Match the Dart package, backup and frozen-media validators.
        const val maxMembers = 10000
        const val mib = 1024L * 1024L
        const val manifestLimit = 4 * mib
        const val packageLimit = 1024 * mib
        const val mediaLimit = 64 * mib
        val payloadName = Regex("content\\.sqlite|(?:entries|items)-[0-9]{5}\\.jsonl\\.gz|media-[a-f0-9]{64}\\.[a-z0-9]{1,4}")
        val bookId = Regex("[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}")
        val digest = Regex("[0-9a-f]{64}")
        val sidecars = setOf("application.sqlite-wal", "application.sqlite-shm", "application.sqlite-journal")
        val backupNames = sidecars + setOf("manifest.json", "application.sqlite", "content")
        val backupFormats = setOf("lexicon.application-backup.v1", "lexicon.application-backup.v2",
            "lexicon.application-backup.v3")
    }
}
