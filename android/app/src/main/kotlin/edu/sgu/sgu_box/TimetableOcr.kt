package edu.sgu.sgu_box

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.chinese.ChineseTextRecognizerOptions
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

internal object TimetableOcr {
    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler by lazy { Handler(Looper.getMainLooper()) }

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

    fun recognize(path: String, result: MethodChannel.Result) {
        if (path.isEmpty() || !File(path).isFile) {
            mainHandler.post {
                result.error("OCR_FAILED", "找不到所选课表截图，请重新选择", null)
            }
            return
        }
        worker.execute {
            val payload: Map<String, Any>? = try {
                val orientation = runCatching {
                    ExifInterface(path).getAttributeInt(
                        ExifInterface.TAG_ORIENTATION,
                        ExifInterface.ORIENTATION_NORMAL,
                    )
                }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, bounds)
                require(bounds.outWidth > 0 && bounds.outHeight > 0)

                val options = BitmapFactory.Options().apply {
                    inSampleSize = calculateSampleSize(bounds.outWidth, bounds.outHeight)
                }
                val decoded = requireNotNull(BitmapFactory.decodeFile(path, options))
                val bitmap = applyExifOrientation(decoded, orientation)
                try {
                    val client = TextRecognition.getClient(ChineseTextRecognizerOptions.Builder().build())
                    try {
                        read(bitmap, client)
                    } finally {
                        client.close()
                    }
                } finally {
                    bitmap.recycle()
                }
            } catch (_: Throwable) {
                null
            }

            mainHandler.post {
                if (payload != null) {
                    result.success(payload)
                } else {
                    result.error("OCR_FAILED", "无法识别图片，请换一张清晰的课表截图", null)
                }
            }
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
        } catch (_: Throwable) {
            bitmap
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
                lines(page, client)
                    .filter { it.boundingBox != null }
                    .sortedBy { it.boundingBox!!.left }
                    .groupBy { it.boundingBox!!.centerY() / rowHeight }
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
