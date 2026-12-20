package edu.sgu.sgu_box

import kotlin.math.abs
import kotlin.math.roundToInt

/** 七列周视图。先按色块分课，再把窄列中的白字展开为黑字，避免 OCR 横跨相邻课程。 */
internal class TimetableGrid(val width: Int, val height: Int, private val pixels: IntArray) {
    data class Card(val day: Int, val start: Int, val end: Int?, val lines: List<IntRange>, val left: Int, val right: Int)

    private fun chroma(x: Int, y: Int): Int {
        val rgb = pixels[y * width + x]
        val r = rgb shr 16 and 255
        val g = rgb shr 8 and 255
        val b = rgb and 255
        return maxOf(r, g, b) - minOf(r, g, b)
    }

    private fun runs(range: IntRange, matches: (Int) -> Boolean): List<IntRange> {
        val result = mutableListOf<IntRange>()
        var first = -1
        for (i in range) {
            if (matches(i)) {
                if (first < 0) first = i
            } else if (first >= 0) {
                result.add(first until i)
                first = -1
            }
        }
        if (first >= 0) result.add(first..range.last)
        return result
    }

    // OCR 容易漏掉孤立的数字。仅在能和已识别的节次对齐时，用等距的深色编号补齐。
    fun sectionCenters(anchors: Map<Int, Int>): Map<Int, Int> {
        if (width < 320 || height < width || anchors.isEmpty()) return anchors
        val centers = runs(width / 3 until height) { y ->
            var count = 0
            for (x in width / 120..width / 14) {
                val rgb = pixels[y * width + x]
                if ((rgb shr 16 and 255) < 70) count++
            }
            count >= 3
        }.filter { it.last - it.first in width / 65..width / 22 }
            .map { (it.first + it.last) / 2 }
        val numbered = centers.take(12).mapIndexed { i, y -> i + 1 to y }.toMap()
        val aligned = anchors.filter { (n, y) -> numbered[n]?.let { abs(it - y) < width / 40 } == true }
        if (aligned.isEmpty() || aligned.size < anchors.size / 2) return anchors
        return anchors + numbered
    }

    // 以左侧节次编号的中心为纵坐标，至少三个标记才能确定网格。
    fun detect(anchors: Map<Int, Int>): List<Card> {
        if (width < 320 || height < width || anchors.size < 3) return emptyList()
        val steps = anchors.mapNotNull { (n, y) -> anchors[n + 1]?.minus(y) }
            .filter { it in width / 15..width / 3 }.sorted()
        if (steps.size < 2) return emptyList()
        val pitch = steps[steps.size / 2]
        val origins = anchors.map { (n, y) -> y - (n - 1) * pitch }.sorted()
        val first = origins[origins.size / 2]
        if (origins.count { abs(it - first) < pitch / 5 } < 3) return emptyList()

        // 时间栏约占 8%，七个等宽的星期列占据其余空间。
        val margin = width / 12
        val column = (width - margin - width / 75) / 7.0
        val result = mutableListOf<Card>()
        for (day in 1..7) {
            val left = margin + ((day - 1) * column + column * 0.08).roundToInt()
            val right = margin + (day * column - column * 0.08).roundToInt()
            val rows = runs(maxOf(0, first - pitch / 2) until minOf(height, first + pitch * 12)) { y ->
                var colored = 0
                for (x in left..right step 3) if (chroma(x, y) > 48) colored++
                colored * 3 > (right - left) * 0.17
            }
            for (row in rows) {
                val span = (row.last - row.first + 1).toDouble() / pitch
                if (span < 0.55) continue
                val start = ((row.first - first).toDouble() / pitch).roundToInt() + 1
                if (start !in 1..12 || abs(row.first - first - (start - 1) * pitch) > pitch * 0.47) continue
                val end = start + span.roundToInt() - 1
                // 下沿被导航栏截断时不能把半截卡片当作完整节次。
                val complete = abs(span - span.roundToInt()) < 0.13 &&
                    row.last < height - 2 && end in start..12
                val lines = runs(row.first + 3..row.last - 3) { y ->
                    var ink = 0
                    for (x in left..right) if (white(x, y)) ink++
                    ink >= 2
                }.fold(mutableListOf<IntRange>()) { acc, line ->
                    if (acc.isNotEmpty() && line.first - acc.last().last < column * 0.04) {
                        acc[acc.lastIndex] = acc.last().first..line.last
                    } else acc.add(line)
                    acc
                }.filter { it.last - it.first in (column * 0.07).toInt()..(column * 0.45).toInt() }
                if (lines.isNotEmpty()) result.add(Card(day, start, end.takeIf { complete }, lines, left, right))
            }
        }
        return result.sortedWith(compareBy({ it.start }, { it.day }))
    }

    private fun white(x: Int, y: Int): Boolean {
        val rgb = pixels[y * width + x]
        return minOf(rgb shr 16 and 255, rgb shr 8 and 255, rgb and 255) > 220
    }

    /** 拼到同一行，保留文字间距，去掉每行末尾的空白。 */
    fun unfold(card: Card, output: IntArray, stride: Int, top: Int, rowHeight: Int) {
        var offset = rowHeight / 3
        for (line in card.lines) {
            val last = (card.right downTo card.left).firstOrNull { x -> line.any { white(x, it) } } ?: continue
            val yOffset = top + (rowHeight - (line.last - line.first)) / 2
            if (yOffset < top || yOffset + line.last - line.first >= top + rowHeight) continue
            for (y in line) {
                for (x in card.left..last) {
                    val dest = offset + x - card.left
                    if (dest < stride && white(x, y)) output[(yOffset + y - line.first) * stride + dest] = -0x1000000
                }
            }
            offset += last - card.left + 2
        }
    }
}
