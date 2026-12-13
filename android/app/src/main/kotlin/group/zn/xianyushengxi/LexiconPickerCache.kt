package group.zn.xianyushengxi

import java.io.File
import java.util.UUID

internal object LexiconPickerCache {
    private val opened = mutableSetOf<File>()

    @Synchronized
    fun open(parent: File): File {
        requireCacheRoot(parent)
        check(parent.isDirectory || parent.mkdir())
        if (parent !in opened) {
            val entries = checkNotNull(parent.listFiles())
            for (entry in entries) {
                if (isToken(entry.name)) {
                    runCatching {
                        if (entry.isDirectory && entry.canonicalFile == entry) remove(entry)
                    }
                }
            }
            // Activity recreation keeps the same process and may leave an active picker.
            opened.add(parent)
        }
        return parent
    }

    fun owned(parent: File, token: String): File {
        requireCacheRoot(parent)
        require(isToken(token))
        val directory = File(parent, token)
        require(directory.canonicalFile == directory)
        return directory
    }

    fun remove(path: File): Boolean {
        // A link can be unlinked, but its destination is never traversed.
        if (path.isDirectory && path.canonicalFile == path) {
            val children = path.listFiles() ?: return false
            if (!children.all(::remove)) return false
        }
        return path.delete() || !path.exists()
    }

    private fun requireCacheRoot(parent: File) {
        require(parent.name == "lexicon-package-picker" && parent.canonicalFile == parent)
    }

    private fun isToken(name: String): Boolean =
        runCatching { UUID.fromString(name).toString() == name }.getOrDefault(false)
}
