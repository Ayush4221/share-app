package dev.hotspotdrop.core

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.net.Socket

/** Addresses another phone on the same Wi-Fi could use to reach this one, best first. */
object Addresses {
    // Wi-Fi, hotspot (swlan/ap/softap) and USB. Leaves out mobile data (rmnet) and VPNs (tun).
    private val LOCAL = Regex("^(wlan|swlan|ap|softap|wifi|p2p|br|eth|rndis|usb|ncm)\\d*.*")

    private val WIFI = Regex("^(wlan|swlan|ap|softap|wifi)\\d*.*")

    /** This phone's address on its own hotspot, or null when that is off. [joined] is its address on another Wi-Fi. */
    fun hotspot(joined: String?): InetAddress? =
        list { WIFI.matches(it.name) }.firstOrNull { it is Inet4Address && it.isSiteLocalAddress && host(it) != joined }

    fun list(accept: (NetworkInterface) -> Boolean = { LOCAL.matches(it.name) }): List<InetAddress> =
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback && accept(it) }
            .flatMap { it.inetAddresses.toList() }
            .filter(::usable)
            .distinctBy { host(it) }
            .sortedBy { if (it is Inet4Address) 0 else 1 }

    private val OUTSIDE = Regex("^(rmnet|ccmni|pdp|wwan|tun|ppp|ipsec|v4-|clat).*")

    /** Whether the other side is on the same network, and didn't come over mobile data or a VPN. */
    fun near(client: Socket): Boolean {
        val other = client.inetAddress ?: return false
        if (other.isLoopbackAddress) return true
        val own = runCatching { NetworkInterface.getByInetAddress(client.localAddress) }.getOrNull()
        if (own != null && OUTSIDE.matches(own.name)) return false
        if (other.isLinkLocalAddress || other.isSiteLocalAddress) return true
        val prefix = own?.interfaceAddresses?.firstOrNull { it.address == client.localAddress }?.networkPrefixLength ?: return false
        return sameNetwork(other, client.localAddress, prefix.toInt())
    }

    fun sameNetwork(a: InetAddress, b: InetAddress, prefix: Int): Boolean {
        val x = a.address
        val y = b.address
        return x.size == y.size && prefix in 1..x.size * 8 &&
            (0 until prefix).all { (x[it / 8].toInt() xor y[it / 8].toInt()) shr (7 - it % 8) and 1 == 0 }
    }

    fun usable(a: InetAddress): Boolean {
        if (a.isLoopbackAddress || a.isLinkLocalAddress || a.isMulticastAddress || a.isAnyLocalAddress) return false
        val b = a.address
        // 192.0.0.0/29 is a placeholder an IPv6-only network gives the phone. Nobody else can reach it.
        val placeholder = a is Inet4Address &&
            b[0] == 192.toByte() && b[1] == 0.toByte() && b[2] == 0.toByte() && b[3] in 0..7
        return !placeholder
    }

    fun host(a: InetAddress): String {
        val text = a.hostAddress!!.substringBefore('%')
        return if (a is Inet6Address) "[$text]" else text
    }
}
