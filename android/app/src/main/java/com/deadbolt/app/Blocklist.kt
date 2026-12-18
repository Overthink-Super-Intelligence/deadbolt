package com.deadbolt.app

import java.net.URI
import java.net.URLDecoder
import org.json.JSONArray
import org.json.JSONObject

/** What a block covers. Apps are package names; sites are bare domains; keywords are lowercase. */
data class Blocklist(
    val apps: List<String> = emptyList(),
    val sites: List<String> = emptyList(),
    val keywords: List<String> = emptyList(),
) {
    val isEmpty get() = apps.isEmpty() && sites.isEmpty() && keywords.isEmpty()

    /** Union, used when a running block is made stricter. Nothing is ever removed. */
    fun merged(other: Blocklist) = Blocklist(
        (apps + other.apps).distinct(),
        (sites + other.sites).distinct(),
        (keywords + other.keywords).distinct(),
    )

    fun normalized() = Blocklist(
        apps.map { it.trim() }.filter { it.isNotEmpty() }.distinct(),
        sites.mapNotNull { normalizeDomain(it) }.distinct(),
        keywords.map { it.trim().lowercase() }.filter { it.isNotEmpty() }.distinct(),
    )

    /** Why a browser address (as shown in the address bar) should be blocked, or null. */
    fun reasonForAddress(address: String): String? {
        hostOf(address)?.let { host ->
            sites.firstOrNull { host == it || host.endsWith(".$it") }?.let { return "the site $it" }
        }
        return reasonForText(address)
    }

    /**
     * Whole-word match against blocked words, so blocking "cat" doesn't block "education".
     * URL punctuation counts as a space, so "q=how+to+cheat" and "/how-to-cheat" both match
     * "how to cheat"; multi-word phrases also match squashed together ("howtocheat").
     */
    fun reasonForText(text: String): String? {
        if (keywords.isEmpty()) return null
        val hay = " " + normalizeForMatch(text) + " "
        val squashed = hay.replace(" ", "")
        for (word in keywords) {
            val needle = normalizeForMatch(word)
            if (needle.isEmpty()) continue
            if (hay.contains(" $needle ")) return "the word “$word”"
            if (needle.contains(' ') && squashed.contains(needle.replace(" ", ""))) return "the word “$word”"
        }
        return null
    }

    fun toJson(): JSONObject = JSONObject()
        .put("apps", JSONArray(apps))
        .put("sites", JSONArray(sites))
        .put("keywords", JSONArray(keywords))

    companion object {
        private const val PUNCTUATION = "-_+.,/=&?#:;!()[]{}\"'|"
        private val DOMAIN = Regex("^[a-z0-9.-]+$")

        fun fromJson(o: JSONObject?): Blocklist {
            if (o == null) return Blocklist()
            fun list(key: String) = o.optJSONArray(key)?.let { a -> List(a.length()) { a.getString(it) } } ?: emptyList()
            return Blocklist(list("apps"), list("sites"), list("keywords"))
        }

        fun normalizeForMatch(s: String): String {
            val decoded = try {
                URLDecoder.decode(s, "UTF-8") // also turns '+' into a space
            } catch (_: Exception) {
                s.replace('+', ' ')
            }
            return decoded.lowercase()
                .map { if (it in PUNCTUATION) ' ' else it }
                .joinToString("")
                .split(Regex("\\s+"))
                .filter { it.isNotEmpty() }
                .joinToString(" ")
        }

        /** "https://www.YouTube.com/watch?v=1" -> "youtube.com"; junk -> null. */
        fun normalizeDomain(raw: String): String? {
            var s = raw.trim().lowercase()
            val scheme = s.indexOf("://")
            if (scheme >= 0) s = s.substring(scheme + 3)
            s = s.takeWhile { it != '/' && it != '?' && it != '#' }.substringBefore(':')
            s = s.removePrefix("www.").trim('.')
            if (s.isEmpty() || !s.contains('.') || !DOMAIN.matches(s)) return null
            return s
        }

        /** Host from an address-bar string, which often has no scheme ("m.youtube.com/watch"). */
        fun hostOf(address: String): String? {
            val t = address.trim()
            if (t.isEmpty() || t.any { it.isWhitespace() }) return null
            val withScheme = if (t.contains("://")) t else "https://$t"
            val host = try { URI(withScheme).host } catch (_: Exception) { null } ?: return null
            return host.lowercase().takeIf { it.contains('.') }
        }
    }
}
