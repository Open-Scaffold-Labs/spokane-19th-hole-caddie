package com.openscaffoldlabs.spokanegolf.data

import com.openscaffoldlabs.spokanegolf.core.api.ApiJson
import com.openscaffoldlabs.spokanegolf.core.api.SafeFile
import com.openscaffoldlabs.spokanegolf.core.api.StoredSession
import com.openscaffoldlabs.spokanegolf.core.api.TokenStore
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import java.io.File

/** One value saved as one JSON file. Writes go to a temporary file first and are then renamed. */
interface ValueStore<T> {
    fun load(): T
    fun save(value: T)
}

class MemoryValueStore<T>(private var value: T) : ValueStore<T> {
    @Synchronized override fun load(): T = value
    @Synchronized override fun save(value: T) { this.value = value }
}

class JsonFileStore<T>(
    private val file: File,
    private val serializer: KSerializer<T>,
    private val default: () -> T,
) : ValueStore<T> {
    /** A file that cannot be decoded is kept as `<name>.corrupt-<millis>` rather than overwritten by the default. */
    @Synchronized
    override fun load(): T {
        if (!file.exists()) return default()
        return try {
            ApiJson.json.decodeFromString(serializer, file.readText())
        } catch (e: java.io.IOException) {
            default()
        } catch (e: Exception) {
            SafeFile.moveAside(file, System.currentTimeMillis())
            default()
        }
    }

    @Synchronized
    override fun save(value: T) = SafeFile.writeAtomically(file, ApiJson.json.encodeToString(serializer, value))
}

@Serializable
private data class BoundRevocation(val token: String, val baseUrl: String)

/**
 * [revocations] is the older format: sign-outs whose server was not recorded. They are kept, but never sent anywhere,
 * because sending a token to a server that did not issue it would disclose it.
 */
@Serializable
private data class TokenFile(
    val session: StoredSession? = null,
    val revocations: List<String> = emptyList(),
    val bound: List<BoundRevocation> = emptyList(),
)

/**
 * The session token in the app's private no-backup folder. Another app cannot read it, and it is not copied to cloud
 * backups. (A hardware-backed keystore is a later step; see the README.)
 */
class FileTokenStore(file: File) : TokenStore {
    private val store = JsonFileStore(file, TokenFile.serializer()) { TokenFile() }
    private var cache: TokenFile = store.load()

    private fun write(next: TokenFile): Boolean = try {
        store.save(next)
        cache = next
        true
    } catch (e: Exception) {
        false
    }

    @Synchronized override fun session(): StoredSession? = cache.session
    @Synchronized override fun save(session: StoredSession) { write(cache.copy(session = session)) }
    @Synchronized override fun clear() { write(cache.copy(session = null)) }
    @Synchronized override fun pendingRevocations(): List<String> = cache.revocations + cache.bound.map { it.token }
    @Synchronized override fun pendingRevocationsFor(baseUrl: String): List<String> = cache.bound.filter { it.baseUrl == baseUrl }.map { it.token }
    @Synchronized override fun addPendingRevocation(token: String, baseUrl: String?): Boolean {
        if (token in pendingRevocations()) return true
        return write(
            if (baseUrl == null) cache.copy(revocations = cache.revocations + token)
            else cache.copy(bound = cache.bound + BoundRevocation(token, baseUrl)),
        )
    }
    @Synchronized override fun removePendingRevocation(token: String) {
        write(cache.copy(revocations = cache.revocations - token, bound = cache.bound.filter { it.token != token }))
    }
}
