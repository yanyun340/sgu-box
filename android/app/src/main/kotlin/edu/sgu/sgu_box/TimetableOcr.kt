package edu.sgu.sgu_box

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.common.MlKitException
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.abs

internal object TimetableOcr {
    private const val TAG = "TimetableOcr"
    private const val FULL_OCR_TIMEOUT_SEC = 15L
    private const val CARD_OCR_TIMEOUT_SEC = 5L
    private const val TOTAL_CARDS_BUDGET_MS = 30_000L

    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }
    private val requestSeq = AtomicLong(0)
    private val sectionRegex = Regex("""^第?0?(\d{1,2})节?$""")
    private val sectionPairRegex = Regex("""^第?0?(\d{1,2})\s*[-~至]\s*0?(\d{1,2})节?$""")
    private val bigSectionRegex = Regex("""^第([一二三四五六])大节$""")
    private val dayHeaderRegex = Regex("""^(?:星期|周)([一二三四五六日天])(?:\d{1,2}[/\-.]?\d{0,2})?$""")
    private val bareDayHeaderRegex = Regex("""^([一二三四五六日天])$""")
    private val headerDateRegex = Regex("""^\d{1,2}(?:[/.\-]\d{1,2})?$""")
    private val englishDayRegex = Regex("""^(mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)(?:\.?|\d{1,2}[/\-.]?\d{0,2})?$""", RegexOption.IGNORE_CASE)
    private val bottomNavLabels = setOf("日程", "课表", "课程表", "学习", "我的", "今日", "首页", "发现", "工具箱", "身份码", "消息")
    private val adFooterLabels = setOf("我要反馈", "关闭广告", "广告")
    private val dayMap = mapOf(
        "一" to 1,
        "二" to 2,
        "三" to 3,
        "四" to 4,
        "五" to 5,
        "六" to 6,
        "日" to 7,
        "天" to 7,
    )
    private val bigSectionMap = mapOf(
        "一" to 1,
        "二" to 3,
        "三" to 5,
        "四" to 7,
        "五" to 9,
        "六" to 11,
    )

    private class RequestCancelledException : RuntimeException()

    private sealed interface Outcome {
        data class Success(val payload: Map<String, Any>) : Outcome
        data class Failure(val code: String, val message: String, val details: String?) : Outcome
    }

    internal fun calculateSampleSize(
        width: Int,
        height: Int,
        maxWidth: Int = 1800,
        maxHeight: Int = 3600,
    ): Int {
        if (width <= 0 || height <= 0) return 1
        var sample = 1
        while (width / sample > maxWidth || height / sample > maxHeight) {
            sample *= 2
        }
        return sample
    }

    internal fun describeEngineError(e: Throwable): String = when (e) {
        is MlKitException -> "识别服务异常（错误码 ${e.errorCode}）"
        is UnsatisfiedLinkError -> "离线识别组件缺失，请重新安装最新版本"
        is SecurityException -> "无权读取所选图片，请重新选择"
        else -> "识别引擎异常，请重试或粘贴文字"
    }

    internal data class HeaderMatch(
        val day: Int,
        val centerX: Int,
        val centerY: Int,
        val bottom: Int,
        val bare: Boolean = false,
    )

    internal data class DetectedHeaders(val dayCenters: Map<Int, Int>, val bottom: Int)

    internal fun parseSectionNumber(raw: String): Int? {
        val text = raw.trim().replace(" ", "")
        if (text.isEmpty()) return null
        sectionRegex.matchEntire(text)?.let { m ->
            val n = m.groupValues[1].toIntOrNull()
            if (n != null && n in 1..12) return n
        }
        sectionPairRegex.matchEntire(text)?.let { m ->
            val a = m.groupValues[1].toIntOrNull()
            val b = m.groupValues[2].toIntOrNull()
            if (a != null && b != null && a in 1..11 && b == a + 1) return a
        }
        bigSectionRegex.matchEntire(text)?.let { m ->
            return bigSectionMap[m.groupValues[1]]
        }
        return null
    }

    internal fun parseDayHeaderToken(raw: String): Pair<Int, Boolean>? {
        val text = raw.trim().replace(" ", "")
        if (text.isEmpty()) return null
        dayHeaderRegex.matchEntire(text)?.let { m ->
            val day = dayMap[m.groupValues[1]] ?: return null
            return day to false
        }
        englishDayRegex.matchEntire(text)?.let { m ->
            val day = when (m.groupValues[1].lowercase().take(3)) {
                "mon" -> 1
                "tue" -> 2
                "wed" -> 3
                "thu" -> 4
                "fri" -> 5
                "sat" -> 6
                "sun" -> 7
                else -> return null
            }
            return day to false
        }
        bareDayHeaderRegex.matchEntire(text)?.let { m ->
            val day = dayMap[m.groupValues[1]] ?: return null
            return day to true
        }
        return null
    }

    internal fun detectFooterTop(boxes: List<TimetableGrid.TextBox>, height: Int, width: Int): Int {
        val minY = (height * 0.65).toInt()
        val yTol = maxOf(14, width / 28)
        val navCandidates = boxes.filter { box ->
            box.top >= minY && box.text.trim().replace(" ", "") in bottomNavLabels
        }
        var footerTop = height
        val rows = mutableListOf<MutableList<TimetableGrid.TextBox>>()
        for (item in navCandidates.sortedBy { it.centerY }) {
            val target = rows.firstOrNull { row ->
                abs(row.map { it.centerY }.average() - item.centerY) <= yTol
            }
            if (target != null) target.add(item) else rows.add(mutableListOf(item))
        }
        rows.filter { row -> row.map { it.text.trim() }.distinct().size >= 2 }
            .minOfOrNull { row -> row.minOf { it.top } }
            ?.let { navTop -> footerTop = minOf(footerTop, maxOf(0, navTop - 10)) }

        boxes.filter { box ->
            box.top >= (height * 0.75).toInt() && box.text.trim().replace(" ", "") in adFooterLabels
        }.minOfOrNull { it.top }?.let { adTop ->
            footerTop = minOf(footerTop, maxOf(0, adTop - 10))
        }
        return footerTop
    }

    /** 从顶部候选文本中挑出最完整、最靠近网格的星期表头行（优先带周/星期前缀，无前缀时支持 WakeUp 裸单字 一..日）。 */
    internal fun pickDayHeaders(matches: List<HeaderMatch>, width: Int): DetectedHeaders {
        if (matches.size < 2) return DetectedHeaders(emptyMap(), 0)
        val explicit = pickRow(matches.filter { !it.bare }, width, minCount = 2)
        if (explicit.dayCenters.size >= 2) return explicit
        return pickRow(matches, width, minCount = 3)
    }

    private fun pickRow(
        matches: List<HeaderMatch>,
        width: Int,
        minCount: Int,
    ): DetectedHeaders {
        if (matches.size < minCount) return DetectedHeaders(emptyMap(), 0)
        val yTol = maxOf(12, width / 30)
        val rows = mutableListOf<MutableList<HeaderMatch>>()
        for (match in matches.sortedBy { it.centerY }) {
            val target = rows.firstOrNull { row ->
                abs(row.map { it.centerY }.average() - match.centerY) <= yTol
            }
            if (target != null) target.add(match) else rows.add(mutableListOf(match))
        }
        val best = rows
            .map { row ->
                val dedup = linkedMapOf<Int, HeaderMatch>()
                for (item in row.sortedBy { it.centerX }) {
                    dedup.putIfAbsent(item.day, item)
                }
                dedup.values.toList()
            }
            .filter { row ->
                row.size >= minCount &&
                    row.sortedBy { it.centerX }.zipWithNext().all { (a, b) -> b.day > a.day && b.centerX > a.centerX }
            }
            .maxWithOrNull(compareBy<List<HeaderMatch>> { it.size }.thenBy { it.map { m -> m.centerY }.average() })
            ?: return DetectedHeaders(emptyMap(), 0)
        return DetectedHeaders(
            dayCenters = best.associate { it.day to it.centerX },
            bottom = best.maxOf { it.bottom },
        )
    }

    fun recognize(path: String, result: MethodChannel.Result) {
        if (path.isEmpty() || !File(path).isFile) {
            mainHandler.post {
                result.error("OCR_FILE_NOT_FOUND", "找不到所选课表截图，请重新选择", null)
            }
            return
        }
        val reqId = requestSeq.incrementAndGet()
        worker.execute {
            val outcome = if (requestSeq.get() != reqId) {
                Outcome.Failure("OCR_CANCELLED", "已切换新图片，本次识别已取消", null)
            } else {
                runRecognize(path, reqId)
            }
            mainHandler.post {
                when (outcome) {
                    is Outcome.Success -> result.success(outcome.payload)
                    is Outcome.Failure -> result.error(outcome.code, outcome.message, outcome.details)
                }
            }
        }
    }

    private fun checkActive(reqId: Long) {
        if (requestSeq.get() != reqId) throw RequestCancelledException()
    }

    private fun runRecognize(path: String, reqId: Long): Outcome {
        var bitmap: Bitmap? = null
        var deferBitmap = false
        var deferClient = false
        return try {
            checkActive(reqId)
            val orientation = runCatching {
                ExifInterface(path).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
                return Outcome.Failure("OCR_DECODE_FAILED", "无法解析所选图片，请换一张截图", null)
            }

            checkActive(reqId)
            val rotated = orientation == ExifInterface.ORIENTATION_ROTATE_90 ||
                orientation == ExifInterface.ORIENTATION_ROTATE_270 ||
                orientation == ExifInterface.ORIENTATION_TRANSPOSE ||
                orientation == ExifInterface.ORIENTATION_TRANSVERSE
            val logicalW = if (rotated) bounds.outHeight else bounds.outWidth
            val logicalH = if (rotated) bounds.outWidth else bounds.outHeight
            val options = BitmapFactory.Options().apply {
                inSampleSize = calculateSampleSize(logicalW, logicalH)
            }
            val decoded = BitmapFactory.decodeFile(path, options)
                ?: return Outcome.Failure("OCR_DECODE_FAILED", "图片解码失败，请重新选择", null)
            bitmap = decoded
            bitmap = applyExifOrientation(decoded, orientation)

            checkActive(reqId)
            val client = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
            try {
                Outcome.Success(
                    read(
                        bitmap,
                        client,
                        reqId,
                        onDeferSource = {
                            deferBitmap = true
                            deferClient = true
                        },
                        onDeferClient = { deferClient = true },
                    ),
                )
            } finally {
                if (!deferClient) client.close()
            }
        } catch (_: RequestCancelledException) {
            Outcome.Failure("OCR_CANCELLED", "已切换新图片，本次识别已取消", null)
        } catch (e: TimeoutException) {
            Log.e(TAG, "OCR timed out")
            Outcome.Failure("OCR_TIMEOUT", "识别超时，请重试或换一张更清晰的截图", "TIMEOUT")
        } catch (e: OutOfMemoryError) {
            Log.e(TAG, "OCR failed with OOM")
            Outcome.Failure("OCR_OOM", "图片过大，内存不足", "OOM")
        } catch (e: Throwable) {
            val detailCode = if (e is MlKitException) "MLKIT_${e.errorCode}" else null
            Log.e(TAG, "OCR failed: ${detailCode ?: e.javaClass.name}")
            Outcome.Failure("OCR_ENGINE_FAILED", describeEngineError(e), detailCode)
        } finally {
            if (!deferBitmap) bitmap?.recycle()
        }
    }

    private fun applyExifOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> {
                matrix.setRotate(180f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.setRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.setRotate(-90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(-90f)
            else -> return bitmap
        }
        return try {
            val transformed = Bitmap.createBitmap(
                bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true,
            )
            if (transformed !== bitmap) bitmap.recycle()
            transformed
        } catch (e: OutOfMemoryError) {
            throw e
        } catch (_: Throwable) {
            bitmap
        }
    }

    private fun lines(
        bitmap: Bitmap,
        client: TextRecognizer,
        timeoutSec: Long,
        recycleBitmap: Boolean,
        recycleOnDefer: Boolean = recycleBitmap,
        onDefer: () -> Unit,
    ): List<Text.Line> {
        val task = client.process(InputImage.fromBitmap(bitmap, 0))
        var completed = false
        try {
            val result = Tasks.await(task, timeoutSec, TimeUnit.SECONDS)
            completed = true
            return result.textBlocks.flatMap { it.lines }
        } finally {
            if (!completed && !task.isComplete) {
                onDefer()
                // ML Kit 后台任务仍在引用位图与识别引擎，延迟至 Task 完成后再释放，避免 use-after-recycle。
                task.addOnCompleteListener {
                    if (recycleOnDefer) runCatching { bitmap.recycle() }
                    runCatching { client.close() }
                }
            } else if (recycleBitmap) {
                bitmap.recycle()
            }
        }
    }

    private fun read(
        bitmap: Bitmap,
        client: TextRecognizer,
        reqId: Long,
        onDeferSource: () -> Unit,
        onDeferClient: () -> Unit,
    ): Map<String, Any> {
        val width = bitmap.width
        val height = bitmap.height
        val original = lines(
            bitmap,
            client,
            FULL_OCR_TIMEOUT_SEC,
            recycleBitmap = false,
            recycleOnDefer = true,
            onDefer = onDeferSource,
        )
        checkActive(reqId)
        val plain = mapOf("lines" to original.map { it.text })

        // 收集左侧时间栏所有候选节次（兼容较宽时间栏与 ML Kit 将 "1 08:00" 合并为同一行的情况）
        val leftMaxX = maxOf(width / 10, (width * 15) / 100)
        val minAnchorY = height / 25
        val anchorCandidates = mutableListOf<Pair<Int, Int>>()
        for (line in original) {
            val box = line.boundingBox ?: continue
            if (box.centerY() < minAnchorY) continue
            if (box.centerX() <= leftMaxX) {
                parseSectionNumber(line.text)?.let { n ->
                    anchorCandidates.add(n to box.centerY())
                    continue
                }
            }
            // 若整行未被匹配（例如 "1 08:00"），检查最左侧 Element
            val firstEl = line.elements.minByOrNull { it.boundingBox?.left ?: Int.MAX_VALUE }
            val elBox = firstEl?.boundingBox ?: continue
            if (elBox.centerX() <= leftMaxX && elBox.centerY() >= minAnchorY) {
                parseSectionNumber(firstEl.text)?.let { n ->
                    anchorCandidates.add(n to elBox.centerY())
                }
            }
        }
        if (anchorCandidates.isEmpty()) return plain

        val sourcePixels = IntArray(width * height).also {
            bitmap.getPixels(it, 0, width, 0, 0, width, height)
        }
        val grid = TimetableGrid(width, height, sourcePixels)
        val consistentAnchors = grid.selectConsistentAnchors(anchorCandidates)
        val sectionAnchors = grid.sectionCenters(consistentAnchors)
        val geo = grid.gridGeometry(sectionAnchors)
        val minSectionY = geo?.inliers?.values?.minOrNull()
            ?: sectionAnchors.values.minOrNull()
            ?: (width / 2)
        val pitch = geo?.pitch ?: (width / 8)
        val headerScanLimit = maxOf(width / 8, minSectionY - maxOf(8, pitch / 4))

        // 同时检查 Line 与 Element，兼容 ML Kit 将“周一 周二 周三 周四 周五”合并为一行的情况
        val headerMatches = mutableListOf<HeaderMatch>()
        for (line in original) {
            val lineBox = line.boundingBox ?: continue
            if (lineBox.centerY() >= headerScanLimit) continue
            val direct = parseDayHeaderToken(line.text)
            if (direct != null) {
                headerMatches.add(
                    HeaderMatch(direct.first, lineBox.centerX(), lineBox.centerY(), lineBox.bottom, bare = direct.second),
                )
                continue
            }
            for (el in line.elements) {
                val elBox = el.boundingBox ?: continue
                if (elBox.centerY() >= headerScanLimit) continue
                val parsed = parseDayHeaderToken(el.text) ?: continue
                headerMatches.add(
                    HeaderMatch(parsed.first, elBox.centerX(), elBox.centerY(), elBox.bottom, bare = parsed.second),
                )
            }
        }
        val headers = pickDayHeaders(headerMatches, width)
        // 若星期表头正下方还有日期行（如 WakeUp 的 14..20 及当日反色日期胶囊），将 headerBottom 下推至日期行下沿，避免误扫描进第 1 节。
        var effectiveHeaderBottom = headers.bottom
        if (headers.bottom > 0) {
            val dateMaxY = minOf(minSectionY - maxOf(6, pitch / 5), headers.bottom + (pitch * 0.55).toInt())
            val dateBottoms = mutableListOf<Int>()
            for (line in original) {
                val lb = line.boundingBox ?: continue
                if (lb.top >= headers.bottom - 6 && lb.bottom <= dateMaxY && headerDateRegex.matches(line.text.trim())) {
                    dateBottoms.add(lb.bottom)
                    continue
                }
                for (el in line.elements) {
                    val eb = el.boundingBox ?: continue
                    if (eb.top >= headers.bottom - 6 && eb.bottom <= dateMaxY && headerDateRegex.matches(el.text.trim())) {
                        dateBottoms.add(eb.bottom)
                    }
                }
            }
            if (dateBottoms.size >= 3) {
                effectiveHeaderBottom = maxOf(effectiveHeaderBottom, dateBottoms.max())
            }
        }
        val textBoxes = original.mapNotNull { line ->
            val b = line.boundingBox ?: return@mapNotNull null
            TimetableGrid.TextBox(line.text, b.left, b.top, b.right, b.bottom)
        }
        val footerTop = detectFooterTop(textBoxes, height, width)
        val cards = grid.detect(sectionAnchors, headers.dayCenters, effectiveHeaderBottom, textBoxes, footerTop)
        if (cards.isEmpty() || cards.size > 84) return plain

        val whiteGroup = cards.filter { it.style == TimetableGrid.CardStyle.WHITE_ON_COLOR }
        val tintedGroup = cards.filter { it.style == TimetableGrid.CardStyle.TINTED_CARD }
        val textBoxGroup = cards.filter { it.style == TimetableGrid.CardStyle.TEXT_BOX }
        val courses = (
            (if (whiteGroup.isNotEmpty()) readWhiteTextCards(width, whiteGroup, grid, client, reqId, onDeferClient) else emptyList()) +
                (if (tintedGroup.isNotEmpty()) readTintedCards(width, height, sourcePixels, tintedGroup, grid, client, reqId, onDeferClient) else emptyList()) +
                textBoxGroup.map { card ->
                    mapOf(
                        "day" to card.day,
                        "start" to card.start,
                        "end" to card.end,
                        "text" to card.text,
                    )
                }
            ).sortedWith(compareBy({ it["start"] as Int }, { it["day"] as Int }))
        if (courses.isEmpty() || courses.all { (it["text"] as? String).isNullOrBlank() }) {
            return plain
        }

        val headerLimit = maxOf(width / 3, headers.bottom, minSectionY - pitch / 3)
        val header = original.filter { (it.boundingBox?.bottom ?: height) <= headerLimit }
            .joinToString(" ") { it.text }
        return plain + mapOf("header" to header, "cards" to courses)
    }

    private fun readWhiteTextCards(
        width: Int,
        cards: List<TimetableGrid.Card>,
        grid: TimetableGrid,
        client: TextRecognizer,
        reqId: Long,
        onDeferClient: () -> Unit,
    ): List<Map<String, Any?>> {
        // 分批展开，限制长课表的中间位图大小。每行只放一门课。
        val rowHeight = maxOf(1, width / 14)
        return cards.chunked(14).flatMap { batch ->
            checkActive(reqId)
            val pixels = IntArray(width * rowHeight * batch.size) { -1 }
            batch.forEachIndexed { i, card -> grid.unfold(card, pixels, width, i * rowHeight, rowHeight) }
            val page = Bitmap.createBitmap(pixels, width, rowHeight * batch.size, Bitmap.Config.ARGB_8888)
            val rows = lines(page, client, FULL_OCR_TIMEOUT_SEC, recycleBitmap = true, onDefer = onDeferClient)
                .filter { it.boundingBox != null }
                .sortedBy { it.boundingBox!!.left }
                .groupBy { it.boundingBox!!.centerY() / rowHeight }
            batch.mapIndexed { i, card ->
                mapOf(
                    "day" to card.day,
                    "start" to card.start,
                    "end" to card.end,
                    "text" to rows[i].orEmpty().joinToString("") { it.text },
                )
            }
        }
    }

    private fun readTintedCards(
        width: Int,
        height: Int,
        sourcePixels: IntArray,
        cards: List<TimetableGrid.Card>,
        grid: TimetableGrid,
        client: TextRecognizer,
        reqId: Long,
        onDeferClient: () -> Unit,
    ): List<Map<String, Any?>> {
        val pad = maxOf(12, width / 60)
        val deadlineNs = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(TOTAL_CARDS_BUDGET_MS)
        return cards.mapNotNull { card ->
            checkActive(reqId)
            if (System.nanoTime() > deadlineNs) {
                throw TimeoutException("Card OCR budget exceeded")
            }
            val expandX = minOf(4, maxOf(0, (card.right - card.left) / 28))
            val cropLeft = maxOf(0, card.left - expandX)
            val cropRight = minOf(width - 1, card.right + expandX)
            val cropTop = maxOf(0, card.top)
            val cropBottom = minOf(height - 1, card.bottom)
            val cw = cropRight - cropLeft + 1
            val ch = cropBottom - cropTop + 1
            if (cw <= 0 || ch <= 0) return@mapNotNull null

            val fill = grid.estimateCardFillColor(card)
            val pw = cw + pad * 2
            val ph = ch + pad * 2
            val buf = IntArray(pw * ph) { fill }
            for (y in 0 until ch) {
                System.arraycopy(sourcePixels, (cropTop + y) * width + cropLeft, buf, (pad + y) * pw + pad, cw)
            }
            val cropped = Bitmap.createBitmap(buf, pw, ph, Bitmap.Config.ARGB_8888)
            val text = joinReadingOrder(
                lines(cropped, client, CARD_OCR_TIMEOUT_SEC, recycleBitmap = true, onDefer = onDeferClient),
            )
            // 与 WHITE_ON_COLOR 保持契约一致：保留空白识别结果由上层转为 '?' 供校对，避免静默漏课。
            mapOf(
                "day" to card.day,
                "start" to card.start,
                "end" to card.end,
                "text" to text,
            )
        }
    }

    private fun joinReadingOrder(ocrLines: List<Text.Line>): String {
        val boxed = ocrLines.filter { it.boundingBox != null }
        if (boxed.isEmpty()) return ""
        val heights = boxed.map { it.boundingBox!!.height() }.filter { it > 0 }.sorted()
        val medianH = if (heights.isNotEmpty()) heights[heights.size / 2] else 16
        val yTol = maxOf(8.0, medianH * 0.6)
        val rows = mutableListOf<MutableList<Text.Line>>()
        for (line in boxed.sortedBy { it.boundingBox!!.centerY() }) {
            val cy = line.boundingBox!!.centerY()
            val target = rows.firstOrNull { row ->
                abs(row.map { it.boundingBox!!.centerY() }.average() - cy) <= yTol
            }
            if (target != null) target.add(line) else rows.add(mutableListOf(line))
        }
        return rows.joinToString("\n") { row ->
            row.sortedBy { it.boundingBox!!.left }.joinToString("") { it.text }
        }
    }
}
