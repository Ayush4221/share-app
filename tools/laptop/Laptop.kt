package dev.hotspotdrop.laptop

import dev.hotspotdrop.core.Addresses
import dev.hotspotdrop.core.DropServer
import dev.hotspotdrop.core.SharedFile
import dev.hotspotdrop.core.Storage
import java.io.File
import java.io.FileInputStream
import java.io.RandomAccessFile
import java.net.InetAddress
import java.nio.channels.FileChannel

/** Runs the phone's server on a computer, to test it before the Android app is installed. */
class FolderStorage(private val folder: File) : Storage {
    init { folder.mkdirs() }

    override fun create(name: String, mime: String): String {
        var target = File(folder, name)
        var n = 1
        while (target.exists() || part(target).exists()) {
            target = File(folder, "${File(name).nameWithoutExtension} (${n++}).${File(name).extension}".trimEnd('.'))
        }
        part(target).createNewFile()
        return target.path
    }

    override fun open(location: String): FileChannel? =
        part(File(location)).takeIf { it.exists() }?.let { RandomAccessFile(it, "rw").channel }

    override fun finish(location: String): String {
        check(part(File(location)).renameTo(File(location))) { "Could not rename $location" }
        return location
    }

    override fun exists(location: String) = File(location).exists() || part(File(location)).exists()
    override fun delete(location: String) { part(File(location)).delete() }
    override fun freeBytes() = folder.usableSpace
    private fun part(f: File) = File(f.path + ".part")
}

/**
 * Arguments: page, folder for received files, link text, port, then any files to offer.
 * There is no screen to ask, so the number is printed. Commands to type: "decline 1234", "invite x" or "disconnect".
 */
fun main(args: Array<String>) {
    val folder = File(args[1])
    val server = DropServer(
        FolderStorage(folder), File(folder, ".state"), "Laptop test", File(args[0]).readBytes(),
    )
    // "@list.txt" stands for the files named in it, one to a line. A command can only be so long.
    val offers = args.drop(4).flatMap { if (it.startsWith("@")) File(it.drop(1)).readLines() else listOf(it) }
    server.share(offers.mapIndexed { i, path ->
        val f = File(path)
        SharedFile("s$i", f.name, f.length(), "application/octet-stream") { FileInputStream(f) }
    })
    server.start(args[3].toInt())
    server.door.invite(args[2])
    println("PORT ${server.port}")
    Thread {
        generateSequence(::readLine).forEach { line ->
            val (word, value) = (line.trim() + " ").split(' ')
            when (word) {
                "decline" -> server.door.decline(value)
                "invite" -> println("INVITED ${server.door.invite(value)}")
                "disconnect" -> server.disconnect()
                "same" -> value.split(',').let { (a, b, n) ->
                    println("SAME ${Addresses.sameNetwork(InetAddress.getByName(a), InetAddress.getByName(b), n.toInt())}")
                }
            }
        }
    }.apply { isDaemon = true }.start()
    Addresses.list { !it.isVirtual && !it.displayName.contains(Regex("Hyper-V|VirtualBox|Tailscale|TAP")) }
        .forEach { println("Open on the iPhone:  http://${Addresses.host(it)}:${server.port}/${args[2]}/") }

    var visitor: String? = null
    var asked: String? = null
    while (true) {
        Thread.sleep(200)
        server.tidy()
        if (server.lastVisitor != visitor) {
            visitor = server.lastVisitor
            println("REACHED: a device at $visitor connected to this computer.")
        }
        val ask = server.door.asking
        if (ask != null && ask.code != asked) {
            println("ASKING ${ask.code}: ${ask.device ?: "a device"} wants to connect. Type ${ask.code} there.")
        }
        asked = ask?.code
        server.snapshots().filter { it["state"] == "active" }.forEach {
            println("%s  %.0f%%  %.1f MB/s".format(
                it["name"], 100.0 * (it["bytes"] as Long) / (it["size"] as Long).coerceAtLeast(1), it["mbps"]))
        }
    }
}
