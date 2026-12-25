package dev.hotspotdrop.core

import java.net.Inet4Address
import java.net.Inet6Address
import java.net.InetAddress
import java.net.NetworkInterface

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
