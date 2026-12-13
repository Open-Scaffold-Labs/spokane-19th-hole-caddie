package com.openscaffoldlabs.spokanegolf.core.api

import java.io.File
import java.io.FileOutputStream
import java.nio.file.AtomicMoveNotSupportedException
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/** File helpers that never remove the existing copy of a file before its replacement is safely in place. */
object SafeFile {
    /**
     * Writes [text] to a temporary file in the same folder, flushes it to disk, then swaps it in with a single move that
     * replaces the old file. The old file is never deleted first, so a crash or a failed move leaves it untouched.
     */
    fun writeAtomically(file: File, text: String) {
        file.parentFile?.mkdirs()
        val temp = File(file.parentFile, file.name + ".tmp")
        FileOutputStream(temp).use { out ->
            out.write(text.toByteArray(Charsets.UTF_8))
            out.fd.sync()
        }
        try {
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
        } catch (e: AtomicMoveNotSupportedException) {
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING)
        }
    }

    /** Renames an unreadable file to `<name>.corrupt-<millis>` so it is kept for recovery. Null when it could not be moved. */
    fun moveAside(file: File, nowMillis: Long): File? {
        val target = File(file.parentFile, "${file.name}.corrupt-$nowMillis")
        return try {
            Files.move(file.toPath(), target.toPath())
            target
        } catch (e: Exception) {
            null
        }
    }
}
