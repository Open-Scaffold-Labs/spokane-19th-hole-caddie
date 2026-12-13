package com.openscaffoldlabs.spokanegolf.core.api

import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

data class HttpRequest(val method: String, val url: String, val headers: Map<String, String>, val body: ByteArray?)

data class HttpResponse(val status: Int, val body: ByteArray)

/**
 * The server could not be reached: no connection, a timeout, a DNS failure. Read as "offline". [beforeSend] is true only
 * when it is certain nothing was written (the connection never opened); otherwise the server may have received it.
 */
class TransportFailure(message: String, cause: Throwable? = null, val beforeSend: Boolean = false) : IOException(message, cause)

/** One round trip. An interface so tests can script the server. */
fun interface HttpTransport {
    @Throws(TransportFailure::class)
    fun send(request: HttpRequest): HttpResponse
}

/** The JDK's own HttpURLConnection. No cache, no cookies, short timeouts. */
class UrlConnectionTransport(
    private val connectTimeoutMillis: Int = 10_000,
    private val readTimeoutMillis: Int = 15_000,
    private val maxResponseBytes: Int = 2_000_000,
) : HttpTransport {
    override fun send(request: HttpRequest): HttpResponse {
        var connection: HttpURLConnection? = null
        try {
            connection = URL(request.url).openConnection() as HttpURLConnection
            connection.requestMethod = request.method
            connection.connectTimeout = connectTimeoutMillis
            connection.readTimeout = readTimeoutMillis
            connection.useCaches = false
            connection.instanceFollowRedirects = false
            for ((name, value) in request.headers) connection.setRequestProperty(name, value)
            if (request.body != null) {
                connection.doOutput = true
                connection.setFixedLengthStreamingMode(request.body.size)
            }
            try {
                connection.connect()
            } catch (e: IOException) {
                throw TransportFailure(e.message ?: "unreachable", e, beforeSend = true)
            }
            if (request.body != null) {
                connection.outputStream.use { it.write(request.body) }
            }
            val status = connection.responseCode
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            val bytes = stream?.use { readLimited(it, maxResponseBytes) } ?: ByteArray(0)
            return HttpResponse(status, bytes)
        } catch (e: TransportFailure) {
            throw e
        } catch (e: IOException) {
            throw TransportFailure(e.message ?: "unreachable", e)
        } finally {
            connection?.disconnect()
        }
    }

    private fun readLimited(stream: java.io.InputStream, limit: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(8192)
        while (true) {
            val n = stream.read(buffer)
            if (n < 0) break
            out.write(buffer, 0, n)
            if (out.size() > limit) throw IOException("response too large")
        }
        return out.toByteArray()
    }
}
