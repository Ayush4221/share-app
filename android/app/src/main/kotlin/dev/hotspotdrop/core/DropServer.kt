package dev.hotspotdrop.core

import java.io.BufferedInputStream
import java.io.EOFException
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.BindException
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.Collections
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * A small HTTP server for one other device at a time. [door] decides whether a request is let in.
 * Data is not encrypted beyond what the Wi-Fi itself does.
 */
class DropServer(
    storage: Storage,
    stateDir: File,
    private val deviceName: String,
    private val page: ByteArray,
) {
    val door = Door()
    private val uploads = Uploads(storage, stateDir)
    private val shared = Collections.synchronizedMap(LinkedHashMap<String, SharedFile>())
    private val transfers = Collections.synchronizedMap(LinkedHashMap<String, Transfer>())
    private val sockets: MutableSet<Socket> = Collections.newSetFromMap(ConcurrentHashMap())
    private val pool = ThreadPoolExecutor(0, 64, 30, TimeUnit.SECONDS, SynchronousQueue())
    private var server: ServerSocket? = null
    private val beacon = Beacon {
        door.link?.takeIf { door.asking == null }
            ?.let { """{"app":"hotspot-drop","name":${quote(deviceName)},"port":$port,"link":${quote(it)}}""" }
    }

    /** What the iPhone is sending now: how many files and bytes were chosen, not only what has started. */
    @Volatile var batch: Map<String, Any>? = null
        private set

    /** Address of the last other device whose request arrived, even one that was refused. */
    @Volatile var lastVisitor: String? = null
        private set

    /** What the page last said about how its requests go. Logged when it changes. */
    @Volatile private var note: String? = null

    val port: Int get() = server?.localPort ?: 0

    fun start(preferredPort: Int = 8080) {
        // With no address given, this listens on both IPv4 and IPv6.
        val socket = try {
            bind(preferredPort)
        } catch (e: BindException) {
            bind(0)
        }
        server = socket
        Thread({ acceptLoop(socket) }, "drop-accept").start()
        beacon.start()
    }

    private fun bind(port: Int): ServerSocket {
        val socket = ServerSocket()
        try {
            socket.reuseAddress = true
            socket.bind(InetSocketAddress(port), 50)
        } catch (e: IOException) {
            socket.close()
            throw e
        }
        return socket
    }

    fun stop() {
        server?.close()
        beacon.stop()
        sockets.forEach { runCatching { it.close() } }
        pool.shutdownNow()
    }

    fun share(files: List<SharedFile>) = files.forEach { shared[it.id] = it }

    fun unshare(id: String) {
        shared.remove(id)
    }

    fun sharedFiles(): List<SharedFile> = synchronized(shared) { shared.values.toList() }

    fun snapshots(): List<Map<String, Any>> =
        synchronized(transfers) { transfers.values.toList() }.map { it.snapshot() }

    /** Call about once a second. Ends links, requests and connections that nobody is using. */
    fun tidy() {
        if (door.expire(busy = snapshots().any { it["state"] == "active" })) disconnect()
    }

    /**
     * Ends the connection and forgets it: nothing stays on offer for the next device.
     * Unfinished files stay on the phone, so sending one again later continues it.
     */
    fun disconnect() {
        door.leave()
        sockets.forEach { runCatching { it.close() } }
        shared.clear()
        transfers.clear()
        batch = null
        uploads.release()
    }

    /** Looks which received files were deleted since. Can be slow. */
    fun checkReceived() = uploads.check()

    fun isGone(id: String): Boolean = uploads.get(id)?.gone == true

    /** Where a completely received file was saved, or null. */
    fun savedAt(id: String): String? = uploads.get(id)?.takeIf { it.finished }?.location

    private fun deviceIn(agent: String) = listOf("iPhone", "iPad", "Mac", "Windows", "Android").find { it in agent }

    private fun acceptLoop(socket: ServerSocket) {
        while (!socket.isClosed) {
            val client = try {
                socket.accept()
            } catch (e: IOException) {
                if (socket.isClosed) return
                Thread.sleep(100)
                continue
            }
            // One device can't take every place, and nobody outside this network gets one.
            val from = client.inetAddress
            if (!Addresses.near(client) || sockets.count { it.inetAddress == from } >= MOST_EACH) {
                runCatching { client.close() }
                continue
            }
            sockets.add(client)
            try {
                pool.execute { serve(client) }
            } catch (e: RejectedExecutionException) {
                sockets.remove(client)
                runCatching { client.close() }
            }
        }
    }

    private class Request(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
        val body: InputStream,
        val out: OutputStream,
    ) {
        val length = headers["content-length"]?.toLongOrNull() ?: 0L
        val cookie = headers["cookie"]?.split(';')?.map { it.trim() }
            ?.firstOrNull { it.startsWith("$COOKIE=") }?.substringAfter('=')
    }

    private fun serve(client: Socket) {
        try {
            client.use {
                client.tcpNoDelay = true
                // Whoever has not been let in yet has to be quick.
                client.soTimeout = STRANGER_MS
                val input = BufferedInputStream(client.getInputStream(), 64 * 1024)
                val out = client.getOutputStream()
                while (true) {
                    val request = readRequest(input, out) ?: return
                    if (client.inetAddress != client.localAddress) lastVisitor = client.inetAddress.hostAddress
                    if (!handle(request, client)) return
                    if (request.headers["connection"].equals("close", ignoreCase = true)) return
                }
            }
        } catch (e: IOException) {
            // The other side went away. The page retries whatever was cut off.
        } catch (e: Exception) {
            // Nothing that another device sends may end the app.
            System.err.println("A request failed: $e")
        } finally {
            sockets.remove(client)
        }
    }

    private fun readRequest(input: InputStream, out: OutputStream): Request? {
        val first = readLine(input) ?: return null
        val parts = first.split(' ')
        if (parts.size != 3) throw IOException("Bad request")
        val headers = HashMap<String, String>()
        while (true) {
            val line = readLine(input) ?: throw EOFException()
            if (line.isEmpty()) break
            if (headers.size > 100) throw IOException("Too many headers")
            headers[line.substringBefore(':').trim().lowercase()] = line.substringAfter(':', "").trim()
        }
        return Request(parts[0], parts[1].substringBefore('?'), headers, input, out)
    }

    private fun readLine(input: InputStream): String? {
        val line = StringBuilder()
        while (true) {
            val b = input.read()
            if (b < 0) return if (line.isEmpty()) null else throw EOFException()
            if (b == '\n'.code) return line.toString().removeSuffix("\r")
            if (line.length > 8192) throw IOException("Line too long")
            line.append(b.toChar())
        }
    }

    /** Returns false when the connection must be closed because the body was not read. */
    private fun handle(r: Request, client: Socket): Boolean {
        val parts = r.path.trim('/').split('/')
        val action = parts.getOrElse(1) { "" }
        val pass = door.check(parts[0], r.cookie)
        val opensPage = r.method == "GET" && action == ""
        client.soTimeout = if (pass == Door.Pass.ALLOWED) GUEST_MS else STRANGER_MS
        if (pass == Door.Pass.UNKNOWN) {
            if (opensPage) reply(r, 403, "text/html; charset=utf-8", REACHED_PAGE)
            else return refuse(r, 403, "This connection has ended. Scan a new code on the phone.")
            return skipBody(r)
        }
        // Before a device is allowed in, it can only load the page, ask, and see whether it was allowed.
        when {
            opensPage -> {
                // The page builds its own addresses from this one, so it needs the closing slash.
                if (r.path.endsWith("/")) reply(r, 200, "text/html; charset=utf-8", page, PAGE_RULES)
                else reply(r, 301, "text/plain", ByteArray(0), "Location: /${parts[0]}/\r\n")
                return true
            }
            r.method == "GET" && action == "session" -> {
                session(r, pass)
                return true
            }
            r.method == "POST" && action == "ask" && r.length == 0L -> {
                if (pass != Door.Pass.NEW) {
                    session(r, pass)
                    return true
                }
                val agent = r.headers["user-agent"].orEmpty()
                val ask = door.ask(parts[0], deviceIn(agent), app = agent.startsWith("HotspotDrop"))
                if (ask == null) json(r, 409, """{"error":"Another device is asking to connect. Try again in a minute."}""")
                else session(
                    r, Door.Pass.WAITING,
                    "Set-Cookie: $COOKIE=${ask.secret}; Path=/${parts[0]}/; HttpOnly; SameSite=Strict\r\n",
                )
                return true
            }
            r.method == "POST" && action == "enter" && pass == Door.Pass.WAITING -> {
                val form = readForm(r) ?: return false
                when (val left = door.enter(parts[0], r.cookie, form["code"].orEmpty())) {
                    null -> session(r, Door.Pass.ALLOWED)
                    0 -> json(r, 403, """{"error":"Too many wrong numbers. Scan a new code on the phone."}""")
                    else -> json(r, 422, """{"error":"Wrong number","left":$left}""")
                }
                return true
            }
            pass != Door.Pass.ALLOWED -> return refuse(r, 401, "The phone has not allowed this device.")
        }
        when {
            r.method == "GET" && action == "files" -> json(r, 200, filesJson())
            r.method == "GET" && action == "file" -> download(r, parts.getOrElse(2) { "" })
            r.method == "POST" && action == "start" -> return startUpload(r)
            // The page reports when it goes to the background, where browsers may stop it from sending.
            r.method == "POST" && action == "seen" -> {
                val form = readForm(r) ?: return false
                door.guest?.hidden = form["hidden"] == "1"
                json(r, 200, "{}")
            }
            r.method == "POST" && action == "leave" && r.length == 0L -> {
                json(r, 200, "{}")
                disconnect()
                return false
            }
            r.method == "POST" && action == "end" -> {
                val form = readForm(r) ?: return false
                batch?.let { if (it["id"] == form["batch"]) batch = it + ("ended" to true) }
                json(r, 200, "{}")
            }
            r.method == "GET" && action == "chunk" -> progress(r, parts.getOrElse(2) { "" })
            r.method == "PUT" && action == "chunk" && parts.size == 4 -> return receiveChunk(r, parts[2], parts[3])
            else -> return refuse(r, 404, "Not found")
        }
        return true
    }

    /**
     * Reads what was sent before saying no. Closing early could lose the answer on its way, and the
     * page would then take the refusal for a lost connection and keep trying.
     */
    private fun refuse(r: Request, status: Int, reason: String): Boolean {
        val usable = skipBody(r)
        json(r, status, """{"error":${quote(reason)}}""")
        return usable
    }

    private fun skipBody(r: Request): Boolean {
        if (r.length > MAX_PIECE) return false
        val buffer = ByteArray(16 * 1024)
        var left = r.length.toInt()
        while (left > 0) {
            val n = r.body.read(buffer, 0, minOf(buffer.size, left))
            if (n < 0) throw EOFException()
            left -= n
        }
        return true
    }

    private fun session(r: Request, pass: Door.Pass, extra: String = "") {
        val body = """{"state":"${pass.name.lowercase()}","device":${quote(deviceName)}}"""
        reply(r, 200, "application/json", body.toByteArray(), extra)
    }

    /** Returns null, after replying, when the body is missing or too large. */
    private fun readForm(r: Request): Map<String, String>? {
        if (r.length !in 1..16_384) {
            json(r, 400, """{"error":"Bad request"}""")
            return null
        }
        val body = ByteArray(r.length.toInt())
        var read = 0
        while (read < body.size) {
            val n = r.body.read(body, read, body.size - read)
            if (n < 0) throw EOFException()
            read += n
        }
        return try {
            String(body, Charsets.UTF_8).split('&').associate {
                decode(it.substringBefore('=')) to decode(it.substringAfter('=', ""))
            }
        } catch (e: IllegalArgumentException) {
            json(r, 400, """{"error":"Bad request"}""")
            null
        }
    }

    private fun startUpload(r: Request): Boolean {
        val form = readForm(r) ?: return false
        val size = form["size"]?.toLongOrNull()
        val name = form["name"]
        val key = form["key"]
        if (size == null || size < 0 || size > MAX_SIZE || name == null || key == null) {
            json(r, 400, """{"error":"Bad request"}""")
            return true
        }
        try {
            val upload = uploads.start(key, name, form["type"].orEmpty(), size)
            val batchId = form["batch"] ?: upload.id
            upload.transfer.batch = batchId
            transfers[upload.id] = upload.transfer
            batch = mapOf(
                "id" to batchId,
                "files" to (form["batchFiles"]?.toIntOrNull() ?: 1),
                "bytes" to (form["batchBytes"]?.toLongOrNull() ?: size),
                "ended" to false,
            )
            json(r, 200, """{"id":"${upload.id}","unit":$UNIT,"missing":${missing(upload)}}""")
        } catch (e: Uploads.NotEnoughSpace) {
            json(r, 507, """{"error":${quote(e.message!!)}}""")
        } catch (e: Exception) {
            System.err.println("Can't save a file: $e")
            json(r, 500, """{"error":"The phone couldn't save this file"}""")
        }
        return true
    }

    private fun missing(upload: Uploads.Upload) =
        upload.missing().joinToString(",", "[", "]") { (from, count) -> "[$from,$count]" }

    /** Tells the page what has arrived, because a browser may never pass on the answer to a piece. */
    private fun progress(r: Request, id: String) {
        val upload = uploads.get(id) ?: return json(r, 404, """{"error":"Unknown file"}""")
        r.headers["x-note"]?.take(80)?.let { if (it != note) println("Page: ${quote(it)}") else null }
        note = r.headers["x-note"]?.take(80)
        json(r, 200, """{"saved":${upload.savedBytes()},"missing":${missing(upload)}}""")
    }

    private fun receiveChunk(r: Request, id: String, indexText: String): Boolean {
        val upload = uploads.get(id)
        val index = indexText.toIntOrNull()
        if (upload == null || index == null) {
            // 404 tells the page to call start again, for example after this app restarted.
            return refuse(r, 404, "Unknown file")
        }
        val count = upload.unitsIn(index, r.length)
        if (count == 0) return refuse(r, 400, "Wrong piece size")
        upload.receive(index, count, r.body)
        // After a stall the page asks for a new connection for every piece.
        val last = r.headers["x-last"] != null
        val body = """{"done":${upload.finished}}""".toByteArray()
        reply(r, 200, "application/json", body, if (last) "Connection: close\r\n" else "")
        return !last
    }

    private fun filesJson(): String {
        val files = sharedFiles().joinToString(",") {
            """{"id":${quote(it.id)},"name":${quote(it.name)},"size":${it.size}}"""
        }
        return """{"device":${quote(deviceName)},"files":[$files]}"""
    }

    private fun download(r: Request, id: String) {
        val file = shared[id] ?: return json(r, 404, """{"error":"No longer shared"}""")
        val source = try {
            file.open()
        } catch (e: Exception) {
            return json(r, 410, """{"error":"The file can no longer be read"}""")
        }
        source.use { stream ->
            val etag = "\"${file.id}\""
            val ifRange = r.headers["if-range"]
            val wanted = r.headers["range"]?.takeIf { ifRange == null || ifRange == etag }
            val range = wanted?.let { parseRange(it, file.size) }
            if (wanted != null && range == null) {
                return reply(r, 416, "text/plain", ByteArray(0), "Content-Range: bytes */${file.size}\r\n")
            }
            val from = range?.first ?: 0L
            val end = (range?.last ?: (file.size - 1)) + 1
            val fallback = file.name.map { if (it in ' '..'~' && it != '"' && it != '\\') it else '_' }.joinToString("")
            val encoded = URLEncoder.encode(file.name, "UTF-8").replace("+", "%20")
            val head = StringBuilder("HTTP/1.1 ${if (range == null) "200 OK" else "206 Partial Content"}\r\n")
                .append("Content-Type: ${file.mime}\r\n")
                .append("Content-Length: ${end - from}\r\n")
                .append("Content-Disposition: attachment; filename=\"$fallback\"; filename*=UTF-8''$encoded\r\n")
                .append("Accept-Ranges: bytes\r\nETag: $etag\r\nCache-Control: no-store\r\n")
            if (range != null) head.append("Content-Range: bytes $from-${end - 1}/${file.size}\r\n")
            r.out.write(head.append("\r\n").toString().toByteArray(Charsets.ISO_8859_1))

            val transfer = synchronized(transfers) {
                transfers.getOrPut(id) { Transfer(id, file.name, file.size, incoming = false) }
            }
            transfer.seek(from)
            stream.channel.position(from)
            val buffer = ByteArray(256 * 1024)
            var left = end - from
            while (left > 0) {
                val n = stream.read(buffer, 0, minOf(buffer.size.toLong(), left).toInt())
                if (n < 0) throw EOFException("${file.name} got shorter")
                r.out.write(buffer, 0, n)
                transfer.add(n.toLong())
                left -= n
            }
            if (end == file.size) transfer.complete()
        }
    }

    private fun json(r: Request, status: Int, body: String) =
        reply(r, status, "application/json; charset=utf-8", body.toByteArray())

    private fun reply(r: Request, status: Int, type: String, body: ByteArray, extra: String = "") {
        val head = "HTTP/1.1 $status ${REASONS[status] ?: "Error"}\r\nContent-Type: $type\r\n" +
            "Content-Length: ${body.size}\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\n" +
            "X-Content-Type-Options: nosniff\r\n$extra\r\n"
        r.out.write(head.toByteArray(Charsets.ISO_8859_1) + body)
        r.out.flush()
    }

    companion object {
        private const val COOKIE = "drop"
        private const val MAX_SIZE = 1L shl 40

        /** Connections from one address. A browser opens six, and some more after a stall. */
        private const val MOST_EACH = 24
        private const val STRANGER_MS = 5_000
        private const val GUEST_MS = 30_000

        /** The page has everything in it and talks to this phone only. */
        private const val PAGE_RULES = "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; " +
            "style-src 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; base-uri 'none'; " +
            "form-action 'none'; frame-ancestors 'none'\r\n"
        private val REASONS = mapOf(
            200 to "OK", 301 to "Moved Permanently", 400 to "Bad Request", 401 to "Unauthorized", 403 to "Forbidden",
            404 to "Not Found", 409 to "Conflict", 410 to "Gone", 416 to "Range Not Satisfiable",
            500 to "Internal Server Error", 507 to "Insufficient Storage",
        )
        private val REACHED_PAGE = ("<!doctype html><meta name=viewport content='width=device-width'>" +
            "<body style='font:18px system-ui;padding:24px'><h2>It works: you reached the other phone</h2>" +
            "<p>This link is not in use. Tap New connection in the app and scan the code it shows.</p>").toByteArray()

        /** Returns null when the range cannot be satisfied. Only single ranges are supported. */
        fun parseRange(header: String, size: Long): LongRange? {
            val match = Regex("bytes=(\\d*)-(\\d*)").matchEntire(header.trim()) ?: return null
            val (a, b) = match.destructured
            val from: Long
            val to: Long
            if (a.isEmpty()) {
                val tail = b.toLongOrNull() ?: return null
                if (tail == 0L) return null
                from = maxOf(0, size - tail)
                to = size - 1
            } else {
                from = a.toLongOrNull() ?: return null
                to = minOf(b.toLongOrNull() ?: Long.MAX_VALUE, size - 1)
            }
            return if (from in 0..to) from..to else null
        }

        private fun decode(text: String): String = URLDecoder.decode(text, "UTF-8")

        fun quote(text: String): String = buildString {
            append('"')
            for (c in text) when {
                c == '"' || c == '\\' -> append('\\').append(c)
                c < ' ' || c == '\u2028' || c == '\u2029' || c == '<' -> append("\\u%04x".format(c.code))
                else -> append(c)
            }
            append('"')
        }
    }
}
