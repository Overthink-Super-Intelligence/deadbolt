package com.deadbolt.app

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Does the blocking during a block:
 *  - blocked apps are sent to the home screen the moment they open
 *  - browser address bars are read; blocked sites and words are sent back
 *  - typing a blocked word into a search box clears it
 *  - browsers whose address bar can't be read are closed while sites/words are blocked
 *  - Settings screens that mention Deadbolt (App info, Accessibility, Device admin,
 *    uninstall prompts) are closed, so it can't be switched off or removed mid-block
 */
class BlockerService : AccessibilityService() {
    private val handler = Handler(Looper.getMainLooper())
    private var lastAction = 0L
    private val lastCheck = HashMap<String, Long>()
    private var uncheckableBrowsers: Set<String> = emptySet()
    private var protectedPkgs: Set<String> = emptySet()
    private var ticks = 0

    override fun onServiceConnected() {
        BlockStore.init(this)
        refreshPackages()
        handler.post(ticker)
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }

    override fun onInterrupt() {}

    /** Second ticker, so the countdown runs even if Android stops the foreground service. */
    private val ticker = object : Runnable {
        override fun run() {
            BlockStore.tick(this@BlockerService)
            if (BlockStore.current.active) BlockService.start(this@BlockerService)
            if (++ticks % 60 == 0) refreshPackages()
            handler.postDelayed(this, 1000)
        }
    }

    private fun refreshPackages() {
        protectedPkgs = Protection.protectedPackages(this)
        val browsers = packageManager.queryIntentActivities(
            Intent(Intent.ACTION_VIEW, Uri.parse("https://example.com")),
            PackageManager.MATCH_ALL,
        ).map { it.activityInfo.packageName }.toSet()
        uncheckableBrowsers = browsers - BROWSERS.keys - protectedPkgs - packageName
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        val s = BlockStore.current
        if (!s.active) return
        val pkg = event.packageName?.toString() ?: return
        if (pkg == packageName || pkg in protectedPkgs) return
        val now = SystemClock.uptimeMillis()
        if (now - lastAction < 1200) return
        val list = s.blocklist

        // 1. Blocked apps.
        if (pkg in list.apps) {
            block("${appLabel(pkg)} is blocked", home = true)
            return
        }

        // 2. Settings pages that could switch Deadbolt off or uninstall it.
        if (pkg in SETTINGS_PACKAGES) {
            inspectSoon(pkg, now)
            return
        }

        val watchingWeb = list.sites.isNotEmpty() || list.keywords.isNotEmpty()

        // 3. Blocked words typed into a search box, in any app.
        if (event.eventType == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED && list.keywords.isNotEmpty()) {
            val source = event.source
            if (isSearchField(pkg, source)) {
                val reason = list.reasonForText(event.text.joinToString(" "))
                if (reason != null) {
                    source?.let(::clearText)
                    block("Blocked: $reason", home = false)
                    return
                }
            }
        }

        // 4. Browser address bars.
        if (pkg in BROWSERS) {
            if (watchingWeb) inspectSoon(pkg, now)
            return
        }

        // 5. Browsers we can't read: closed outright while sites or words are blocked.
        if (watchingWeb && pkg in uncheckableBrowsers) {
            block("${appLabel(pkg)} can't be checked, so it's closed during blocks", home = true)
        }
    }

    /**
     * Every on-screen window belonging to [pkg], not just the focused one, so a popup
     * (e.g. a browser prompt) can't hide the address bar or a Settings page from us.
     */
    private fun roots(pkg: String): List<AccessibilityNodeInfo> {
        val all = try {
            windows.mapNotNull { it.root }.filter { it.packageName?.toString() == pkg }
        } catch (_: Exception) {
            emptyList()
        }
        return all.ifEmpty { listOfNotNull(rootInActiveWindow) }
    }

    /**
     * Reads a Settings or browser window at most every 250ms per app. Events inside that
     * window aren't dropped: one follow-up check is scheduled for when it ends, so a screen
     * that finishes drawing and then goes quiet still gets checked.
     */
    private fun inspectSoon(pkg: String, now: Long) {
        val last = lastCheck[pkg] ?: 0L
        if (now - last >= 250) {
            lastCheck[pkg] = now
            inspect(pkg)
        } else if (pkg !in pending) {
            pending += pkg
            handler.postDelayed({
                pending -= pkg
                lastCheck[pkg] = SystemClock.uptimeMillis()
                inspect(pkg)
            }, 250 - (now - last) + 20)
        }
    }

    private val pending = HashSet<String>()

    /**
     * Walks the window's tree for [text]. (findAccessibilityNodeInfosByText isn't enough:
     * Compose-built screens, like newer Settings pages, don't answer it.)
     */
    private fun mentions(root: AccessibilityNodeInfo, text: String): Boolean {
        val stack = ArrayDeque<AccessibilityNodeInfo>().apply { add(root) }
        var visited = 0
        while (stack.isNotEmpty() && visited++ < 3000) {
            val n = stack.removeLast()
            if (n.text?.contains(text, ignoreCase = true) == true ||
                n.contentDescription?.contains(text, ignoreCase = true) == true
            ) return true
            for (i in 0 until n.childCount) n.getChild(i)?.let(stack::addLast)
        }
        return false
    }

    private fun inspect(pkg: String) {
        val s = BlockStore.current
        if (!s.active || SystemClock.uptimeMillis() - lastAction < 1200) return
        if (pkg in SETTINGS_PACKAGES) {
            val name = getString(R.string.app_name)
            if (roots(pkg).any { mentions(it, name) }) {
                block("Deadbolt's settings are locked until the block ends", home = true)
            }
            return
        }
        val ids = BROWSERS[pkg] ?: return
        for (root in roots(pkg)) for (id in ids) {
            for (node in root.findAccessibilityNodeInfosByViewId("$pkg:id/$id")) {
                val text = node.text?.toString() ?: continue
                val reason = s.blocklist.reasonForAddress(text) ?: continue
                if (node.isEditable && node.isFocused) clearText(node)
                block("Blocked: $reason", home = false, back = true)
                return
            }
        }
    }

    private fun isSearchField(pkg: String, node: AccessibilityNodeInfo?): Boolean {
        if (pkg in BROWSERS || pkg in SEARCH_APPS) return true
        if (node == null) return false
        val id = node.viewIdResourceName?.lowercase().orEmpty()
        val hint = node.hintText?.toString()?.lowercase().orEmpty()
        return listOf("search", "query", "omnibox", "url").any { it in id } || "search" in hint
    }

    private fun clearText(node: AccessibilityNodeInfo) {
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, "")
        }
        node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun block(reason: String, home: Boolean, back: Boolean = false) {
        lastAction = SystemClock.uptimeMillis()
        if (back) performGlobalAction(GLOBAL_ACTION_BACK)
        if (home) performGlobalAction(GLOBAL_ACTION_HOME)
        // Let the home/back animation finish first, or it lands on top of the block screen.
        handler.postDelayed({ BlockedActivity.show(this, reason) }, if (home || back) 450L else 0L)
    }

    private fun appLabel(pkg: String) = try {
        packageManager.getApplicationLabel(packageManager.getApplicationInfo(pkg, 0)).toString()
    } catch (_: Exception) {
        "This app"
    }

    companion object {
        /** Browsers whose address bar we can read, and the view IDs it goes by. */
        val BROWSERS: Map<String, List<String>> = mapOf(
            "com.android.chrome" to listOf("url_bar"),
            "com.chrome.beta" to listOf("url_bar"),
            "com.chrome.dev" to listOf("url_bar"),
            "com.chrome.canary" to listOf("url_bar"),
            "com.brave.browser" to listOf("url_bar"),
            "com.microsoft.emmx" to listOf("url_bar"),
            "com.vivaldi.browser" to listOf("url_bar"),
            "com.kiwibrowser.browser" to listOf("url_bar"),
            "com.sec.android.app.sbrowser" to listOf("location_bar_edit_text"),
            "org.mozilla.firefox" to listOf("mozac_browser_toolbar_url_view", "url_bar_title"),
            "org.mozilla.firefox_beta" to listOf("mozac_browser_toolbar_url_view", "url_bar_title"),
            "org.mozilla.focus" to listOf("mozac_browser_toolbar_url_view", "display_url"),
            "com.opera.browser" to listOf("url_field"),
            "com.duckduckgo.mobile.android" to listOf("omnibarTextInput"),
        )

        /** Apps where typing usually means searching. */
        val SEARCH_APPS = setOf(
            "com.google.android.googlequicksearchbox", "com.google.android.youtube", "com.android.vending",
            "com.zhiliaoapp.musically", "com.ss.android.ugc.trill", "com.instagram.android", "com.reddit.frontpage",
            "com.twitter.android", "com.pinterest", "com.spotify.music", "com.netflix.mediaclient",
        )

        /** Where Deadbolt could be switched off, force-stopped or uninstalled. */
        val SETTINGS_PACKAGES = setOf(
            "com.android.settings", "com.google.android.packageinstaller", "com.android.packageinstaller",
            "com.google.android.permissioncontroller", "com.android.permissioncontroller",
            "com.samsung.android.lool", "com.samsung.android.sm.devicesecurity", "com.miui.securitycenter",
            "com.coloros.safecenter", "com.oplus.safecenter",
        )
    }
}
