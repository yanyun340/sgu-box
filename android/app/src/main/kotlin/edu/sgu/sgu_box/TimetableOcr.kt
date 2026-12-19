package edu.sgu.sgu_box

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal object TimetableOcr {
    private val worker = Executors.newSingleThreadExecutor()

    fun recognize(path: String, result: MethodChannel.Result) {
        worker.execute {
            try {
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                require(bounds.outWidth > 0 && bounds.outHeight > 0)
                val options = BitmapFactory.Options()
                while (bounds.outWidth / options.inSampleSize > 1800 ||
                    bounds.outHeight / options.inSampleSize > 3600) options.inSampleSize *= 2
                val bitmap = requireNotNull(BitmapFactory.decodeFile(path, options))
                try {
                    val client = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                    try {
                        result.success(read(bitmap, client))
                    } finally {
                        client.close()
                    }
                } finally {
                    bitmap.recycle()
                }
            } catch (_: Exception) {
                result.error("OCR_FAILED", "无法识别图片，请换一张清晰的课表截图", null)
            }
        }
    }

    private fun lines(bitmap: Bitmap, client: TextRecognizer): List<Text.Line> =
        Tasks.await(client.process(InputImage.fromBitmap(bitmap, 0))).textBlocks.flatMap { it.lines }

    private fun read(bitmap: Bitmap, client: TextRecognizer): Map<String, Any> {
        val width = bitmap.width
        val height = bitmap.height
        val original = lines(bitmap, client)
        val plain = mapOf("lines" to original.map { it.text })
        val anchors = mutableMapOf<Int, Int>()
        for (line in original) {
            val box = line.boundingBox ?: continue
            if (box.centerX() > width / 12 || box.centerY() < width / 6) continue
            val n = line.text.trim().removePrefix("第").removeSuffix("节").toIntOrNull() ?: continue
            if (n in 1..12) anchors[n] = box.centerY()
        }
        if (anchors.isEmpty()) return plain
        val grid = TimetableGrid(width, height, IntArray(width * height).also {
            bitmap.getPixels(it, 0, width, 0, 0, width, height)
        })
        val cards = grid.detect(grid.sectionCenters(anchors))
        if (cards.isEmpty() || cards.size > 84) return plain

        // 分批展开，限制长课表的中间位图大小。每行只放一门课。
        val rowHeight = width / 14
        val courses = cards.chunked(14).flatMap { batch ->
            val pixels = IntArray(width * rowHeight * batch.size) { -1 }
            batch.forEachIndexed { i, card -> grid.unfold(card, pixels, width, i * rowHeight, rowHeight) }
            val page = Bitmap.createBitmap(pixels, width, rowHeight * batch.size, Bitmap.Config.ARGB_8888)
            val rows = try {
                lines(page, client).sortedBy { it.boundingBox?.left }
                    .groupBy { (it.boundingBox?.centerY() ?: -1) / rowHeight }
            } finally {
                page.recycle()
            }
            batch.mapIndexed { i, card ->
                mapOf(
                    "day" to card.day, "start" to card.start, "end" to card.end,
                    "text" to rows[i].orEmpty().joinToString("") { it.text },
                )
            }
        }
        val header = original.filter { (it.boundingBox?.bottom ?: height) < width / 3 }
            .joinToString("") { it.text }
        return plain + mapOf("header" to header, "cards" to courses)
    }
}
