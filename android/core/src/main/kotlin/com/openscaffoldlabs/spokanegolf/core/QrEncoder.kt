package com.openscaffoldlabs.spokanegolf.core

class QrTooLongException(val byteCount: Int) :
    IllegalArgumentException("That link is too long to draw as a code ($byteCount bytes; the most is ${QrEncoder.MAX_BYTES}).")

/** A finished code: [modules] is `size` rows of `size` booleans, true meaning a dark module. No quiet zone is included. */
class QrCode(val version: Int, val mask: Int, val modules: Array<BooleanArray>) {
    val size: Int get() = modules.size
    operator fun get(row: Int, col: Int): Boolean = modules[row][col]
}

/**
 * A small QR Code encoder: byte mode, error correction level M, versions 1 to 10, all eight masks scored with the
 * standard four penalty rules. Pure Kotlin, no third-party code, so a join link can be drawn with no network.
 */
object QrEncoder {
    /** Data codewords and block layout for level M, versions 1..10: ec codewords per block, then (blocks, data) groups. */
    private class BlockSpec(val ecPerBlock: Int, val groups: List<Pair<Int, Int>>) {
        val dataCodewords: Int get() = groups.sumOf { it.first * it.second }
    }

    private val SPECS = listOf(
        BlockSpec(10, listOf(1 to 16)),
        BlockSpec(16, listOf(1 to 28)),
        BlockSpec(26, listOf(1 to 44)),
        BlockSpec(18, listOf(2 to 32)),
        BlockSpec(24, listOf(2 to 43)),
        BlockSpec(16, listOf(4 to 27)),
        BlockSpec(18, listOf(4 to 31)),
        BlockSpec(22, listOf(2 to 38, 2 to 39)),
        BlockSpec(22, listOf(3 to 36, 2 to 37)),
        BlockSpec(26, listOf(4 to 43, 1 to 44)),
    )

    private val ALIGNMENT = listOf(
        emptyList(), listOf(6, 18), listOf(6, 22), listOf(6, 26), listOf(6, 30),
        listOf(6, 34), listOf(6, 22, 38), listOf(6, 24, 42), listOf(6, 26, 46), listOf(6, 28, 50),
    )

    const val MIN_VERSION = 1
    const val MAX_VERSION = 10

    /** Byte capacity per version at level M. */
    fun capacityBytes(version: Int): Int {
        val bits = SPECS[version - 1].dataCodewords * 8 - 4 - lengthBits(version)
        return bits / 8
    }

    val MAX_BYTES: Int get() = capacityBytes(MAX_VERSION)

    private fun lengthBits(version: Int) = if (version <= 9) 8 else 16

    fun encode(text: String, forceVersion: Int? = null, forceMask: Int? = null): QrCode =
        encode(text.toByteArray(Charsets.UTF_8), forceVersion, forceMask)

    fun encode(data: ByteArray, forceVersion: Int? = null, forceMask: Int? = null): QrCode {
        val version = forceVersion ?: (MIN_VERSION..MAX_VERSION).firstOrNull { capacityBytes(it) >= data.size }
            ?: throw QrTooLongException(data.size)
        require(version in MIN_VERSION..MAX_VERSION) { "version must be 1 to 10" }
        if (data.size > capacityBytes(version)) throw QrTooLongException(data.size)
        require(forceMask == null || forceMask in 0..7) { "mask must be 0 to 7" }

        val codewords = interleave(version, dataCodewords(version, data))
        val candidates = if (forceMask != null) listOf(forceMask) else (0..7).toList()
        var best: Pair<Int, Array<BooleanArray>>? = null
        var bestScore = Int.MAX_VALUE
        for (mask in candidates) {
            val modules = build(version, mask, codewords)
            val score = if (forceMask != null) 0 else penalty(modules)
            if (score < bestScore) {
                bestScore = score
                best = mask to modules
            }
        }
        val (mask, modules) = best!!
        return QrCode(version, mask, modules)
    }

    // ---- Data and error correction ---------------------------------------------------------------------------------

    private fun dataCodewords(version: Int, data: ByteArray): IntArray {
        val total = SPECS[version - 1].dataCodewords
        val bits = ArrayList<Boolean>(total * 8)
        fun put(value: Int, count: Int) {
            for (i in count - 1 downTo 0) bits += ((value shr i) and 1) == 1
        }
        put(0b0100, 4)
        put(data.size, lengthBits(version))
        for (b in data) put(b.toInt() and 0xFF, 8)
        val limit = total * 8
        var term = 0
        while (term < 4 && bits.size < limit) {
            bits += false
            term += 1
        }
        while (bits.size % 8 != 0) bits += false
        val out = IntArray(total)
        var filled = 0
        for (i in 0 until bits.size / 8) {
            var v = 0
            for (j in 0 until 8) v = (v shl 1) or (if (bits[i * 8 + j]) 1 else 0)
            out[filled++] = v
        }
        var pad = 0xEC
        while (filled < total) {
            out[filled++] = pad
            pad = if (pad == 0xEC) 0x11 else 0xEC
        }
        return out
    }

    private val EXP = IntArray(512)
    private val LOG = IntArray(256)

    init {
        var x = 1
        for (i in 0 until 255) {
            EXP[i] = x
            LOG[x] = i
            x = x shl 1
            if (x >= 256) x = x xor 0x11D
        }
        for (i in 255 until 512) EXP[i] = EXP[i - 255]
    }

    private fun gfMul(a: Int, b: Int): Int = if (a == 0 || b == 0) 0 else EXP[LOG[a] + LOG[b]]

    private fun generator(degree: Int): IntArray {
        var poly = intArrayOf(1)
        for (i in 0 until degree) {
            val next = IntArray(poly.size + 1)
            for (j in poly.indices) {
                next[j] = next[j] xor poly[j]
                next[j + 1] = next[j + 1] xor gfMul(poly[j], EXP[i])
            }
            poly = next
        }
        return poly
    }

    private fun remainder(data: IntArray, ecCount: Int): IntArray {
        val gen = generator(ecCount)
        val work = IntArray(data.size + ecCount)
        data.copyInto(work)
        for (i in data.indices) {
            val coef = work[i]
            if (coef != 0) for (j in gen.indices) work[i + j] = work[i + j] xor gfMul(gen[j], coef)
        }
        return work.copyOfRange(data.size, work.size)
    }

    private fun interleave(version: Int, data: IntArray): IntArray {
        val spec = SPECS[version - 1]
        val dataBlocks = mutableListOf<IntArray>()
        var offset = 0
        for ((count, size) in spec.groups) {
            repeat(count) {
                dataBlocks += data.copyOfRange(offset, offset + size)
                offset += size
            }
        }
        val ecBlocks = dataBlocks.map { remainder(it, spec.ecPerBlock) }
        val out = ArrayList<Int>()
        val longest = dataBlocks.maxOf { it.size }
        for (i in 0 until longest) for (block in dataBlocks) if (i < block.size) out += block[i]
        for (i in 0 until spec.ecPerBlock) for (block in ecBlocks) out += block[i]
        return out.toIntArray()
    }

    // ---- Matrix ----------------------------------------------------------------------------------------------------

    private fun build(version: Int, mask: Int, codewords: IntArray): Array<BooleanArray> {
        val size = 17 + 4 * version
        val dark = Array(size) { BooleanArray(size) }
        val fixed = Array(size) { BooleanArray(size) }
        fun set(r: Int, c: Int, value: Boolean) {
            dark[r][c] = value
            fixed[r][c] = true
        }

        for ((r0, c0) in listOf(0 to 0, 0 to size - 7, size - 7 to 0)) {
            for (r in -1..7) for (c in -1..7) {
                val rr = r0 + r
                val cc = c0 + c
                if (rr !in 0 until size || cc !in 0 until size) continue
                val on = (r in 0..6 && (c == 0 || c == 6)) || (c in 0..6 && (r == 0 || r == 6)) || (r in 2..4 && c in 2..4)
                set(rr, cc, on)
            }
        }
        val centers = ALIGNMENT[version - 1]
        for (r in centers) for (c in centers) {
            if (fixed[r][c]) continue
            for (dr in -2..2) for (dc in -2..2) {
                set(r + dr, c + dc, maxOf(Math.abs(dr), Math.abs(dc)) != 1)
            }
        }
        for (i in 8 until size - 8) {
            if (!fixed[6][i]) set(6, i, i % 2 == 0)
            if (!fixed[i][6]) set(i, 6, i % 2 == 0)
        }
        // Format information areas and the always-dark module.
        for (i in 0 until 15) {
            val bit = true
            val (r1, c1) = when {
                i < 6 -> i to 8
                i < 8 -> (i + 1) to 8
                else -> (size - 15 + i) to 8
            }
            val (r2, c2) = when {
                i < 8 -> 8 to (size - i - 1)
                i < 9 -> 8 to (15 - i - 1 + 1)
                else -> 8 to (15 - i - 1)
            }
            set(r1, c1, bit)
            set(r2, c2, bit)
        }
        set(size - 8, 8, true)
        if (version >= 7) {
            for (i in 0 until 18) {
                set(i / 3, i % 3 + size - 11, false)
                set(i % 3 + size - 11, i / 3, false)
            }
        }

        // Data, zigzag from the bottom right.
        var inc = -1
        var row = size - 1
        var bitIndex = 7
        var byteIndex = 0
        var start = size - 1
        while (start > 0) {
            // The vertical timing column (6) is skipped: the pair that would straddle it shifts one left.
            val col = if (start <= 6) start - 1 else start
            val pair = intArrayOf(col, col - 1)
            while (true) {
                for (c in pair) {
                    if (!fixed[row][c]) {
                        var bit = byteIndex < codewords.size && ((codewords[byteIndex] shr bitIndex) and 1) == 1
                        if (maskApplies(mask, row, c)) bit = !bit
                        dark[row][c] = bit
                        bitIndex -= 1
                        if (bitIndex == -1) {
                            byteIndex += 1
                            bitIndex = 7
                        }
                    }
                }
                row += inc
                if (row < 0 || size <= row) {
                    row -= inc
                    inc = -inc
                    break
                }
            }
            start -= 2
        }

        // Format and version information with real values.
        val format = formatBits(mask)
        for (i in 0 until 15) {
            val bit = ((format shr i) and 1) == 1
            val (r1, c1) = when {
                i < 6 -> i to 8
                i < 8 -> (i + 1) to 8
                else -> (size - 15 + i) to 8
            }
            val (r2, c2) = when {
                i < 8 -> 8 to (size - i - 1)
                i < 9 -> 8 to (15 - i - 1 + 1)
                else -> 8 to (15 - i - 1)
            }
            dark[r1][c1] = bit
            dark[r2][c2] = bit
        }
        dark[size - 8][8] = true
        if (version >= 7) {
            val bits = versionBits(version)
            for (i in 0 until 18) {
                val bit = ((bits shr i) and 1) == 1
                dark[i / 3][i % 3 + size - 11] = bit
                dark[i % 3 + size - 11][i / 3] = bit
            }
        }
        return dark
    }

    internal fun maskApplies(mask: Int, i: Int, j: Int): Boolean = when (mask) {
        0 -> (i + j) % 2 == 0
        1 -> i % 2 == 0
        2 -> j % 3 == 0
        3 -> (i + j) % 3 == 0
        4 -> (i / 2 + j / 3) % 2 == 0
        5 -> (i * j) % 2 + (i * j) % 3 == 0
        6 -> ((i * j) % 2 + (i * j) % 3) % 2 == 0
        7 -> ((i * j) % 3 + (i + j) % 2) % 2 == 0
        else -> throw IllegalArgumentException("mask must be 0 to 7")
    }

    private fun bchDigit(value: Int): Int = 32 - Integer.numberOfLeadingZeros(value)

    /** Level M is the two bits 00, then the mask. */
    internal fun formatBits(mask: Int): Int {
        val g15 = 0b10100110111
        val data = (0b00 shl 3) or mask
        var d = data shl 10
        while (bchDigit(d) - bchDigit(g15) >= 0) d = d xor (g15 shl (bchDigit(d) - bchDigit(g15)))
        return ((data shl 10) or d) xor 0b101010000010010
    }

    internal fun versionBits(version: Int): Int {
        val g18 = 0b1111100100101
        var d = version shl 12
        while (bchDigit(d) - bchDigit(g18) >= 0) d = d xor (g18 shl (bchDigit(d) - bchDigit(g18)))
        return (version shl 12) or d
    }

    // ---- Penalty (the four standard rules) -------------------------------------------------------------------------

    /** Total penalty of a masked matrix: runs, 2x2 blocks, finder-like patterns, and dark/light balance. */
    fun penalty(m: Array<BooleanArray>): Int {
        val n = m.size
        var score = 0
        // Rule 1: five or more same-colored modules in a row or column.
        for (pass in 0..1) {
            for (a in 0 until n) {
                var run = 1
                for (b in 1 until n) {
                    val cur = if (pass == 0) m[a][b] else m[b][a]
                    val prev = if (pass == 0) m[a][b - 1] else m[b - 1][a]
                    if (cur == prev) {
                        run += 1
                    } else {
                        if (run >= 5) score += 3 + (run - 5)
                        run = 1
                    }
                }
                if (run >= 5) score += 3 + (run - 5)
            }
        }
        // Rule 2: 2x2 blocks of one color.
        for (r in 0 until n - 1) for (c in 0 until n - 1) {
            val v = m[r][c]
            if (m[r][c + 1] == v && m[r + 1][c] == v && m[r + 1][c + 1] == v) score += 3
        }
        // Rule 3: 1:1:3:1:1 finder-like pattern with four light modules on one side.
        val a = booleanArrayOf(true, false, true, true, true, false, true, false, false, false, false)
        val b = a.reversedArray()
        for (pass in 0..1) {
            for (x in 0 until n) for (y in 0..n - 11) {
                var matchA = true
                var matchB = true
                for (k in 0 until 11) {
                    val v = if (pass == 0) m[x][y + k] else m[y + k][x]
                    if (v != a[k]) matchA = false
                    if (v != b[k]) matchB = false
                    if (!matchA && !matchB) break
                }
                if (matchA) score += 40
                if (matchB) score += 40
            }
        }
        // Rule 4: balance of dark modules.
        var darkCount = 0
        for (row in m) for (v in row) if (v) darkCount += 1
        val percent = darkCount * 100 / (n * n)
        score += 10 * (Math.abs(percent - 50) / 5)
        return score
    }
}
