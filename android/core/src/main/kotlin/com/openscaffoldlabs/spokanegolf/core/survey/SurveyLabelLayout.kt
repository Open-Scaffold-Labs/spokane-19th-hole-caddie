package com.openscaffoldlabs.spokanegolf.core.survey

/**
 * Places map labels ("GREEN", "BUNKER 2", "150", "+30 ft") so they never overlap each other, never leave the view and
 * never cover a keep-out area (the map's own attribution, a control). Works in screen pixels on any renderer: the
 * satellite map projects its anchors through the map camera, the paper sketch through its own scale.
 *
 * Labels are placed most important first. Each tries a fixed list of spots around its anchor, nearest first, with a
 * short leader line when the label sits off the anchor; a label with no free spot is dropped rather than drawn on top
 * of another, so a crowded hole (a ring of bunkers round the green) stays readable.
 */
object SurveyLabelLayout {
    data class Box(val left: Float, val top: Float, val right: Float, val bottom: Float) {
        val width: Float get() = right - left
        val height: Float get() = bottom - top
        fun intersects(other: Box, gap: Float = 0f): Boolean =
            left < other.right + gap && other.left < right + gap && top < other.bottom + gap && other.top < bottom + gap
        fun inside(width: Float, height: Float): Boolean = left >= 0f && top >= 0f && right <= width && bottom <= height
    }

    /** Lower [priority] is placed first. [id] is the caller's handle; it comes back on the placement. */
    data class Request(val id: String, val anchorX: Float, val anchorY: Float, val width: Float, val height: Float, val priority: Int)

    /** Where a label went. [leader] is true when a line should join the anchor to the box. */
    data class Placement(val id: String, val box: Box, val anchorX: Float, val anchorY: Float, val leader: Boolean)

    /**
     * @param leaderLength how far off the anchor a label sits when it needs a leader line
     * @param gap the clear space kept between two labels
     */
    fun place(
        requests: List<Request>,
        viewWidth: Float,
        viewHeight: Float,
        keepOut: List<Box> = emptyList(),
        leaderLength: Float = 14f,
        gap: Float = 2f,
    ): List<Placement> {
        val placed = mutableListOf<Placement>()
        for (request in requests.sortedWith(compareBy<Request> { it.priority }.thenBy { it.id })) {
            if (request.anchorX.isNaN() || request.anchorY.isNaN()) continue
            val spot = candidates(request, leaderLength).firstOrNull { (box, _) ->
                box.inside(viewWidth, viewHeight) &&
                    keepOut.none { it.intersects(box) } &&
                    placed.none { it.box.intersects(box, gap) }
            } ?: continue
            placed += Placement(request.id, spot.first, request.anchorX, request.anchorY, spot.second)
        }
        return placed
    }

    /** Spots around the anchor, nearest first: above, below, right, left, then the corners, then twice as far out. */
    internal fun candidates(r: Request, leader: Float): List<Pair<Box, Boolean>> {
        val x = r.anchorX
        val y = r.anchorY
        val w = r.width
        val h = r.height
        fun box(left: Float, top: Float) = Box(left, top, left + w, top + h)
        val out = mutableListOf<Pair<Box, Boolean>>()
        for (distance in listOf(leader, leader * 2.5f)) {
            out += box(x - w / 2, y - distance - h) to true // above, centred
            out += box(x - w / 2, y + distance) to true // below, centred
            out += box(x + distance, y - h / 2) to true // right
            out += box(x - distance - w, y - h / 2) to true // left
            out += box(x, y - distance - h) to true // above right
            out += box(x - w, y - distance - h) to true // above left
            out += box(x, y + distance) to true // below right
            out += box(x - w, y + distance) to true // below left
        }
        // Last resort: centred on the anchor itself, with no leader.
        out += box(x - w / 2, y - h / 2) to false
        return out
    }
}
