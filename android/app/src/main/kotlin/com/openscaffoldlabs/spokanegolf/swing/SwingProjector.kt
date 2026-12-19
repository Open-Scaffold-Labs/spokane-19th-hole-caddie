package com.openscaffoldlabs.spokanegolf.swing

import android.content.Context
import android.graphics.BitmapFactory
import android.graphics.SurfaceTexture
import android.media.MediaPlayer
import android.net.Uri
import android.view.Surface
import android.view.TextureView
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.*
import androidx.compose.foundation.layout.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.*
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import com.openscaffoldlabs.spokanegolf.core.swing.*
import kotlinx.coroutines.delay
import kotlin.math.*

internal enum class FilmPage { COACH, LIBRARY, TOOLS, TRIM }
internal enum class Ink { NONE, TRACE, BODY, SETUP }
internal val citron = Color(0xFFDCF875)
internal val ice = Color(0xFF83DBF4)
internal val blackboard = Color(0xFF101816)
internal data class Guide(val from: Offset, val to: Offset)

/** One clock, one surface and one transform for the picture and its ink. */
internal class Projector(val film: SwingFilm, val example: Boolean, val uri: String?, resume: Double?) {
    val player = MediaPlayer()
    var sourceSet = false
    var ready by mutableStateOf(false)
    var decoded by mutableStateOf(false)
    var problem by mutableStateOf<String?>(null)
    var duration by mutableDoubleStateOf(if (example) 2.6 else film.last)
    var aspect by mutableDoubleStateOf(film.capture.aspectRatio)
    var at by mutableDoubleStateOf(resume ?: if (example) 67/60.0 else film.marks.firstOrNull() ?: film.first)
    var whole by mutableStateOf(false)
    val bounds get() = film.window(duration, whole)
    var rate by mutableFloatStateOf(0.5f)
    var playing by mutableStateOf(false)
    var loop by mutableStateOf(true)
    var hasPlayed = resume != null
    var trimA by mutableDoubleStateOf(0.0)
    var trimB by mutableStateOf<Double?>(null)
    var controls by mutableStateOf(true)
    var page by mutableStateOf<FilmPage?>(null)
    var ink by mutableStateOf(Ink.NONE)
    var leveled by mutableStateOf(true)
    var drawing by mutableStateOf(false)
    var guide by mutableStateOf<Guide?>(null)
    var framing: FilmFraming? = null
    var zoom by mutableFloatStateOf(1f)
    var pan by mutableStateOf(Offset.Zero)
    var retired = false
    val noMovie get() = (!example && uri == null) || problem != null
    val available get() = ready || (noMovie && film.times.isNotEmpty())

    fun stop() {
        if (ready && playing) runCatching { player.pause() }
        playing = false
    }
    fun show(which: FilmPage?) {
        stop()
        page = which
        controls = true
        if (which == FilmPage.TRIM) whole = true
    }
    fun seek(value: Double, halt: Boolean = true) {
        if (halt) stop()
        hasPlayed = true
        val b = bounds
        at = value.coerceIn(b.start, b.endInclusive)
        if (ready) runCatching { player.seekTo((at*1000).roundToLong(),MediaPlayer.SEEK_CLOSEST) }
    }
    fun play() {
        if (playing) { stop(); return }
        if (!available) return
        if (!hasPlayed || at >= bounds.endInclusive - 0.025 || at < bounds.start) seek(bounds.start)
        hasPlayed = true
        if (ready) {
            runCatching { player.start(); player.playbackParams = player.playbackParams.setSpeed(rate) }
                .onFailure { rate = 1f }
        }
        playing = true
    }
    fun speed() {
        rate = when(rate) { 1f -> 0.25f; 0.25f -> 0.5f; else -> 1f }
        if (ready && playing) runCatching { player.playbackParams = player.playbackParams.setSpeed(rate) }.onFailure { rate = 1f }
    }
    fun reset() { zoom = 1f; pan = Offset.Zero }
    fun transform(scale: Float, shift: Offset) {
        zoom = scale.coerceIn(1f,5f)
        val limit = (zoom-1)/2
        pan = Offset(shift.x.coerceIn(-limit,limit),shift.y.coerceIn(-limit,limit))
    }
    fun closeUp() {
        if (zoom > 1.01f) { reset(); return }
        val f = framing ?: return
        transform(f.zoom.toFloat(),Offset(f.shiftX.toFloat(),f.shiftY.toFloat()))
    }
    fun failure() {
        if (retired) return
        ready = false
        playing = false
        decoded = false
        problem = if (film.times.isEmpty()) "Video unavailable. Open a local file." else "Original unavailable · Showing tracked movement"
    }
    fun attach(context: Context, texture: SurfaceTexture) {
        if (retired || noMovie) return
        runCatching {
            val target = Surface(texture)
            try { player.setSurface(target) } finally { target.release() }
            if (!sourceSet) {
                sourceSet = true
                if (example) context.assets.openFd("swing_preview.mp4").use {
                    player.setDataSource(it.fileDescriptor, it.startOffset, it.length)
                } else player.setDataSource(context, Uri.parse(requireNotNull(uri)))
                player.prepareAsync()
            }
        }.onFailure { failure() }
    }
}

@Composable
internal fun BindFilm(p: Projector) {
    DisposableEffect(p) {
        val player = p.player
        player.setOnPreparedListener {
            if (!p.retired) {
                p.duration = max(0.05,it.duration/1000.0)
                if (p.film.times.isEmpty() && it.videoHeight > 0) p.aspect = it.videoWidth.toDouble()/it.videoHeight
                it.setVolume(0f,0f)
                p.ready = true
                val initial = p.hasPlayed
                p.seek(p.at)
                p.hasPlayed = initial
            }
        }
        player.setOnSeekCompleteListener { if (!p.retired) p.decoded = true }
        player.setOnErrorListener { _,_,_ -> p.failure(); true }
        player.setOnCompletionListener {
            if (!p.retired && p.playing) {
                if (p.loop) { p.seek(p.bounds.start,false); it.start() }
                else { p.playing = false; p.at = p.bounds.endInclusive }
            }
        }
        onDispose {
            p.retired = true
            p.ready = false
            player.setOnCompletionListener(null)
            player.setOnErrorListener(null)
            player.setOnPreparedListener(null)
            player.setOnSeekCompleteListener(null)
            player.release()
        }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_PAUSE) { p.stop() }
    LaunchedEffect(p,p.playing) {
        var now = System.nanoTime()
        while (p.playing && !p.retired) {
            delay(16)
            if (!p.playing) break
            val next = System.nanoTime()
            val pos = if (p.ready) p.player.currentPosition / 1000.0 else p.at+(next-now)*1e-9*p.rate
            now = next
            if (pos >= p.bounds.endInclusive - 0.005) {
                if (p.loop) { p.seek(p.bounds.start,false); delay(42) }
                else p.seek(p.bounds.endInclusive)
            } else p.at = pos.coerceAtLeast(0.0)
        }
    }
}

@Composable
internal fun FilmStage(p: Projector, roll: Double, prior: SwingComparisonPath?, modifier: Modifier) {
    val context = LocalContext.current
    val poster = remember(p) { if (p.example) context.assets.open("swing_still.jpg").use { BitmapFactory.decodeStream(it)?.asImageBitmap() } else null }
    fun reveal() {
        if (p.drawing) { p.drawing=false; p.controls=true }
        else if (p.page != null) p.show(null) else p.controls = !p.controls
    }
    BoxWithConstraints(modifier.clipToBounds().background(Color.Black).testTag("film.stage")
        .semantics {
            contentDescription = if (p.example) "Interactive example swing" else "Swing replay"
            onClick("Show or hide controls") { reveal(); true }
        }
        .pointerInput(p) {
            detectTapGestures(onTap = { reveal() }, onDoubleTap = { p.closeUp() })
        }
        .pointerInput(p,p.drawing) {
            if (!p.drawing) detectTransformGestures { _,pan,scale,_ ->
                val dx = pan.x/size.width.coerceAtLeast(1)
                if (p.zoom <= 1.001f && scale == 1f) {
                    if (abs(pan.x) >= abs(pan.y)) p.seek(p.at+dx*(p.bounds.endInclusive-p.bounds.start))
                } else p.transform(p.zoom*scale,p.pan+Offset(dx,pan.y/size.height.coerceAtLeast(1)))
            }
        }, contentAlignment = Alignment.Center) {
        val aspect = p.aspect.coerceIn(0.1,10.0)
        val angle = if (p.leveled) -roll else 0.0
        val projection = remember(p,aspect,angle,maxWidth,maxHeight) {
            FilmFraming(maxWidth.value.toDouble()/max(1f,maxHeight.value),aspect,angle,p.film.subject)
        }
        SideEffect { p.framing = projection }
        val shrink = projection.fit.toFloat()
        val viewport = this
        Box(Modifier.fillMaxSize().graphicsLayer {
            translationX = p.pan.x*size.width
            translationY = p.pan.y*size.height
            scaleX = p.zoom; scaleY = p.zoom
        },contentAlignment=Alignment.Center) {
            val w = min(viewport.maxWidth.value,viewport.maxHeight.value*aspect.toFloat())
            Box(Modifier.width(w.dp).height((w/aspect.toFloat()).dp)
                .graphicsLayer { rotationZ = angle.toFloat(); scaleX = shrink; scaleY = shrink }
                .clipToBounds().testTag("film.picture")) {
                if (!p.noMovie) AndroidView(
                    modifier = Modifier.fillMaxSize(),
                    factory = { ctx -> TextureView(ctx).apply {
                        surfaceTextureListener = object : TextureView.SurfaceTextureListener {
                            override fun onSurfaceTextureAvailable(t: SurfaceTexture,w: Int,h: Int) { p.attach(context,t) }
                            override fun onSurfaceTextureUpdated(t: SurfaceTexture) { if (p.ready) p.decoded = true }
                            override fun onSurfaceTextureSizeChanged(t: SurfaceTexture,w: Int,h: Int) = Unit
                            override fun onSurfaceTextureDestroyed(t: SurfaceTexture): Boolean {
                                if (!p.retired) runCatching { p.player.setSurface(null) }
                                return true
                            }
                        }
                    } })
                val still = p.example && !p.playing && abs(p.at - 67.0/60) < 0.003
                if (poster != null && (still || (!p.decoded && !p.noMovie)))
                    Image(poster,null,Modifier.fillMaxSize(),contentScale=ContentScale.Fit)
                FilmInk(p,prior,still)
            }
        }
    }
}

@Composable
private fun FilmInk(p: Projector, prior: SwingComparisonPath?, poster: Boolean) {
    Canvas(Modifier.fillMaxSize().pointerInput(p,p.drawing) {
        if (p.drawing) {
            fun point(x: Offset) = Offset((x.x/size.width).coerceIn(0f,1f),(x.y/size.height).coerceIn(0f,1f))
            detectDragGestures(onDragStart={ val v=point(it); p.guide=Guide(v,v) },onDragEnd={
                p.drawing=false; p.controls=true
            }) { move,_ -> move.consume(); p.guide?.let { p.guide = it.copy(to=point(move.position)) } }
        }
    }) {
        val width = 2.5.dp.toPx()/sqrt(p.zoom)
        fun NormalizedPoint.loc() = Offset(x.toFloat()*size.width,y.toFloat()*size.height)
        fun mark(a: Offset,b: Offset,c: Color,w: Float = width) {
            drawLine(Color.Black.copy(alpha=.53f),a,b,w*1.8f,StrokeCap.Round)
            drawLine(c,a,b,w,StrokeCap.Round)
        }
        fun body(f: SwingPoseFrame?,c:Color) {
            if (f == null) return
            for ((a,b) in SwingJoint.skeletonBones) {
                val l = f[a] ?: continue
                val r = f[b] ?: continue
                mark(l.loc(),r.loc(),c)
            }
            for (q in f.joints.values) drawCircle(c,width*1.5f,q.loc())
            f.head?.let { drawCircle(c,width*4,it.loc(),style=androidx.compose.ui.graphics.drawscope.Stroke(width)) }
        }
        if ((p.noMovie && !poster) || p.ink == Ink.BODY) body(p.film.pose(p.at),citron)
        if (p.ink == Ink.SETUP) p.film.marks.firstOrNull()?.let { body(p.film.pose(it),ice) }
        if (p.ink == Ink.TRACE || prior != null) {
            if (prior != null) for (line in listOf(prior.backswing,prior.downswing))
                line.zipWithNext { a,b -> mark(a.loc(),b.loc(),ice) }
            val fs = p.film.capture.frames
            for (j in 1 until fs.size) {
                val a=fs[j-1]; val b=fs[j]
                if (a.timestamp < (p.film.marks.firstOrNull() ?: 0.0) || b.timestamp > (p.film.marks.lastOrNull() ?: p.film.last) ||
                    b.timestamp-a.timestamp > 0.24) continue
                val start=a.hands ?: continue
                val end=b.hands ?: continue
                mark(start.loc(),end.loc(),citron.copy(alpha=if (b.timestamp<=p.at) .96f else .32f))
            }
            p.film.pose(p.at)?.hands?.let { drawCircle(Color.White,width*2.7f,it.loc()) }
        }
        p.guide?.let {
            fun pt(o:Offset)=Offset(o.x*size.width,o.y*size.height)
            mark(pt(it.from),pt(it.to),Color.White)
            drawCircle(citron,width*2,pt(it.from)); drawCircle(citron,width*2,pt(it.to))
        }
    }
}
