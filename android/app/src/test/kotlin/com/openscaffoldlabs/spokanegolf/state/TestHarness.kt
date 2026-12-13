package com.openscaffoldlabs.spokanegolf.state

import com.openscaffoldlabs.spokanegolf.core.api.HttpRequest
import com.openscaffoldlabs.spokanegolf.core.api.HttpResponse
import com.openscaffoldlabs.spokanegolf.core.api.HttpTransport
import com.openscaffoldlabs.spokanegolf.core.api.InMemoryOutboxStore
import com.openscaffoldlabs.spokanegolf.core.api.InMemoryTokenStore
import com.openscaffoldlabs.spokanegolf.core.api.SpokaneApiClient
import com.openscaffoldlabs.spokanegolf.core.api.TransportFailure
import com.openscaffoldlabs.spokanegolf.data.LocalOuting
import com.openscaffoldlabs.spokanegolf.data.LocalProfile
import com.openscaffoldlabs.spokanegolf.data.MemoryValueStore
import com.openscaffoldlabs.spokanegolf.data.RoundState
import com.openscaffoldlabs.spokanegolf.data.Settings
import com.openscaffoldlabs.spokanegolf.data.SharedOutingState
import com.openscaffoldlabs.spokanegolf.data.Account
import java.io.File

object Fixtures {
    private val root = File(System.getProperty("repo.root") ?: "../..").canonicalFile
    fun read(name: String): String = File(root, "server/tests/fixtures/$name").readText()
}

/**
 * A fake server: [route] answers each request; null means the network is down. By default that is a connection that
 * never opened ([downBeforeSend]); set it false to model a timeout or lost answer after the request went out.
 */
class FakeServer(var route: (HttpRequest) -> Pair<Int, String>?) : HttpTransport {
    val requests = mutableListOf<HttpRequest>()
    @Volatile var downBeforeSend = true
    override fun send(request: HttpRequest): HttpResponse {
        requests += request
        val reply = route(request) ?: throw TransportFailure("down", beforeSend = downBeforeSend)
        return HttpResponse(reply.first, reply.second.toByteArray())
    }
}

/** A shared-outing store whose saves can be held up by a test, to land one between two steps of the controller. */
class HookedValueStore(private val inner: MemoryValueStore<SharedOutingState?>) : com.openscaffoldlabs.spokanegolf.data.ValueStore<SharedOutingState?> {
    @Volatile var beforeSave: ((SharedOutingState?) -> Unit)? = null
    override fun load(): SharedOutingState? = inner.load()
    override fun save(value: SharedOutingState?) {
        beforeSave?.invoke(value)
        inner.save(value)
    }
}

class Harness(val server: FakeServer = FakeServer { 404 to "{}" }, settings: Settings = Settings()) {
    val tokens = InMemoryTokenStore()
    val outbox = InMemoryOutboxStore()
    val settingsStore = MemoryValueStore(settings)
    val profileStore = MemoryValueStore(LocalProfile())
    val accountStore = MemoryValueStore<Account?>(null)
    val roundStore = MemoryValueStore(RoundState())
    val localStore = MemoryValueStore<LocalOuting?>(null)
    val sharedStore = HookedValueStore(MemoryValueStore<SharedOutingState?>(null))
    val journalStore = MemoryValueStore(com.openscaffoldlabs.spokanegolf.core.journal.ShotJournal())
    var now = 1_000_000L

    fun controller() = AppController(
        AppDependencies(
            settings = settingsStore, profile = profileStore, account = accountStore, round = roundStore,
            local = localStore, shared = sharedStore, tokens = tokens, outbox = outbox,
            clientFor = { base, t -> SpokaneApiClient(base, t, server) },
            clock = { now }, journal = journalStore,
        ),
    )
}

val ok = 200
fun envelope(data: String, code: String? = null) =
    """{"schemaVersion":1${if (code != null) ""","outingCode":"$code"""" else ""},"data":$data}"""
