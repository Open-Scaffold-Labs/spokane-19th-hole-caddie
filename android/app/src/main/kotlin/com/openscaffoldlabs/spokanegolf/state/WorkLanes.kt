package com.openscaffoldlabs.spokanegolf.state

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The two background lanes the controller runs on. Each lane runs one job at a time. [localThenNet] runs a local change
 * and then a network call as one ordered unit, so a send can never overtake the change it is meant to send.
 */
class WorkLanes(
    private val scope: CoroutineScope,
    private val localLane: CoroutineDispatcher,
    private val netLane: CoroutineDispatcher,
    private val controller: AppController,
) {
    fun local(block: AppController.() -> Unit): Job = scope.launch(localLane) { controller.block() }

    fun net(block: AppController.() -> Unit): Job = scope.launch(netLane) { controller.block() }

    /** Runs [change] on the local lane, and only once it has finished runs [send] on the network lane. */
    fun localThenNet(change: AppController.() -> Unit, send: AppController.() -> Unit): Job = scope.launch {
        withContext(localLane) { controller.change() }
        withContext(netLane) { controller.send() }
    }

    suspend fun <T> ask(block: AppController.() -> T): T = withContext(localLane) { controller.block() }

    suspend fun <T> askNet(block: AppController.() -> T): T = withContext(netLane) { controller.block() }
}
