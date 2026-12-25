package dev.hotspotdrop.core

import java.io.FileInputStream
import java.nio.channels.FileChannel

/** Where received files go. Android uses Downloads; the laptop test uses a plain folder. */
interface Storage {
    /** Creates an unfinished file. The returned location must still work after the app restarts. */
    fun create(name: String, mime: String): String

    /** Opens an unfinished file for writing at any offset, or null if it no longer exists. */
    fun open(location: String): FileChannel?

    /** Makes a completed file visible to the user under its final name. */
    fun finish(location: String): String

    fun exists(location: String): Boolean

    /** Whether a completed file is still in the folder, and not deleted or moved away since. */
    fun kept(location: String): Boolean = exists(location)

    fun delete(location: String)

    fun freeBytes(): Long
}

/** A file on this phone offered to the iPhone. [open] is called once per download request. */
class SharedFile(
    val id: String,
    val name: String,
    val size: Long,
    val mime: String,
    val open: () -> FileInputStream,
)
