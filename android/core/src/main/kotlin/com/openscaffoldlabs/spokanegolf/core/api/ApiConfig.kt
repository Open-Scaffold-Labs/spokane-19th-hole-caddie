package com.openscaffoldlabs.spokanegolf.core.api

import java.net.URI

/** The server address setting. Empty means offline / local only: no network call is ever made. */
object ApiBaseUrl {
    const val INVALID_MESSAGE = "Enter a web address that starts with http:// or https://, or leave it empty to stay offline."

    sealed interface Result {
        /** Empty setting: the app stays on this phone. */
        data object Offline : Result
        data class Valid(val url: String) : Result
        data class Invalid(val message: String) : Result
    }

    fun validate(raw: String): Result {
        val text = raw.trim()
        if (text.isEmpty()) return Result.Offline
        val uri = try {
            URI(text)
        } catch (e: java.net.URISyntaxException) {
            return Result.Invalid(INVALID_MESSAGE)
        }
        val scheme = uri.scheme?.lowercase()
        if (scheme != "http" && scheme != "https") return Result.Invalid(INVALID_MESSAGE)
        if (uri.host.isNullOrEmpty() || uri.userInfo != null || uri.query != null || uri.fragment != null) return Result.Invalid(INVALID_MESSAGE)
        return Result.Valid(canonical(text.trimEnd('/')))
    }

    /**
     * Scheme and host are case-insensitive, so they are lower-cased; this is the one spelling used to decide whether two
     * settings point at the same server. Userinfo is already refused, so the authority is only host and port.
     */
    private fun canonical(text: String): String {
        val split = text.indexOf("://") + 3
        val end = text.indexOf('/', split).let { if (it < 0) text.length else it }
        return text.substring(0, split).lowercase() + text.substring(split, end).lowercase() + text.substring(end)
    }

    /** The cleaned base URL, or null when offline or invalid. */
    fun normalized(raw: String): String? = (validate(raw) as? Result.Valid)?.url

    /** The link friends open to join: base address, /join/, and the code. */
    fun joinLink(baseUrl: String, code: String): String? = normalized(baseUrl)?.let { "$it/join/$code" }
}
