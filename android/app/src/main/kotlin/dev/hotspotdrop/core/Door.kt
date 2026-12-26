package dev.hotspotdrop.core

import java.security.MessageDigest
import java.security.SecureRandom

/**
 * Decides who may talk to this phone. Nobody can, until all of this has happened:
 *  1. The phone shows a new link ([invite]). Each link is used for one connection at most.
 *  2. The person on the other device opens it and taps Connect ([ask]).
 *  3. The phone shows a number, and that person types it on the other device ([enter]). The number is
 *     never sent, so only someone who sees the phone's screen knows it. Three wrong tries end the request.
 * The browser then holds a secret cookie, so the link alone is worth nothing. One device can be
 * connected at a time. Nothing is written to storage, so no connection outlives the app.
 */
class Door(private val clock: () -> Long = { System.nanoTime() / 1_000_000 }) {

    class Ask(val link: String, val secret: String, val code: String, val device: String?, val app: Boolean, val at: Long) {
        /** Wrong numbers typed so far. */
        @Volatile var wrong = 0
    }

    class Guest(val link: String, val secret: String, val device: String?, val app: Boolean, @Volatile var seenAt: Long) {
        /** True while the page says it is in the background. */
        @Volatile var hidden = false
    }

    enum class Pass { UNKNOWN, NEW, WAITING, ALLOWED }

    private val random = SecureRandom()
    private var inviteAt = 0L

    /** The secret part of the link on show, or null when no link is on show. */
    @Volatile var link: String? = null
        private set
    @Volatile var asking: Ask? = null
        private set
    @Volatile var guest: Guest? = null
        private set

    @Synchronized
    fun invite(fixed: String? = null): String {
        val next = fixed ?: text(12)
        asking = null
        link = next
        inviteAt = clock()
        return next
    }

    @Synchronized
    fun closeInvite() {
        link = null
        asking = null
    }

    /** Null when someone else is already asking, or this link is not on show. */
    @Synchronized
    fun ask(usedLink: String, device: String?, app: Boolean = false): Ask? {
        if (link == null || !same(usedLink, link!!) || asking != null) return null
        return Ask(usedLink, text(32), random.nextInt(10_000).toString().padStart(4, '0'), device, app, clock()).also { asking = it }
    }

    /** Lets the asking device in when [typed] is the number on the phone. Returns the tries left, or null. */
    @Synchronized
    fun enter(usedLink: String, cookie: String?, typed: String): Int? {
        if (check(usedLink, cookie) != Pass.WAITING) return 0
        val ask = asking!!
        if (!same(typed, ask.code)) {
            val left = TRIES - ++ask.wrong
            if (left == 0) closeInvite()
            return left
        }
        closeInvite()
        guest = Guest(ask.link, ask.secret, ask.device, ask.app, clock())
        return null
    }

    /** The person with the phone says no to the request with this number. That uses up the link. */
    @Synchronized
    fun decline(code: String) {
        if (asking?.code == code) closeInvite()
    }

    @Synchronized
    fun leave() {
        guest = null
    }

    @Synchronized
    fun check(usedLink: String, cookie: String?): Pass {
        guest?.let {
            if (cookie != null && same(usedLink, it.link) && same(cookie, it.secret)) {
                it.seenAt = clock()
                return Pass.ALLOWED
            }
        }
        val shown = link ?: return Pass.UNKNOWN
        if (!same(usedLink, shown)) return Pass.UNKNOWN
        return if (cookie != null && asking?.let { same(cookie, it.secret) } == true) Pass.WAITING else Pass.NEW
    }

    /** Closes links and requests nobody acted on. Returns true when a silent guest should be sent away. */
    @Synchronized
    fun expire(busy: Boolean): Boolean {
        val now = clock()
        if (asking?.let { now - it.at > ASK_MS } == true) closeInvite()
        if (link != null && asking == null && now - inviteAt > INVITE_MS) closeInvite()
        return guest?.let { !busy && now - it.seenAt > SILENT_MS } == true
    }

    /** Milliseconds since the connected device was last heard from. */
    fun silence(): Long = guest?.let { clock() - it.seenAt } ?: 0

    private fun text(length: Int) = String(CharArray(length) { LETTERS[random.nextInt(LETTERS.length)] })

    /** Takes equally long however much of the text is right. */
    private fun same(a: String, b: String) = MessageDigest.isEqual(a.toByteArray(), b.toByteArray())

    companion object {
        private const val LETTERS = "abcdefghjkmnpqrstuvwxyz23456789"
        const val TRIES = 3
        const val ASK_MS = 2 * 60_000L
        const val INVITE_MS = 5 * 60_000L
        const val SILENT_MS = 10 * 60_000L
    }
}
