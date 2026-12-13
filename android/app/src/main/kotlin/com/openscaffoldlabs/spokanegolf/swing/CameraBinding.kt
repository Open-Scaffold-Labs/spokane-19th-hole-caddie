package com.openscaffoldlabs.spokanegolf.swing

/**
 * Keeps the camera from being bound after the screen that wanted it is gone. The camera provider arrives on a later
 * callback, so the panel may already have left the screen (Swing Coach closed, or Competition Mode turned on) by then.
 * [onProviderReady] says whether to go on and bind; a provider that arrives after [release] is unbound at once. [release]
 * is safe to call more than once. Generic over the provider so it can be tested without a camera.
 */
internal class CameraBinding<P : Any>(private val unbind: (P) -> Unit) {
    private var released = false
    private var held: P? = null

    val isReleased: Boolean get() = released

    /** True when the caller should bind. False when the panel is already gone; the late provider is unbound here. */
    fun onProviderReady(provider: P): Boolean {
        if (released) {
            unbind(provider)
            return false
        }
        held = provider
        return true
    }

    /** Called when the panel leaves the screen. Unbinds a provider that was already handed over. */
    fun release() {
        released = true
        held?.let(unbind)
        held = null
    }
}
