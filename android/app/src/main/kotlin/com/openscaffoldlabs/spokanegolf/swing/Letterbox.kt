package com.openscaffoldlabs.spokanegolf.swing

/**
 * Fits a video frame inside the square the pose model reads without stretching it: the long side fills the square and
 * the short side is centered with black bars. [toFrameX] and [toFrameY] map a point the model reports (0 to 1 across the
 * square) back to 0 to 1 across the original frame. Pure math, so it is unit tested.
 */
class Letterbox(val frameWidth: Int, val frameHeight: Int) {
    init {
        require(frameWidth > 0 && frameHeight > 0) { "frame size must be positive" }
    }

    private val side: Int = maxOf(frameWidth, frameHeight)
    private val padX: Float = (side - frameWidth) / 2f
    private val padY: Float = (side - frameHeight) / 2f

    /** Where the frame sits inside a [target] by [target] square: left, top, width and height in pixels. */
    fun placement(target: Int): FloatArray {
        val scale = target.toFloat() / side
        return floatArrayOf(padX * scale, padY * scale, frameWidth * scale, frameHeight * scale)
    }

    fun toFrameX(squareX: Float): Float = (squareX * side - padX) / frameWidth

    fun toFrameY(squareY: Float): Float = (squareY * side - padY) / frameHeight
}
