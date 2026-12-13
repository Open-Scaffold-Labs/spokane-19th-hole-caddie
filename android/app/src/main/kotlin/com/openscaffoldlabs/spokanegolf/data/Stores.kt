package com.openscaffoldlabs.spokanegolf.data

import com.openscaffoldlabs.spokanegolf.core.api.ApiJson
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
    @Synchronized
    override fun load(): T = try {
        if (file.exists()) ApiJson.json.decodeFromString(serializer, file.readText()) else default()
    } catch (e: Exception) {
        default()
    }

    @Synchronized
    override fun save(value: T) {
        file.parentFile?.mkdirs()
        val temp = File(file.parentFile, file.name + ".tmp")
        temp.writeText(ApiJson.json.encodeToString(serializer, value))
        if (!temp.renameTo(file)) {
            file.delete()
            check(temp.renameTo(file)) { "could not save ${file.name}" }
        }
    }
}

@Serializable
private data class TokenFile(val session: StoredSession? = null, val revocations: List<String> = emptyList())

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
    @Synchronized override fun pendingRevocations(): List<String> = cache.revocations
    @Synchronized override fun addPendingRevocation(token: String): Boolean =
        token in cache.revocations || write(cache.copy(revocations = cache.revocations + token))
    @Synchronized override fun removePendingRevocation(token: String) { write(cache.copy(revocations = cache.revocations - token)) }
}
