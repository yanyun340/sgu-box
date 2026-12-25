package edu.sgu.sgu_box

import kotlin.math.abs
import kotlin.math.roundToInt

/** 周视图课表网格检测。支持 7 列深色底白字、动态列数（5/7 列等）浅色/彩色底课程块及白底表格文本回退。 */
internal class TimetableGrid(val width: Int, val height: Int, private val pixels: IntArray) {
    enum class CardStyle { WHITE_ON_COLOR, TINTED_CARD, TEXT_BOX }

    data class DayColumn(val day: Int, val left: Int, val right: Int, val colWidth: Double)

    data class TextBox(val text: String, val left: Int, val top: Int, val right: Int, val bottom: Int) {
        val centerX: Int get() = (left + right) / 2
        val centerY: Int get() = (top + bottom) / 2
        val height: Int get() = maxOf(1, bottom - top)
    }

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
        val text: String = "",
    )

    internal data class GridGeometry(
        val first: Int,
        val pitch: Int,
        val inliers: Map<Int, Int>,
    )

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

    /**
     * 从可能包含噪声（如左上角月份数字 10/11/12）的候选节次中，用单调线性一致性（RANSAC）
     * 筛选出符合等距递增规律的真实节次锚点；支持跳号锚点（如 1, 3, 5, 7）。
     */
    internal fun selectConsistentAnchors(candidates: List<Pair<Int, Int>>): Map<Int, Int> {
        val valid = candidates
            .filter { (n, y) -> n in 1..12 && y in 0 until height }
            .distinct()
        if (valid.isEmpty()) return emptyMap()
        if (valid.map { it.first }.distinct().size < 2) {
            return valid.groupBy { it.first }.mapValues { (_, list) -> list.maxOf { it.second } }
        }
        val minPitch = width / 16.0
        val maxPitch = width / 2.5
        var bestInliers: Map<Int, Int> = emptyMap()
        var bestError = Double.MAX_VALUE
        var bestFirst = Double.NEGATIVE_INFINITY

        for (i in valid.indices) {
            val (n1, y1) = valid[i]
            for (j in valid.indices) {
                val (n2, y2) = valid[j]
                if (n2 <= n1 || y2 <= y1) continue
                val pitch = (y2 - y1).toDouble() / (n2 - n1)
                if (pitch !in minPitch..maxPitch) continue
                val first = y1 - (n1 - 1) * pitch
                if (first < -pitch || first >= height) continue
                val tol = maxOf(8.0, pitch * 0.18)

                val matched = mutableMapOf<Int, Pair<Int, Double>>()
                for ((n, y) in valid) {
                    val err = abs(y - (first + (n - 1) * pitch))
                    if (err <= tol) {
                        val existing = matched[n]
                        if (existing == null || err < existing.second) {
                            matched[n] = y to err
                        }
                    }
                }
                if (matched.size < 2) continue
                val totalErr = matched.values.sumOf { it.second }
                val better = matched.size > bestInliers.size ||
                    (matched.size == bestInliers.size && totalErr < bestError - 1.0) ||
                    (matched.size == bestInliers.size && abs(totalErr - bestError) <= 1.0 && first > bestFirst)
                if (better) {
                    bestInliers = matched.mapValues { it.value.first }
                    bestError = totalErr
                    bestFirst = first
                }
            }
        }
        if (bestInliers.isNotEmpty()) return bestInliers
        return valid.groupBy { it.first }.mapValues { (_, list) -> list.maxOf { it.second } }
    }

    // OCR 容易漏掉孤立的数字。仅在能和已识别的节次对齐时，用等距的高对比编号补齐（同时支持亮色/深色/灰字主题）。
    fun sectionCenters(anchors: Map<Int, Int>): Map<Int, Int> {
        if (width < 320 || height < (width * 65) / 100 || anchors.isEmpty()) return anchors
        val xStart = maxOf(0, width / 120)
        val xEnd = minOf(width - 1, width / 12)
        if (xEnd <= xStart) return anchors
        val yScanStart = maxOf(width / 10, (anchors.values.minOrNull() ?: (width / 3)) - width / 2)
        val bgLum = estimateGutterBackgroundLum(xStart, xEnd, yScanStart, height)
        val centers = runs(yScanStart until height) { y ->
            var count = 0
            for (x in xStart..xEnd) {
                if (abs(luminance(rgb(x, y)) - bgLum) >= 42) count++
            }
            count >= 3
        }.filter { it.last - it.first in width / 65..width / 22 }
            .map { (it.first + it.last) / 2 }
        val numbered = centers.take(12).mapIndexed { i, y -> i + 1 to y }.toMap()
        val aligned = anchors.filter { (n, y) -> numbered[n]?.let { abs(it - y) < width / 40 } == true }
        if (aligned.isEmpty() || aligned.size * 2 < anchors.size) return anchors
        // 以已 OCR 验证的锚点优先，仅用等距编号补齐缺项。
        return numbered + anchors
    }

    private fun estimateGutterBackgroundLum(xStart: Int, xEnd: Int, yStart: Int, yEnd: Int): Int {
        val hist = IntArray(256)
        var total = 0
        for (y in yStart until yEnd step 8) {
            for (x in xStart..xEnd step 2) {
                hist[luminance(rgb(x, y)).coerceIn(0, 255)]++
                total++
            }
        }
        if (total == 0) return 255
        val half = total / 2
        var acc = 0
        for (i in 0..255) {
            acc += hist[i]
            if (acc > half) return i
        }
        return 255
    }

    // 以左侧节次编号的中心为纵坐标，至少三个一致的标记才能确定网格。
    fun detect(
        anchors: Map<Int, Int>,
        dayHeaders: Map<Int, Int> = emptyMap(),
        headerBottom: Int = 0,
        textBoxes: List<TextBox> = emptyList(),
        footerTop: Int = height,
    ): List<Card> {
        val geo = gridGeometry(anchors) ?: return emptyList()
        val columns = resolveColumns(dayHeaders)
        val whiteCards = detectWhiteTextCards(columns, geo, headerBottom, footerTop)
        val tintedCards = detectTintedCards(columns, geo, headerBottom, footerTop)
        val visualCards = when {
            whiteCards.isEmpty() -> tintedCards
            tintedCards.isEmpty() -> whiteCards
            else -> {
                val extraTinted = tintedCards.filter { tc ->
                    whiteCards.none { wc ->
                        wc.day == tc.day && minOf(wc.bottom, tc.bottom) > maxOf(wc.top, tc.top)
                    }
                }
                if (extraTinted.isEmpty()) {
                    whiteCards
                } else {
                    // 仅当白字卡只有 1 张（如浅色课表里的单张高亮当前课）且 tintedCards 已全部覆盖时才统一为浅色卡；
                    // 真正的白字彩卡课表（如 WakeUp）优先保留高速高对比的 WHITE_ON_COLOR 展开路径。
                    val coversAllWhite = whiteCards.all { wc ->
                        tintedCards.any { tc ->
                            wc.day == tc.day && minOf(wc.bottom, tc.bottom) > maxOf(wc.top, tc.top)
                        }
                    }
                    if (whiteCards.size == 1 && coversAllWhite) tintedCards
                    else (whiteCards + extraTinted).sortedWith(compareBy({ it.start }, { it.day }))
                }
            }
        }
        if (visualCards.isNotEmpty() || textBoxes.isEmpty()) return visualCards
        return detectFromTextBoxes(columns, geo, headerBottom, textBoxes, footerTop)
    }

    internal fun gridGeometry(anchors: Map<Int, Int>): GridGeometry? {
        if (width < 320 || height < (width * 65) / 100 || anchors.size < 3) return null
        val inliers = selectConsistentAnchors(anchors.entries.map { it.key to it.value })
        if (inliers.size < 3) return null
        val sorted = inliers.entries.sortedBy { it.key }
        val slopes = sorted.zipWithNext()
            .map { (a, b) -> (b.value - a.value).toDouble() / (b.key - a.key) }
            .filter { it in width / 16.0..width / 2.5 }
            .sorted()
        if (slopes.size < 2) return null
        val pitch = slopes[slopes.size / 2].roundToInt()
        if (pitch !in width / 16..width / 2) return null
        val origins = sorted.map { (n, y) -> y - (n - 1) * pitch }.sorted()
        val first = origins[origins.size / 2]
        if (origins.count { abs(it - first) < maxOf(8, pitch / 5) } < 3) return null
        return GridGeometry(first = first, pitch = pitch, inliers = inliers)
    }

    /** 根据候选卡片上沿自动对齐第 1 节上沿（兼容节次号靠上与垂直居中两种主流排版）。 */
    private fun estimateGridTop1(candidateTops: List<Int>, geo: GridGeometry): Int {
        val baseTop1 = geo.first - (geo.pitch * 0.35).roundToInt()
        if (candidateTops.isEmpty()) return baseTop1
        val maxResidual = (geo.pitch * 0.30).roundToInt()
        val residuals = candidateTops.mapNotNull { top ->
            val k = ((top - baseTop1).toDouble() / geo.pitch).roundToInt()
            val r = top - (baseTop1 + k * geo.pitch)
            r.takeIf { abs(it) <= maxResidual }
        }.sorted()
        if (residuals.isEmpty()) return baseTop1
        val median = residuals[residuals.size / 2]
        val minTop1 = geo.first - (geo.pitch * 0.60).roundToInt()
        val maxTop1 = geo.first - (geo.pitch * 0.05).roundToInt()
        return (baseTop1 + median).coerceIn(minTop1, maxTop1)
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
                val inset = (medianStep * 0.09).roundToInt()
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

    private fun scanBounds(geo: GridGeometry, headerBottom: Int, footerTop: Int = height): IntRange {
        val yStart = maxOf(0, maxOf(headerBottom + 2, geo.first - (geo.pitch * 0.54).roundToInt()))
        val maxAnchorEntry = geo.inliers.maxByOrNull { it.key }
        // 若已识别出 ≥ 5 个一致的左侧节次且卡片整体落在末节下方（如底部悬浮导航栏/广告），截断扫描边界。
        // 末节数字若靠节次格上方（如带上下课时间），该节下沿可达 anchor + 0.74*pitch，留足 0.76*pitch 避免误切末节完整课。
        val anchorCap = if (maxAnchorEntry != null && geo.inliers.size >= 5) {
            maxAnchorEntry.value + (geo.pitch * 0.76).roundToInt()
        } else {
            height
        }
        val safeFooter = if (footerTop in (yStart + 1)..height) footerTop else height
        val yEnd = minOf(height, safeFooter, minOf(geo.first + geo.pitch * 12, anchorCap))
        return yStart until yEnd
    }

    private fun detectWhiteTextCards(
        columns: List<DayColumn>,
        geo: GridGeometry,
        headerBottom: Int,
        footerTop: Int,
    ): List<Card> {
        val scan = scanBounds(geo, headerBottom, footerTop)
        if (scan.isEmpty()) return emptyList()
        val rawCandidates = mutableListOf<Pair<DayColumn, IntRange>>()
        for (col in columns) {
            if (col.right <= col.left) continue
            val rows = runs(scan) { y ->
                var colored = 0
                for (x in col.left..col.right step 3) if (chroma(x, y) > 36) colored++
                colored * 3 > (col.right - col.left) * 0.17
            }
            for (row in rows) {
                val span = (row.last - row.first + 1).toDouble() / geo.pitch
                if (span >= 0.55) rawCandidates.add(col to row)
            }
        }
        if (rawCandidates.isEmpty()) return emptyList()
        val gridTop1 = estimateGridTop1(rawCandidates.map { it.second.first }, geo)
        val result = mutableListOf<Card>()
        for ((col, row) in rawCandidates) {
            val span = (row.last - row.first + 1).toDouble() / geo.pitch
            val start = ((row.first - gridTop1).toDouble() / geo.pitch).roundToInt() + 1
            if (start !in 1..12 || abs(row.first - gridTop1 - (start - 1) * geo.pitch) > geo.pitch * 0.42) {
                continue
            }
            val end = start + span.roundToInt() - 1
            // 下沿被导航栏或扫描边界（含 anchorCap）截断时不能把半截卡片当作完整节次。
            val complete = abs(span - span.roundToInt()) < 0.16 &&
                row.last < scan.last - 1 && row.last < height - 2 && end in start..12
            // 收缩至彩色卡片真实内部边界，避开 WakeUp 等课程卡自带的白色圆角外描边，防止白边污染白字行分割。
            val innerBounds = refineColoredCardHorizontalBounds(col.left, col.right, row.first, row.last)
            val cardLeft = innerBounds.first
            val cardRight = innerBounds.second
            val lines = runs(row.first + 3..row.last - 3) { y ->
                var ink = 0
                for (x in cardLeft..cardRight) if (white(x, y)) ink++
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
                        left = cardLeft,
                        right = cardRight,
                        top = row.first,
                        bottom = row.last,
                        style = CardStyle.WHITE_ON_COLOR,
                    ),
                )
            }
        }
        return result.sortedWith(compareBy({ it.start }, { it.day }))
    }

    private fun detectTintedCards(
        columns: List<DayColumn>,
        geo: GridGeometry,
        headerBottom: Int,
        footerTop: Int,
    ): List<Card> {
        val scan = scanBounds(geo, headerBottom, footerTop)
        if (scan.isEmpty() || columns.isEmpty()) return emptyList()
        val yStart = scan.first
        val yEnd = scan.last + 1
        // 分段估算上/中/下背景色，避免浅色渐变背景（如 WakeUp）在顶部或底部产生误判或拖尾。
        val spanH = maxOf(1, yEnd - yStart)
        val bgTop = estimateBackgroundRgb(columns, yStart, yStart + maxOf(1, spanH / 3))
        val bgMid = estimateBackgroundRgb(columns, yStart + spanH / 3, yStart + maxOf(spanH / 3 + 1, (spanH * 2) / 3))
        val bgBot = estimateBackgroundRgb(columns, yStart + (spanH * 2) / 3, yEnd)
        fun bgForY(y: Int): Int {
            val rel = (y - yStart) * 3 / spanH
            return when {
                rel <= 0 -> bgTop
                rel == 1 -> bgMid
                else -> bgBot
            }
        }
        val bg = bgMid
        val bgLum = luminance(bg)
        val bgChroma = chroma(bg)
        val lightTheme = bgLum >= 140
        val maxGap = maxOf(4, geo.pitch / 28)
        val colMerged = mutableListOf<Pair<DayColumn, IntRange>>()

        for (col in columns) {
            if (col.right - col.left < 16) continue
            val sampleStep = 2
            val sampleCount = (col.right - col.left) / sampleStep + 1
            val isDivider = BooleanArray(yEnd - yStart)
            val isFill = BooleanArray(yEnd - yStart)
            val filledRatios = DoubleArray(yEnd - yStart)
            for (y in yStart until yEnd) {
                val localBg = bgForY(y)
                val localBgLum = luminance(localBg)
                val localBgChroma = chroma(localBg)
                var filled = 0
                var dividerPixels = 0
                var chromaSum = 0
                for (x in col.left..col.right step sampleStep) {
                    val color = rgb(x, y)
                    val c = chroma(color)
                    val lum = luminance(color)
                    val dist = manhattan(color, localBg)
                    chromaSum += c
                    if (lightTheme) {
                        // 兼容主流浅灰（#E5E7EB/#D1D5DB）与 JPEG 串色后的中灰分隔线，避免粘连相邻课程块。
                        val isNeutralDivider = c <= 14 && lum < localBgLum - 20
                        if (isNeutralDivider) dividerPixels++
                        // 以与背景的色差和色度增量判定填充，兼容微着色浅底（如 #EEF2FF）及低对比度浅色卡。
                        if (!isNeutralDivider && (dist > 22 || (dist > 8 && c > localBgChroma + 5))) filled++
                    } else {
                        // 兼容纯灰（#333333）与主流低饱和蓝灰（如 #1E293B/#334155）分隔线，避免粘连相邻课程块。
                        val isDarkDivider = c <= localBgChroma + 18 && lum > localBgLum + 10 && dist in 35..160
                        if (isDarkDivider) dividerPixels++
                        if (!isDarkDivider && (dist > 24 || (dist > 10 && c > localBgChroma + 8))) filled++
                    }
                }
                val idx = y - yStart
                filledRatios[idx] = filled * 1.0 / sampleCount
                isDivider[idx] = if (lightTheme) {
                    chromaSum * 1.0 / sampleCount <= 14.0 && dividerPixels * 1.0 / sampleCount >= 0.55
                } else {
                    chromaSum * 1.0 / sampleCount <= localBgChroma + 18.0 && dividerPixels * 1.0 / sampleCount >= 0.55
                }
                isFill[idx] = !isDivider[idx] && filledRatios[idx] > 0.50
            }

            // 真正的水平网格分隔线只有 1~6px 高度；过厚的连续“分隔线”实为卡片内粗体深色文字，不能误切卡片。
            for (divRun in runs(0 until isDivider.size) { isDivider[it] }) {
                if (divRun.last - divRun.first + 1 > 6) {
                    for (idx in divRun) {
                        isDivider[idx] = false
                        isFill[idx] = true
                    }
                }
            }

            // 合并同一卡片内因粗黑字造成的极小缺口，但绝不跨越水平网格分隔线，也不合并不同底色的相邻课程卡。
            val rawRows = runs(yStart until yEnd) { y -> isFill[y - yStart] }
            val merged = mutableListOf<IntRange>()
            for (row in rawRows) {
                val prev = merged.lastOrNull()
                if (prev != null && row.first - prev.last - 1 <= maxGap) {
                    val hasDivider = ((prev.last + 1) until row.first).any { isDivider[it - yStart] }
                    if (!hasDivider) {
                        val prevColor = estimateBandFillColor(
                            col.left, col.right, maxOf(prev.first, prev.last - 18), prev.last,
                        )
                        val nextColor = estimateBandFillColor(
                            col.left, col.right, row.first, minOf(row.last, row.first + 18),
                        )
                        if (manhattan(prevColor, nextColor) <= 16) {
                            merged[merged.lastIndex] = prev.first..row.last
                            continue
                        }
                    }
                }
                merged.add(row)
            }

            for (row in merged) {
                val span = (row.last - row.first + 1).toDouble() / geo.pitch
                if (span >= 0.55) colMerged.add(col to row)
            }
        }

        if (colMerged.isEmpty()) return emptyList()
        val gridTop1 = estimateGridTop1(colMerged.map { it.second.first }, geo)
        val splitCandidates = colMerged.flatMap { (col, row) ->
            splitTouchingDifferentColorCards(col, row, gridTop1, geo.pitch).map { col to it }
        }

        val result = mutableListOf<Card>()
        for ((col, row) in splitCandidates) {
            val span = (row.last - row.first + 1).toDouble() / geo.pitch
            if (span < 0.55) continue
            val start = ((row.first - gridTop1).toDouble() / geo.pitch).roundToInt() + 1
            if (start !in 1..12 || abs(row.first - gridTop1 - (start - 1) * geo.pitch) > geo.pitch * 0.42) {
                continue
            }
            val end = start + span.roundToInt() - 1
            val complete = abs(span - span.roundToInt()) < 0.16 &&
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
        return result.sortedWith(compareBy({ it.start }, { it.day }))
    }

    /** 若两张异色课程卡 0px 紧贴且无灰线，在节次交界处检测到底色跳变时拆分。 */
    private fun splitTouchingDifferentColorCards(
        col: DayColumn,
        row: IntRange,
        gridTop1: Int,
        pitch: Int,
    ): List<IntRange> {
        if (row.last - row.first + 1 < (pitch * 2.3).roundToInt()) return listOf(row)
        val cuts = mutableListOf<Int>()
        val firstSection = ((row.first - gridTop1).toDouble() / pitch).roundToInt()
        val lastSection = ((row.last - gridTop1).toDouble() / pitch).roundToInt()
        val band = maxOf(10, pitch / 7)
        for (k in (firstSection + 1)..lastSection) {
            val boundary = gridTop1 + k * pitch
            if (boundary - row.first < pitch * 0.6 || row.last - boundary < pitch * 0.6) continue
            val above = estimateBandFillColor(
                col.left, col.right, maxOf(row.first, boundary - band - 4), maxOf(row.first, boundary - 4),
            )
            val below = estimateBandFillColor(
                col.left, col.right, minOf(row.last, boundary + 4), minOf(row.last, boundary + band + 4),
            )
            if (manhattan(above, below) > 24) {
                cuts.add(boundary)
            }
        }
        if (cuts.isEmpty()) return listOf(row)
        val parts = mutableListOf<IntRange>()
        var curStart = row.first
        for (cut in cuts) {
            if (cut - 1 > curStart) parts.add(curStart..(cut - 1))
            curStart = cut
        }
        if (row.last > curStart) parts.add(curStart..row.last)
        return parts
    }

    /**
     * 白底黑字表格（如教务网页版 / Excel 截图）或复杂壁纸导致着色卡片检测为空时，
     * 直接依据 ML Kit 已识别的文本框坐标落位到星期列与节次网格，避免彻底退化为无结构纯文本。
     */
    private fun detectFromTextBoxes(
        columns: List<DayColumn>,
        geo: GridGeometry,
        headerBottom: Int,
        textBoxes: List<TextBox>,
        footerTop: Int,
    ): List<Card> {
        val scan = scanBounds(geo, headerBottom, footerTop)
        if (scan.isEmpty() || columns.isEmpty()) return emptyList()
        val yStart = scan.first
        val yEnd = scan.last + 1
        val bg = estimateBackgroundRgb(columns, yStart, yEnd)
        val bgLum = luminance(bg)
        val lightTheme = bgLum >= 140
        val gridTop1 = geo.first - (geo.pitch * 0.45).roundToInt()

        val inGrid = textBoxes.filter { box ->
            box.text.isNotBlank() && box.centerY in scan &&
                columns.any { col ->
                    box.centerX in (col.left - (col.colWidth * 0.12).roundToInt())..(col.right + (col.colWidth * 0.12).roundToInt())
                }
        }
        if (inGrid.isEmpty()) return emptyList()

        val heights = inGrid.map { it.height }.sorted()
        val medianH = heights[heights.size / 2]
        val clusterGap = maxOf((medianH * 1.45).roundToInt(), (geo.pitch * 0.30).roundToInt())
        val result = mutableListOf<Card>()

        for (col in columns) {
            val colBoxes = inGrid
                .filter { box ->
                    box.centerX in (col.left - (col.colWidth * 0.12).roundToInt())..(col.right + (col.colWidth * 0.12).roundToInt())
                }
                .sortedWith(compareBy({ it.top }, { it.left }))
            if (colBoxes.isEmpty()) continue

            val clusters = mutableListOf<MutableList<TextBox>>()
            for (box in colBoxes) {
                val prevCluster = clusters.lastOrNull()
                if (prevCluster == null) {
                    clusters.add(mutableListOf(box))
                    continue
                }
                val prevBottom = prevCluster.maxOf { it.bottom }
                val gap = box.top - prevBottom
                val splitByBorder = gap > 0 && hasHorizontalBorderBetween(
                    col.left, col.right, prevBottom + 1, box.top - 1, bgLum, lightTheme,
                )
                if (gap > clusterGap || splitByBorder) {
                    clusters.add(mutableListOf(box))
                } else {
                    prevCluster.add(box)
                }
            }

            for (cluster in clusters) {
                val top = cluster.minOf { it.top }
                val bottom = cluster.maxOf { it.bottom }
                val start = ((top - gridTop1).toDouble() / geo.pitch).toInt() + 1
                if (start !in 1..12) continue
                // 向下扫描到最近的水平表格边框，推算精确结束节次；找不到边框时保留 null 由校对界面确认。
                val borderY = findNextHorizontalBorder(
                    col.left, col.right, bottom + 1, minOf(scan.last, top + geo.pitch * 4), bgLum, lightTheme,
                )
                val end = if (borderY != null) {
                    val span = (borderY - (gridTop1 + (start - 1) * geo.pitch)).toDouble() / geo.pitch
                    val rounded = span.roundToInt()
                    if (rounded in 1..4 && abs(span - rounded) < 0.28 && start + rounded - 1 <= 12) {
                        start + rounded - 1
                    } else null
                } else null

                val text = joinTextBoxes(cluster)
                if (text.isBlank()) continue
                result.add(
                    Card(
                        day = col.day,
                        start = start,
                        end = end,
                        lines = emptyList(),
                        left = col.left,
                        right = col.right,
                        top = top,
                        bottom = bottom,
                        style = CardStyle.TEXT_BOX,
                        text = text,
                    ),
                )
            }
        }
        return result.sortedWith(compareBy({ it.start }, { it.day }))
    }

    private fun hasHorizontalBorderBetween(
        left: Int,
        right: Int,
        yFrom: Int,
        yTo: Int,
        bgLum: Int,
        lightTheme: Boolean,
    ): Boolean = findNextHorizontalBorder(left, right, yFrom, yTo, bgLum, lightTheme) != null

    private fun findNextHorizontalBorder(
        left: Int,
        right: Int,
        yFrom: Int,
        yTo: Int,
        bgLum: Int,
        lightTheme: Boolean,
    ): Int? {
        if (yTo < yFrom || right <= left) return null
        val step = 2
        val total = (right - left) / step + 1
        for (y in maxOf(0, yFrom)..minOf(height - 1, yTo)) {
            var borderPx = 0
            for (x in left..right step step) {
                val color = rgb(x, y)
                val lum = luminance(color)
                val c = chroma(color)
                val match = if (lightTheme) c <= 20 && lum < bgLum - 15 else c <= 28 && lum > bgLum + 12
                if (match) borderPx++
            }
            if (borderPx * 1.0 / total >= 0.72) return y
        }
        return null
    }

    private fun joinTextBoxes(boxes: List<TextBox>): String {
        val heights = boxes.map { it.height }.sorted()
        val medianH = if (heights.isNotEmpty()) heights[heights.size / 2] else 16
        val yTol = maxOf(8.0, medianH * 0.6)
        val rows = mutableListOf<MutableList<TextBox>>()
        for (box in boxes.sortedBy { it.centerY }) {
            val target = rows.firstOrNull { row ->
                abs(row.map { it.centerY }.average() - box.centerY) <= yTol
            }
            if (target != null) target.add(box) else rows.add(mutableListOf(box))
        }
        return rows.joinToString("\n") { row ->
            row.sortedBy { it.left }.joinToString("") { it.text }
        }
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

    private fun estimateBandFillColor(left: Int, right: Int, yTop: Int, yBottom: Int): Int {
        val histR = IntArray(256)
        val histG = IntArray(256)
        val histB = IntArray(256)
        var total = 0
        val top = maxOf(0, yTop)
        val bottom = minOf(height - 1, yBottom)
        val l = maxOf(0, left + 3)
        val r = minOf(width - 1, right - 3)
        for (y in top..bottom step 3) {
            for (x in l..r step 4) {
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

    /** 估算单个卡片的底色（用于裁剪留白填充，避免人为制造高对比黑边干扰 OCR）。 */
    fun estimateCardFillColor(card: Card): Int =
        estimateBandFillColor(card.left, card.right, card.top + 3, card.bottom - 3)

    private fun hasCardTextContrast(left: Int, right: Int, top: Int, bottom: Int): Boolean {
        val fill = estimateBandFillColor(left, right, top + 3, bottom - 3)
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

    private fun refineColoredCardHorizontalBounds(
        colLeft: Int,
        colRight: Int,
        top: Int,
        bottom: Int,
    ): Pair<Int, Int> {
        val y0 = minOf(bottom, top + maxOf(6, (bottom - top) / 8))
        val y1 = maxOf(y0, bottom - maxOf(6, (bottom - top) / 8))
        val stepY = maxOf(2, (y1 - y0) / 16)
        val totalRows = (y1 - y0) / stepY + 1
        fun isColoredColumn(x: Int): Boolean {
            var hits = 0
            var y = y0
            while (y <= y1) {
                if (chroma(x, y) > 30) hits++
                y += stepY
            }
            return hits * 2 >= totalRows
        }
        var l = colLeft
        while (l < colRight && !isColoredColumn(l)) l++
        var r = colRight
        while (r > l && !isColoredColumn(r)) r--
        val pad = minOf(3, maxOf(0, (r - l) / 24))
        val innerL = (l + pad).coerceAtMost(colRight)
        val innerR = (r - pad).coerceAtLeast(innerL)
        return if (innerR - innerL >= (colRight - colLeft) / 2) innerL to innerR else colLeft to colRight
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
