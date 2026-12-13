package com.openscaffoldlabs.spokanegolf.swing

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.RectF
import org.tensorflow.lite.DataType
import org.tensorflow.lite.Interpreter
import java.io.Closeable
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.channels.FileChannel

/**
 * Finds the 17 body points in one picture with the MoveNet Lightning model that ships inside the app (assets/models).
 * Everything runs on this phone through LiteRT; the model is never downloaded and nothing leaves the device.
 *
 * Output is 17 triples in the model's order (nose, eyes, ears, shoulders, elbows, wrists, hips, knees, ankles), each as
 * x then y across the original frame (0 to 1, y down) and then a confidence from 0 to 1.
 */
class MoveNetPose private constructor(private val interpreter: Interpreter) : Closeable {
    private val inputSide: Int = interpreter.getInputTensor(0).shape()[1]
    private val inputType: DataType = interpreter.getInputTensor(0).dataType()
    private val pixels = IntArray(inputSide * inputSide)
    private val square = Bitmap.createBitmap(inputSide, inputSide, Bitmap.Config.ARGB_8888)
    private val canvas = Canvas(square)
    private val output = Array(1) { Array(1) { Array(POINTS) { FloatArray(3) } } }

    /** Returns [POINTS] * 3 floats (x, y, confidence per point), or null if the model could not run. */
    @Synchronized
    fun estimate(frame: Bitmap): FloatArray? {
        val box = Letterbox(frame.width, frame.height)
        val place = box.placement(inputSide)
        canvas.drawColor(Color.BLACK)
        canvas.drawBitmap(frame, null, RectF(place[0], place[1], place[0] + place[2], place[1] + place[3]), null)
        square.getPixels(pixels, 0, inputSide, 0, 0, inputSide, inputSide)
        val input = when (inputType) {
            DataType.FLOAT32 -> floatInput()
            DataType.INT32 -> intInput()
            else -> byteInput()
        }
        try {
            interpreter.run(input, output)
        } catch (_: RuntimeException) {
            return null
        }
        val out = FloatArray(POINTS * 3)
        for (i in 0 until POINTS) {
            val p = output[0][0][i]
            out[i * 3] = box.toFrameX(p[1])
            out[i * 3 + 1] = box.toFrameY(p[0])
            out[i * 3 + 2] = p[2]
        }
        return out
    }

    private fun byteInput(): ByteBuffer {
        val buffer = ByteBuffer.allocateDirect(pixels.size * 3).order(ByteOrder.nativeOrder())
        for (p in pixels) {
            buffer.put(((p shr 16) and 0xFF).toByte()).put(((p shr 8) and 0xFF).toByte()).put((p and 0xFF).toByte())
        }
        buffer.rewind()
        return buffer
    }

    private fun intInput(): ByteBuffer {
        val buffer = ByteBuffer.allocateDirect(pixels.size * 3 * 4).order(ByteOrder.nativeOrder())
        for (p in pixels) buffer.putInt((p shr 16) and 0xFF).putInt((p shr 8) and 0xFF).putInt(p and 0xFF)
        buffer.rewind()
        return buffer
    }

    private fun floatInput(): ByteBuffer {
        val buffer = ByteBuffer.allocateDirect(pixels.size * 3 * 4).order(ByteOrder.nativeOrder())
        for (p in pixels) buffer.putFloat(((p shr 16) and 0xFF).toFloat()).putFloat(((p shr 8) and 0xFF).toFloat()).putFloat((p and 0xFF).toFloat())
        buffer.rewind()
        return buffer
    }

    override fun close() {
        interpreter.close()
        square.recycle()
    }

    companion object {
        const val POINTS = 17
        const val MODEL_ASSET = "models/movenet_lightning_f16.tflite"

        /** Loads the bundled model. Throws if the file is missing, which would be a packaging error. */
        fun load(context: Context): MoveNetPose {
            val model = context.assets.openFd(MODEL_ASSET).use { fd ->
                FileInputStream(fd.fileDescriptor).channel.use { it.map(FileChannel.MapMode.READ_ONLY, fd.startOffset, fd.declaredLength) }
            }
            val options = Interpreter.Options().setNumThreads(2)
            return MoveNetPose(Interpreter(model, options))
        }
    }
}
