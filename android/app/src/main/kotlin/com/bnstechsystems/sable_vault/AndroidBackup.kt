package com.bnstechsystems.sable_vault

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import java.util.UUID

/**
 * Saves automatic copies in the folder the user picked. A folder can be slow, or
 * hold thousands of files, so never call this on the main thread.
 */
class AndroidBackup(private val resolver: ContentResolver) {
    private companion object {
        const val KEPT = 7
        const val MAX_BYTES = 32 * 1024 * 1024
    }
    private var lastMillis = 0L

    fun write(directory: String, snapshot: String, id: String) {
        val bytes = snapshot.toByteArray(Charsets.UTF_8)
        require(Regex("^[a-f0-9]{32}$").matches(id) && bytes.size <= MAX_BYTES && snapshot.startsWith("{"))
        val folder = Uri.parse(directory)
        if (folder.scheme != "content" || resolver.persistedUriPermissions.none {
            it.uri == folder && it.isWritePermission && it.isReadPermission
        }) throw SecurityException()
        val newest = copies(folder, id).firstOrNull()
        if (newest != null && holds(newest, bytes)) return
        lastMillis = maxOf(System.currentTimeMillis(), lastMillis + 1)
        val name = "spar-auto-$id-${lastMillis.toString().padStart(16, '0')}-${UUID.randomUUID()}.svlt.json"
        val parent = DocumentsContract.buildDocumentUriUsingTree(folder, DocumentsContract.getTreeDocumentId(folder))
        val created = DocumentsContract.createDocument(resolver, parent, "application/json", name)
            ?: throw IllegalStateException()
        try {
            resolver.openOutputStream(created, "wt")?.use { it.write(bytes); it.flush() } ?: throw IllegalStateException()
        } catch (error: Exception) {
            try { DocumentsContract.deleteDocument(resolver, created) } catch (_: Exception) {}
            throw error
        }
    }

    /** Deletes old automatic copies of this vault. A later call continues an interrupted one. */
    fun clean(directory: String, id: String, interrupted: () -> Boolean) {
        for (old in copies(Uri.parse(directory), id).drop(KEPT)) {
            if (interrupted()) return
            try { DocumentsContract.deleteDocument(resolver, old) } catch (_: Exception) {}
        }
    }

    /**
     * Newest first. Only .json files that this app named count as automatic copies,
     * so the secure key, exported .svlt files and everything else are left alone.
     */
    private fun copies(folder: Uri, id: String): List<Uri> {
        val automatic = Regex("^spar-auto-$id-[0-9]{16}-[a-f0-9-]{36}\\.svlt(\\.json)+$")
        val found = mutableListOf<Pair<String, String>>()
        resolver.query(
            DocumentsContract.buildChildDocumentsUriUsingTree(folder, DocumentsContract.getTreeDocumentId(folder)),
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE
            ), null, null, null
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                val document = cursor.getString(0) ?: continue
                val name = cursor.getString(1) ?: continue
                if (automatic.matches(name) && cursor.getString(2) != DocumentsContract.Document.MIME_TYPE_DIR) {
                    found.add(name to document)
                }
            }
        }
        return found.sortedByDescending { it.first }
            .map { DocumentsContract.buildDocumentUriUsingTree(folder, it.second) }
    }

    private fun holds(copy: Uri, bytes: ByteArray): Boolean = try {
        resolver.openInputStream(copy)?.use { stream ->
            val buffer = ByteArray(bytes.size + 1)
            var size = 0
            while (size < buffer.size) {
                val count = stream.read(buffer, size, buffer.size - size)
                if (count <= 0) break
                size += count
            }
            size == bytes.size && bytes.indices.all { buffer[it] == bytes[it] }
        } ?: false
    } catch (_: Exception) {
        false
    }
}
