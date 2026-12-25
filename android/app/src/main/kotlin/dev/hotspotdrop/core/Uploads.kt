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

const val CHUNK_SIZE = 4 * 1024 * 1024

/**
 * Files being received. Each file has a small record on disk listing the pieces already saved,
 * so a transfer continues after a dropped connection, a page reload or an app restart.
 */
class Uploads(private val storage: Storage, private val stateDir: File) {

    inner class Upload(val id: String, val name: String, val size: Long, val location: String) {
        val chunkCount = ((size + CHUNK_SIZE - 1) / CHUNK_SIZE).toInt()
        val saved = BitSet(chunkCount)
        var finished = false
            private set
        private var channel: FileChannel? = null
        lateinit var transfer: Transfer

        fun chunkLength(index: Int): Int =
            minOf(CHUNK_SIZE.toLong(), size - index.toLong() * CHUNK_SIZE).toInt()

        fun savedBytes(): Long {
            var total = 0L
            for (i in 0 until chunkCount) if (saved[i]) total += chunkLength(i)
            return total
        }

        @Synchronized
        fun missing(): List<Int> = (0 until chunkCount).filter { !saved[it] }

        @Synchronized
        private fun has(index: Int) = saved[index]

        @Synchronized
        private fun channel(): FileChannel = channel
            ?: (storage.open(location) ?: throw IOException("The unfinished file is gone")).also { channel = it }

        /** Saves one piece straight from the network. Throws if the connection drops part-way. */
        fun receive(index: Int, input: InputStream) {
            val length = chunkLength(index)
            val buffer = BUFFERS.get()!!
            // A retry of a piece that did arrive: read it so the connection stays usable, then ignore it.
            val out = if (finished || has(index)) null else channel()
            var done = 0
            try {
                while (done < length) {
                    val n = input.read(buffer, 0, minOf(buffer.size, length - done))
                    if (n < 0) throw IOException("Connection closed during piece $index")
                    if (out != null) {
                        val bytes = ByteBuffer.wrap(buffer, 0, n)
                        var position = index.toLong() * CHUNK_SIZE + done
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
                // Two connections delivered the same piece.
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
        val id = sha256("$key|$name|$size")
        uploads[id]?.let { if (storage.exists(it.location)) return it }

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
