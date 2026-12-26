package dev.hotspotdrop.core

import java.io.IOException
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress

/**
 * Lets the app on another device find this phone. It asks the whole network, and this answers with the
 * phone's name and link, but only while [answer] gives one: when the phone shows a new link. Whoever uses
 * the link still needs the number from this phone's screen.
 */
class Beacon(private val answer: () -> String?) {
    private var socket: DatagramSocket? = null

    fun start() {
        val s = try {
            DatagramSocket(null).apply {
                reuseAddress = true
                bind(InetSocketAddress(PORT))
            }
        } catch (e: IOException) {
            return   // The link, the code and the address work without this.
        }
        socket = s
        Thread({ listen(s) }, "drop-beacon").apply { isDaemon = true }.start()
    }

    fun stop() {
        socket?.close()
    }

    private fun listen(s: DatagramSocket) {
        val buffer = ByteArray(64)
        while (!s.isClosed) {
            try {
                val question = DatagramPacket(buffer, buffer.size)
                s.receive(question)
                if (String(buffer, 0, question.length, Charsets.US_ASCII) != QUESTION || !near(question.address)) continue
                val reply = answer()?.toByteArray() ?: continue
                s.send(DatagramPacket(reply, reply.size, question.socketAddress))
            } catch (e: IOException) {
                if (!s.isClosed) Thread.sleep(200)
            }
        }
    }

    /** Never answers someone on the internet. */
    private fun near(a: InetAddress) = a.isSiteLocalAddress || a.isLinkLocalAddress || a.isLoopbackAddress

    companion object {
        const val PORT = 45892
        const val QUESTION = "HOTSPOT-DROP? 1"
    }
}
