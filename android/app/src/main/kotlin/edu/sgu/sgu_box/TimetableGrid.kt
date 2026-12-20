package edu.sgu.sgu_box

import kotlin.math.abs
import kotlin.math.roundToInt

/** 周视图课表网格检测。支持 7 列深色底白字及动态列数（5/7 列等）浅色/彩色底课程块。 */
internal class TimetableGrid(val width: Int, val height: Int, private val pixels: IntArray) {
    enum class CardStyle { WHITE_ON_COLOR, TINTED_CARD }

    data class DayColumn(val day: Int, val left: Int, val right: Int, val colWidth: Double)

    data class Card(
        val day: Int,
        val start: Int,
        val end: Int?,
        val lines: List<IntRange>,
        val left: Int,
        val right: Int,
        val top: Int = 0,
        val bottom: Int = 0,
        val style: CardStyle = CardStyle.WHITE_ON_COLOR,
    )

    private data class GridGeometry(val first: Int, val pitch: Int)

    private fun rgb(x: Int, y: Int): Int = pixels[y * width + x]

    private fun chroma(color: Int): Int {
        val r = color shr 16 and 255
        val g = color shr 8 and 255
        val b = color and 255
        return maxOf(r, g, b) - minOf(r, g, b)
    }

    private fun chroma(x: Int, y: Int): Int = chroma(rgb(x, y))

    private fun luminance(color: Int): Int {
        val r = color shr 16 and 255
        val g = color shr 8 and 255
        val b = color and 255
        return (r * 299 + g * 587 + b * 114) / 1000
    }

    private fun manhattan(a: Int, b: Int): Int {
        val dr = abs((a shr 16 and 255) - (b shr 16 and 255))
        val dg = abs((a shr 8 and 255) - (b shr 8 and 255))
        val db = abs((a and 255) - (b and 255))
        return dr + dg + db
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
                if ((rgb(x, y) shr 16 and 255) < 70) count++
            }
            count >= 3
        }.filter { it.last - it.first in width / 65..width / 22 }
            .map { (it.first + it.last) / 2 }
        val numbered = centers.take(12).mapIndexed { i, y -> i + 1 to y }.toMap()
        val aligned = anchors.filter { (n, y) -> numbered[n]?.let { abs(it - y) < width / 40 } == true }
        if (aligned.isEmpty() || aligned.size * 2 < anchors.size) return anchors
        // 以已 OCR 验证的锚点优先，仅用等距深色编号补齐缺项。
        return numbered + anchors
    }

    // 以左侧节次编号的中心为纵坐标，至少三个标记才能确定网格。
    fun detect(
        anchors: Map<Int, Int>,
        dayHeaders: Map<Int, Int> = emptyMap(),
        headerBottom: Int = 0,
    ): List<Card> {
        val geo = gridGeometry(anchors) ?: return emptyList()
        val columns = resolveColumns(dayHeaders)
        val whiteCards = detectWhiteTextCards(columns, geo, anchors, headerBottom)
        val tintedCards = detectTintedCards(columns, geo, anchors, headerBottom)
        if (whiteCards.isEmpty()) return tintedCards
        if (tintedCards.isEmpty()) return whiteCards
        val extraTinted = tintedCards.filter { tc ->
            whiteCards.none { wc ->
                wc.day == tc.day && minOf(wc.bottom, tc.bottom) > maxOf(wc.top, tc.top)
            }
        }
        if (extraTinted.isEmpty()) return whiteCards
        // 混排课表（多张高亮白字卡 + 浅色卡）优先不漏卡；若 tintedCards 已覆盖全部白字卡则保持统一样式。
        val coversAllWhite = whiteCards.all { wc ->
            tintedCards.any { tc ->
                wc.day == tc.day && minOf(wc.bottom, tc.bottom) > maxOf(wc.top, tc.top)
            }
        }
        if (coversAllWhite) return tintedCards
        return (whiteCards + extraTinted).sortedWith(compareBy({ it.start }, { it.day }))
    }

    private fun gridGeometry(anchors: Map<Int, Int>): GridGeometry? {
        if (width < 320 || height < width || anchors.size < 3) return null
        val steps = anchors.mapNotNull { (n, y) -> anchors[n + 1]?.minus(y) }
            .filter { it in width / 15..width / 3 }.sorted()
        if (steps.size < 2) return null
        val pitch = steps[steps.size / 2]
        val origins = anchors.map { (n, y) -> y - (n - 1) * pitch }.sorted()
        val first = origins[origins.size / 2]
        if (origins.count { abs(it - first) < pitch / 5 } < 3) return null
        return GridGeometry(first = first, pitch = pitch)
    }

    /** 根据识别到的星期表头推导真实列边界（兼容 5 列/7 列及滚动视图）；异常时回退 7 列均分。 */
    internal fun resolveColumns(dayHeaders: Map<Int, Int>): List<DayColumn> {
        val sorted = dayHeaders.entries
            .filter { it.key in 1..7 && it.value in 1 until width }
            .sortedBy { it.key }
        if (sorted.size >= 2 && sorted.zipWithNext().all { (a, b) -> b.key > a.key && b.value > a.value }) {
            val stepRatios = sorted.zipWithNext()
                .map { (a, b) -> (b.value - a.value).toDouble() / (b.key - a.key) }
                .sorted()
            val medianStep = stepRatios[stepRatios.size / 2]
            if (medianStep in width / 10.0..width / 3.0 &&
                stepRatios.all { abs(it - medianStep) <= medianStep * 0.25 }
            ) {
                val centers = sorted.associate { it.key to it.value.toDouble() }.toMutableMap()
                // 若中间缺失某个表头（例如被胶囊背景遮挡），按线性插值补齐。
                for ((a, b) in sorted.zipWithNext()) {
                    for (d in (a.key + 1) until b.key) {
                        val t = (d - a.key).toDouble() / (b.key - a.key)
                        centers[d] = a.value + (b.value - a.value) * t
                    }
                }
                // 仅当前后邻列完整落入内容区时才补全缺失的首/尾列，避免 5 列误推导出第 6 列。
                val firstDay = sorted.first().key
                var d = firstDay - 1
                var cx = sorted.first().value - medianStep
                while (d >= 1 && cx - medianStep * 0.5 >= width / 14.0) {
                    centers[d] = cx
                    d--
                    cx -= medianStep
                }
                val lastDay = sorted.last().key
                d = lastDay + 1
                cx = sorted.last().value + medianStep
                while (d <= 7 && cx + medianStep * 0.5 <= width - 2.0) {
                    centers[d] = cx
                    d++
                    cx += medianStep
                }
                val inset = (medianStep * 0.05).roundToInt()
                val dynamic = centers.entries.sortedBy { it.key }.mapNotNull { (day, center) ->
                    val left = maxOf(0, (center - medianStep / 2.0).roundToInt() + inset)
                    val right = minOf(width - 1, (center + medianStep / 2.0).roundToInt() - inset)
                    if (right - left >= medianStep * 0.5) DayColumn(day, left, right, medianStep) else null
                }
                if (dynamic.size >= 2) return dynamic
            }
        }
        // 时间栏约占 8%，七个等宽的星期列占据其余空间（保留既有 7 列回退逻辑）。
        val margin = width / 12
        val column = (width - margin - width / 75) / 7.0
        return (1..7).map { day ->
            val left = margin + ((day - 1) * column + column * 0.08).roundToInt()
            val right = margin + (day * column - column * 0.08).roundToInt()
            DayColumn(day, left, right, column)
        }
    }

    private fun scanBounds(geo: GridGeometry, anchors: Map<Int, Int>, headerBottom: Int): IntRange {
        val yStart = maxOf(0, maxOf(headerBottom + 2, geo.first - geo.pitch / 2))
        val maxAnchorEntry = anchors.maxByOrNull { it.key }
        // 若已识别出 ≥ 5 个左侧节次且卡片整体落在末节下方（如底部悬浮导航栏高亮胶囊），截断扫描边界。
        val anchorCap = if (maxAnchorEntry != null && anchors.size >= 5) {
            maxAnchorEntry.value + (geo.pitch * 0.62).roundToInt()
        } else {
            height
        }
        val yEnd = minOf(height, minOf(geo.first + geo.pitch * 12, anchorCap))
        return yStart until yEnd
    }

    private fun detectWhiteTextCards(
        columns: List<DayColumn>,
        geo: GridGeometry,
        anchors: Map<Int, Int>,
        headerBottom: Int,
    ): List<Card> {
        val scan = scanBounds(geo, anchors, headerBottom)
        if (scan.isEmpty()) return emptyList()
        val result = mutableListOf<Card>()
        for (col in columns) {
            if (col.right <= col.left) continue
            val rows = runs(scan) { y ->
                var colored = 0
                for (x in col.left..col.right step 3) if (chroma(x, y) > 48) colored++
                colored * 3 > (col.right - col.left) * 0.17
            }
            for (row in rows) {
                val span = (row.last - row.first + 1).toDouble() / geo.pitch
                if (span < 0.55) continue
                val start = ((row.first - geo.first).toDouble() / geo.pitch).roundToInt() + 1
                if (start !in 1..12 || abs(row.first - geo.first - (start - 1) * geo.pitch) > geo.pitch * 0.47) {
                    continue
                }
                val end = start + span.roundToInt() - 1
                // 下沿被导航栏或扫描边界（含 anchorCap）截断时不能把半截卡片当作完整节次。
                val complete = abs(span - span.roundToInt()) < 0.13 &&
                    row.last < scan.last - 1 && row.last < height - 2 && end in start..12
                val lines = runs(row.first + 3..row.last - 3) { y ->
                    var ink = 0
                    for (x in col.left..col.right) if (white(x, y)) ink++
                    ink >= 2
                }.fold(mutableListOf<IntRange>()) { acc, line ->
                    if (acc.isNotEmpty() && line.first - acc.last().last < col.colWidth * 0.04) {
                        acc[acc.lastIndex] = acc.last().first..line.last
                    } else acc.add(line)
                    acc
                }.filter { it.last - it.first in (col.colWidth * 0.07).toInt()..(col.colWidth * 0.45).toInt() }
                if (lines.isNotEmpty()) {
                    result.add(
                        Card(
                            day = col.day,
                            start = start,
                            end = end.takeIf { complete },
                            lines = lines,
                            left = col.left,
                            right = col.right,
                            top = row.first,
                            bottom = row.last,
                            style = CardStyle.WHITE_ON_COLOR,
                        ),
                    )
                }
            }
        }
        return result.sortedWith(compareBy({ it.start }, { it.day }))
    }

    private fun detectTintedCards(
        columns: List<DayColumn>,
        geo: GridGeometry,
        anchors: Map<Int, Int>,
        headerBottom: Int,
    ): List<Card> {
        val scan = scanBounds(geo, anchors, headerBottom)
        if (scan.isEmpty() || columns.isEmpty()) return emptyList()
        val yStart = scan.first
        val yEnd = scan.last + 1
        val bg = estimateBackgroundRgb(columns, yStart, yEnd)
        val bgLum = luminance(bg)
        val bgChroma = chroma(bg)
        val lightTheme = bgLum >= 140
        val maxGap = maxOf(4, geo.pitch / 28)
        val result = mutableListOf<Card>()

        for (col in columns) {
            if (col.right - col.left < 16) continue
            val sampleStep = 2
            val sampleCount = (col.right - col.left) / sampleStep + 1
            val isDivider = BooleanArray(yEnd - yStart)
            val isFill = BooleanArray(yEnd - yStart)
            for (y in yStart until yEnd) {
                var filled = 0
                var dividerPixels = 0
                var chromaSum = 0
                for (x in col.left..col.right step sampleStep) {
                    val color = rgb(x, y)
                    val c = chroma(color)
                    val lum = luminance(color)
                    val dist = manhattan(color, bg)
                    chromaSum += c
                    if (lightTheme) {
                        // 兼容主流浅灰（#E5E7EB/#D1D5DB）与 JPEG 串色后的中灰分隔线，避免粘连相邻课程块。
                        val isNeutralDivider = c <= 14 && lum < bgLum - 20
                        if (isNeutralDivider) dividerPixels++
                        // 以与背景的色差和色度增量判定填充，兼容微着色浅底（如 #EEF2FF）及 p2 低对比度浅色卡。
                        if (!isNeutralDivider && (dist > 22 || (dist > 8 && c > bgChroma + 5))) filled++
                    } else {
                        // 兼容纯灰（#333333）与主流低饱和蓝灰（如 #1E293B/#334155）分隔线，避免粘连相邻课程块。
                        val isDarkDivider = c <= bgChroma + 18 && lum > bgLum + 10 && dist in 35..160
                        if (isDarkDivider) dividerPixels++
                        if (!isDarkDivider && (dist > 24 || (dist > 10 && c > bgChroma + 8))) filled++
                    }
                }
                val idx = y - yStart
                isDivider[idx] = if (lightTheme) {
                    chromaSum * 1.0 / sampleCount <= 14.0 && dividerPixels * 1.0 / sampleCount >= 0.55
                } else {
                    chromaSum * 1.0 / sampleCount <= bgChroma + 18.0 && dividerPixels * 1.0 / sampleCount >= 0.55
                }
                isFill[idx] = !isDivider[idx] && filled * 1.0 / sampleCount > 0.50
            }

            // 合并同一卡片内因粗黑字造成的极小缺口，但绝不跨越水平网格分隔线。
            val rawRows = runs(yStart until yEnd) { y -> isFill[y - yStart] }
            val merged = mutableListOf<IntRange>()
            for (row in rawRows) {
                val prev = merged.lastOrNull()
                if (prev != null && row.first - prev.last - 1 <= maxGap) {
                    val hasDivider = ((prev.last + 1) until row.first).any { isDivider[it - yStart] }
                    if (!hasDivider) {
                        merged[merged.lastIndex] = prev.first..row.last
                        continue
                    }
                }
                merged.add(row)
            }

            for (row in merged) {
                val span = (row.last - row.first + 1).toDouble() / geo.pitch
                if (span < 0.55) continue
                val start = ((row.first - geo.first).toDouble() / geo.pitch).roundToInt() + 1
                if (start !in 1..12 || abs(row.first - geo.first - (start - 1) * geo.pitch) > geo.pitch * 0.47) {
                    continue
                }
                val end = start + span.roundToInt() - 1
                val complete = abs(span - span.roundToInt()) < 0.15 &&
                    row.last < scan.last - 1 && row.last < height - 2 && end in start..12
                if (!hasCardTextContrast(col.left, col.right, row.first, row.last)) continue
                result.add(
                    Card(
                        day = col.day,
                        start = start,
                        end = end.takeIf { complete },
                        lines = emptyList(),
                        left = col.left,
                        right = col.right,
                        top = row.first,
                        bottom = row.last,
                        style = CardStyle.TINTED_CARD,
                    ),
                )
            }
        }
        return result.sortedWith(compareBy({ it.start }, { it.day }))
    }

    /** 用直方图中位数估算网格背景色（优先采用低色度像素，不足时回退全量样本以兼容蓝灰深色底）。 */
    private fun estimateBackgroundRgb(columns: List<DayColumn>, yStart: Int, yEnd: Int): Int {
        val neutralR = IntArray(256)
        val neutralG = IntArray(256)
        val neutralB = IntArray(256)
        val allR = IntArray(256)
        val allG = IntArray(256)
        val allB = IntArray(256)
        var neutralTotal = 0
        var allTotal = 0
        val xStart = columns.first().left
        val xEnd = columns.last().right
        for (y in yStart until yEnd step 12) {
            for (x in xStart..xEnd step 8) {
                val color = rgb(x, y)
                val r = color shr 16 and 255
                val g = color shr 8 and 255
                val b = color and 255
                allR[r]++
                allG[g]++
                allB[b]++
                allTotal++
                if (chroma(color) <= 10) {
                    neutralR[r]++
                    neutralG[g]++
                    neutralB[b]++
                    neutralTotal++
                }
            }
        }
        if (allTotal == 0) return -1
        val useNeutral = neutralTotal > 0 && neutralTotal * 10 >= allTotal
        val histR = if (useNeutral) neutralR else allR
        val histG = if (useNeutral) neutralG else allG
        val histB = if (useNeutral) neutralB else allB
        val total = if (useNeutral) neutralTotal else allTotal
        fun median(hist: IntArray): Int {
            val half = total / 2
            var acc = 0
            for (i in 0..255) {
                acc += hist[i]
                if (acc > half) return i
            }
            return 255
        }
        return (0xFF shl 24) or (median(histR) shl 16) or (median(histG) shl 8) or median(histB)
    }

    /** 估算单个卡片的底色（用于裁剪留白填充，避免人为制造高对比黑边干扰 OCR）。 */
    fun estimateCardFillColor(card: Card): Int {
        val histR = IntArray(256)
        val histG = IntArray(256)
        val histB = IntArray(256)
        var total = 0
        val top = maxOf(0, card.top + 3)
        val bottom = minOf(height - 1, card.bottom - 3)
        val left = maxOf(0, card.left + 3)
        val right = minOf(width - 1, card.right - 3)
        for (y in top..bottom step 4) {
            for (x in left..right step 4) {
                val color = rgb(x, y)
                histR[color shr 16 and 255]++
                histG[color shr 8 and 255]++
                histB[color and 255]++
                total++
            }
        }
        if (total == 0) return -1
        fun median(hist: IntArray): Int {
            val half = total / 2
            var acc = 0
            for (i in 0..255) {
                acc += hist[i]
                if (acc > half) return i
            }
            return 255
        }
        return (0xFF shl 24) or (median(histR) shl 16) or (median(histG) shl 8) or median(histB)
    }

    private fun hasCardTextContrast(left: Int, right: Int, top: Int, bottom: Int): Boolean {
        val fill = estimateCardFillColor(Card(1, 1, 1, emptyList(), left, right, top, bottom, CardStyle.TINTED_CARD))
        var inkPixels = 0
        val y0 = minOf(bottom, top + 4)
        val y1 = maxOf(y0, bottom - 4)
        val x0 = minOf(right, left + 4)
        val x1 = maxOf(x0, right - 4)
        for (y in y0..y1 step 2) {
            for (x in x0..x1 step 2) {
                if (manhattan(rgb(x, y), fill) > 65) {
                    inkPixels++
                    if (inkPixels >= 12) return true
                }
            }
        }
        return false
    }

    private fun white(x: Int, y: Int): Boolean {
        val color = rgb(x, y)
        return minOf(color shr 16 and 255, color shr 8 and 255, color and 255) > 220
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
