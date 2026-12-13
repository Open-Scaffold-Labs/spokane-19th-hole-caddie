package com.openscaffoldlabs.spokanegolf.ui.layout

/** A vertical fold or hinge, measured in dp from the left edge of the window. */
data class Hinge(val leftDp: Float, val rightDp: Float) {
    val centerDp: Float get() = (leftDp + rightDp) / 2f
}

/**
 * Pure layout math for phones, foldables and tablets. Single pane below [TWO_PANE_MIN_WIDTH_DP]; two panes at or above
 * it, with a [GUTTER_DP] keep-out strip down the middle where no control is placed. With a vertical fold reported the
 * strip follows the fold. No Android types here, so it is unit tested.
 */
object FoldLayoutRules {
    const val TWO_PANE_MIN_WIDTH_DP = 760f
    const val GUTTER_DP = 40f
    const val MIN_TOUCH_TARGET_DP = 48f

    sealed interface Layout {
        val widthDp: Float

        data class SinglePane(override val widthDp: Float) : Layout

        /** Left pane is [0, gutterStartDp]; the keep-out is [gutterStartDp, gutterEndDp]; right pane is [gutterEndDp, widthDp]. */
        data class TwoPane(override val widthDp: Float, val gutterStartDp: Float, val gutterEndDp: Float, val alignedToHinge: Boolean) : Layout {
            val leftWidthDp: Float get() = gutterStartDp
            val gutterWidthDp: Float get() = gutterEndDp - gutterStartDp
            val rightWidthDp: Float get() = widthDp - gutterEndDp
        }
    }

    fun layout(widthDp: Float, hinge: Hinge? = null): Layout {
        if (widthDp < TWO_PANE_MIN_WIDTH_DP) return Layout.SinglePane(widthDp)
        val usable = hinge?.takeIf { it.leftDp >= 0f && it.rightDp <= widthDp && it.rightDp >= it.leftDp }
        if (usable == null) {
            val center = widthDp / 2f
            return Layout.TwoPane(widthDp, center - GUTTER_DP / 2f, center + GUTTER_DP / 2f, alignedToHinge = false)
        }
        // Cover the whole fold, and never be thinner than the standard gutter, centered on the fold.
        val start = minOf(usable.leftDp, usable.centerDp - GUTTER_DP / 2f)
        val end = maxOf(usable.rightDp, usable.centerDp + GUTTER_DP / 2f)
        return Layout.TwoPane(widthDp, start, end, alignedToHinge = true)
    }

    /** True when a control spanning [startDp, endDp] would overlap the keep-out strip of [layout]. */
    fun intrudesOnGutter(layout: Layout, startDp: Float, endDp: Float): Boolean = when (layout) {
        is Layout.SinglePane -> false
        is Layout.TwoPane -> startDp < layout.gutterEndDp && endDp > layout.gutterStartDp
    }
}
