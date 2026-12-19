package com.openscaffoldlabs.spokanegolf.core.swing

import kotlin.math.*

/** The player works on source seconds. A review can have a playable movie with zero observations. */
class SwingFilm(val capture: SwingCapture, val marks: List<Double>) {
    val times = capture.frames.map { it.timestamp }.filter { it.isFinite() && it >= 0.0 }.distinct()
    val first get() = times.firstOrNull() ?: 0.0
    val last get() = times.lastOrNull() ?: 0.0

    fun window(duration: Double, whole: Boolean): ClosedFloatingPointRange<Double> {
        val end = max(0.05, duration.takeIf { it.isFinite() && it > 0.0 } ?: last)
        if (whole || marks.size != 4 || marks.last() > end) return 0.0..end
        return max(0.0, marks.first() - 0.24)..min(end, marks.last() + 0.38)
    }

    fun step(at: Double, forward: Boolean, range: ClosedFloatingPointRange<Double>): Double {
        val sample = if (forward) times.firstOrNull { it > at + 0.003 } else times.lastOrNull { it < at - 0.003 }
        // Outside the track, nudge the video by 1/30 second instead of jumping across a gap.
        val target = if (sample != null && abs(at-sample) <= 0.24) sample else at + (if (forward) 1 else -1)/30.0
        return target.coerceIn(range.start, range.endInclusive)
    }

    fun phase(at: Double): Int = marks.indexOfLast { it <= at + 0.003 }.coerceAtLeast(0)

    fun pose(at: Double): SwingPoseFrame? {
        if (times.isEmpty() || at < first - 0.002 || at > last + 0.002) return null
        val i = times.binarySearch(at)
        if (i < 0) {
            val b = -i - 1
            if (b in 1 until times.size && times[b] - times[b-1] > 0.24) return null
        }
        return SwingOverlayMath.poseFrame(capture, at.coerceIn(first, last))
    }

    // Align by phase, respecting differences in take-away and follow-through duration.
    fun referenceTime(at: Double, other: SwingFilm): Double? {
        if (marks.size != 4 || other.marks.size != 4) return null
        val i = min(phase(at), 2)
        val f = ((at - marks[i]) / (marks[i+1] - marks[i])).coerceIn(0.0,1.0)
        return other.marks[i] + (other.marks[i+1] - other.marks[i])*f
    }

    /** Track-wide bounds avoid a moving crop. In image coordinates, before leveling. */
    val subject: FilmCrop? by lazy {
        val points = capture.frames.flatMap { it.joints.values }
        if (points.size < 12) null else {
            val left = points.minOf { it.x }
            val right = points.maxOf { it.x }
            val top = points.minOf { it.y }
            val bottom = points.maxOf { it.y }
            FilmCrop((left+right)/2, (top+bottom)/2, max(0.1, right-left), max(0.1,bottom-top))
        }
    }

    companion object {
        val labels = listOf("Address","Top","Return","Finish")
        fun tracked(capture: SwingCapture, report: SwingAnalysisReport?): SwingFilm {
            val marks = if (report == null) emptyList() else SwingKeyframePhase.entries.mapNotNull {
                capture.frames.getOrNull(report.keyframes.index(it))?.timestamp
            }
            val usable = marks.size == 4 && marks.all { it.isFinite() && it >= 0.0 } && marks.zipWithNext().all { it.second > it.first }
            return SwingFilm(capture, if (usable) marks else emptyList())
        }

        /** The artwork supplies its own geometry. It never uses a golfer's report or history. */
        fun illustration(csv: String): SwingFilm {
            val frames = csv.lineSequence().mapNotNull {
                val values = it.split(',').mapNotNull(String::toDoubleOrNull)
                if (values.size != 27 || values.any { v -> !v.isFinite() }) return@mapNotNull null
                SwingPoseFrame(values.first(), SwingJoint.entries.associateWith { j ->
                    NormalizedPoint(values[1+j.ordinal*2],values[2+j.ordinal*2])
                })
            }.toList()
            return SwingFilm(SwingCapture(frames,9.0/16,true), listOf(0.2,67/60.0,1.4,2.25))
        }
    }
}

data class FilmCrop(val x: Double, val y: Double, val width: Double, val height: Double)

/** Rotate and fit the entire source. Use the actual viewport to frame the
 * golfer, including space above and below a landscape film on a tall phone. */
class FilmFraming(viewport: Double, movie: Double, rotation: Double, subject: FilmCrop?) {
    val fit: Double
    val zoom: Double
    val shiftX: Double
    val shiftY: Double
    init {
        val ar = movie.coerceIn(.1,10.0)
        val screen = max(.01,viewport)
        val w = min(1.0,ar/screen)
        val h = min(1.0,screen/ar)
        val a = rotation * PI/180
        val c = cos(a)
        val s = sin(a)
        fit = 1 / maxOf(1.0, w * (abs(c) + abs(s)/ar), h * (abs(c) + abs(s)*ar))
        if (subject == null) {
            zoom = 2.0
            shiftX = 0.0
            shiftY = 0.0
        } else {
            val bw = w * fit * (abs(c)*subject.width + abs(s)*subject.height/ar)
            val bh = h * fit * (abs(c)*subject.height + abs(s)*subject.width*ar)
            zoom = min(.86/bw,.82/bh).coerceIn(1.1,5.0)
            val dx = .5-subject.x
            val dy = .5-subject.y
            shiftX = zoom * fit * w * (dx*c - dy*s/ar)
            shiftY = zoom * fit * h * (dy*c + dx*s*ar)
        }
    }
}
