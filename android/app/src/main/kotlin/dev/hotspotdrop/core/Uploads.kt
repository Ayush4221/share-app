package dev.hotspotdrop.core

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.security.MessageDigest
import java.util.BitSet
import java.util.Properties
import java.util.concurrent.ConcurrentHashMap

/** A file is saved in units of this size. What arrived of a request that was cut off is kept, unit by unit. */
const val UNIT = 256 * 1024

/** The most that one request may carry. */
const val MAX_PIECE = 8 * 1024 * 1024

/**
 * Files being received. Each file has a small record on disk listing the units already saved,
 * so a transfer continues after a dropped connection, a page reload or an app restart.
 */
class Uploads(private val storage: Storage, private val stateDir: File) {

    inner class Upload(val id: String, val name: String, val size: Long, val location: String) {
        val chunkCount = ((size + UNIT - 1) / UNIT).toInt()
        val saved = BitSet(chunkCount)
        var finished = false
            private set

        /** The file was deleted or moved away after it arrived. */
        @Volatile var gone = false
        private var channel: FileChannel? = null
        lateinit var transfer: Transfer

        fun chunkLength(index: Int): Int =
            minOf(UNIT.toLong(), size - index.toLong() * UNIT).toInt()

        @Synchronized
        fun savedBytes(): Long {
            var total = 0L
            for (i in 0 until chunkCount) if (saved[i]) total += chunkLength(i)
            return total
        }

        /** What is still to come, as pairs of a first unit and a number of units. */
        @Synchronized
        fun missing(): List<Pair<Int, Int>> = buildList {
            var from = saved.nextClearBit(0)
            while (from < chunkCount) {
                val next = saved.nextSetBit(from).let { if (it < 0) chunkCount else it }
                add(from to next - from)
                from = saved.nextClearBit(next)
            }
        }

        /** How many units a request of [length] bytes from unit [first] holds, or 0 when it doesn't fit. */
        fun unitsIn(first: Int, length: Long): Int {
            if (first !in 0 until chunkCount || length !in 1..MAX_PIECE.toLong()) return 0
            val count = ((length + UNIT - 1) / UNIT).toInt()
            val whole = first + count <= chunkCount && (count - 1L) * UNIT + chunkLength(first + count - 1) == length
            return if (whole) count else 0
        }

        @Synchronized
        private fun has(index: Int) = saved[index]

        @Synchronized
        private fun channel(): FileChannel = channel
            ?: (storage.open(location) ?: throw IOException("The unfinished file is gone")).also { channel = it }

        /** Saves units straight from the network. If the connection drops, the whole units before that stay. */
        fun receive(first: Int, count: Int, input: InputStream) {
            for (index in first until first + count) receive(index, input)
        }

        private fun receive(index: Int, input: InputStream) {
            val length = chunkLength(index)
            val buffer = BUFFERS.get()!!
            // A retry of a unit that did arrive: read it so the connection stays usable, then ignore it.
            val out = if (finished || has(index)) null else channel()
            var done = 0
            try {
                while (done < length) {
                    val n = input.read(buffer, 0, minOf(buffer.size, length - done))
                    if (n < 0) throw IOException("Connection closed during unit $index")
                    if (out != null) {
                        val bytes = ByteBuffer.wrap(buffer, 0, n)
                        var position = index.toLong() * UNIT + done
                        while (bytes.hasRemaining()) position += out.write(bytes, position)
                        transfer.add(n.toLong())
                    }
                    done += n
                }
            } catch (e: Exception) {
                if (out != null) transfer.undo(done.toLong())
                throw e
            }
            if (out != null) markSaved(index, length)
        }

        @Synchronized
        private fun markSaved(index: Int, length: Int) {
            if (saved[index]) {
                // Two connections delivered the same unit.
                transfer.undo(length.toLong())
                return
            }
            DataOutputStream(FileOutputStream(chunksFile(id), true)).use { it.writeInt(index) }
            saved.set(index)
            finishIfComplete()
        }

        @Synchronized
        fun close() {
            channel?.close()
            channel = null
        }

        @Synchronized
        fun finishIfComplete() {
            if (finished || saved.cardinality() < chunkCount) return
            channel?.close()
            channel = null
            storage.finish(location)
            finished = true
            infoFile(id).delete()
            chunksFile(id).delete()
            transfer.complete()
        }
    }

    private val uploads = ConcurrentHashMap<String, Upload>()

    init {
        stateDir.mkdirs()
        deleteOldPartials()
    }

    fun get(id: String): Upload? = uploads[id]

    /** Looks which completed files are still in the folder. Can be slow. */
    fun check() = uploads.values.filter { it.finished }.forEach { it.gone = !storage.kept(it.location) }

    /** Forgets files in memory. What was saved of an unfinished file stays, so it can continue later. */
    @Synchronized
    fun release() {
        uploads.values.forEach { runCatching { it.close() } }
        uploads.clear()
    }

    /** Starts a file, or returns the existing one if the same file was already partly sent. */
    @Synchronized
    fun start(key: String, rawName: String, mime: String, size: Long): Upload {
        val name = safeName(rawName)
        val id = sha256("$key|$name|$size|$UNIT")
        uploads[id]?.let { if (if (it.finished) storage.kept(it.location) else storage.exists(it.location)) return it }

        val upload = load(id) ?: run {
            if (storage.freeBytes() < size + SPARE_BYTES) throw NotEnoughSpace()
            Upload(id, name, size, storage.create(name, mime)).also(::save)
        }
        upload.transfer = Transfer(id, name, size, incoming = true, startAt = upload.savedBytes())
        upload.finishIfComplete()
        uploads[id] = upload
        return upload
    }

    private fun save(upload: Upload) {
        chunksFile(upload.id).delete()
        val p = Properties()
        p["name"] = upload.name
        p["size"] = upload.size.toString()
        p["location"] = upload.location
        infoFile(upload.id).outputStream().use { p.store(it, null) }
    }

    private fun load(id: String): Upload? {
        val upload = read(id) ?: return null
        if (!storage.exists(upload.location)) return null
        val file = chunksFile(id)
        if (file.exists()) DataInputStream(file.inputStream().buffered()).use { input ->
            repeat((file.length() / 4).toInt()) {
                val index = input.readInt()
                if (index in 0 until upload.chunkCount) upload.saved.set(index)
            }
        }
        return upload
    }

    private fun read(id: String): Upload? {
        val file = infoFile(id)
        if (!file.exists()) return null
        val p = Properties()
        file.inputStream().use { p.load(it) }
        val size = p.getProperty("size")?.toLongOrNull() ?: return null
        return Upload(id, p.getProperty("name") ?: return null, size, p.getProperty("location") ?: return null)
    }

    private fun deleteOldPartials() {
        val cutoff = System.currentTimeMillis() - KEEP_PARTIALS_MS
        stateDir.listFiles { f -> f.name.endsWith(".info") }?.forEach { info ->
            val id = info.name.removeSuffix(".info")
            if (maxOf(info.lastModified(), chunksFile(id).lastModified()) < cutoff) {
                read(id)?.let { storage.delete(it.location) }
                info.delete()
                chunksFile(id).delete()
            }
        }
    }

    private fun infoFile(id: String) = File(stateDir, "$id.info")
    private fun chunksFile(id: String) = File(stateDir, "$id.chunks")

    class NotEnoughSpace : IOException("Not enough free space on the phone")

    companion object {
        private const val SPARE_BYTES = 50_000_000L
        private const val KEEP_PARTIALS_MS = 7L * 24 * 60 * 60 * 1000
        private val BUFFERS = object : ThreadLocal<ByteArray>() {
            override fun initialValue() = ByteArray(256 * 1024)
        }

        fun safeName(raw: String): String {
            val cleaned = raw.substringAfterLast('/').substringAfterLast('\\')
                .map { if (it < ' ' || it in "<>:\"|?*" || it == '\u007f') '_' else it }
                .joinToString("").trim().trimStart('.')
            if (cleaned.isEmpty()) return "file"
            if (cleaned.length <= 120) return cleaned
            val extension = cleaned.substringAfterLast('.', "").take(10)
            return cleaned.take(100) + if (extension.isEmpty()) "" else ".$extension"
        }

        private fun sha256(text: String) = MessageDigest.getInstance("SHA-256")
            .digest(text.toByteArray()).take(12).joinToString("") { "%02x".format(it) }
    }
}
