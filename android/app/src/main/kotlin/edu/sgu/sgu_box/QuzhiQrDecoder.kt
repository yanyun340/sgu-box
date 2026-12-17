package edu.sgu.sgu_box

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.multi.qrcode.QRCodeMultiReader
import java.io.File

/**
 * 相册水表贴纸二维码解码器。
 *
 * 与实时相机无关的独立纯解码实现：按 EXIF 摆正照片、限制长边、尝试正常/反色二值化，
 * 最后用多码模式兜底。返回图片中识别到的全部文本，由 Dart 层筛选趣智设备码格式。
 *
 * 解码流程参考 MIT 开源项目 yehu-imei/linyu（QrDecoder.kt / QrScanActivity.kt），
 * 针对本项目的相册选图场景精简重写。
 */
object QuzhiQrDecoder {
    private const val MAX_SIDE = 1600
    private val FORMATS = listOf(
        BarcodeFormat.QR_CODE,
        BarcodeFormat.DATA_MATRIX,
        BarcodeFormat.CODE_128,
        BarcodeFormat.CODE_39,
    )

    @Throws(Exception::class)
    fun decodeFile(path: String): List<String> {
        val file = File(path)
        require(file.isFile) { "找不到所选照片" }

        val orientation = runCatching {
            ExifInterface(file.absolutePath).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        }.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        require(bounds.outWidth > 0 && bounds.outHeight > 0) { "照片无法读取" }

        var sample = 1
        while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 2048) sample *= 2
        val decoded = BitmapFactory.decodeFile(
            file.absolutePath,
            BitmapFactory.Options().apply { inSampleSize = sample },
        ) ?: throw IllegalStateException("照片解码失败")

        val oriented = applyExifOrientation(decoded, orientation)
        try {
            return decodeBitmap(oriented)
        } finally {
            oriented.recycle()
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
        } catch (_: Exception) {
            bitmap
        }
    }

    private fun decodeBitmap(bitmap: Bitmap): List<String> {
        val scale = minOf(1f, MAX_SIDE.toFloat() / maxOf(bitmap.width, bitmap.height))
        val scaled = if (scale < 1f) {
            Bitmap.createScaledBitmap(
                bitmap,
                (bitmap.width * scale).toInt().coerceAtLeast(1),
                (bitmap.height * scale).toInt().coerceAtLeast(1),
                true,
            )
        } else {
            bitmap
        }
        try {
            val width = scaled.width
            val height = scaled.height
            val pixels = IntArray(width * height)
            scaled.getPixels(pixels, 0, width, 0, 0, width, height)
            val source = RGBLuminanceSource(width, height, pixels)
            val hints = mapOf(
                DecodeHintType.POSSIBLE_FORMATS to FORMATS,
                DecodeHintType.TRY_HARDER to true,
            )
            val results = LinkedHashSet<String>()

            for (luminance in listOf(source, source.invert())) {
                val image = BinaryBitmap(HybridBinarizer(luminance))
                runCatching {
                    MultiFormatReader().decode(image, hints).text?.trim()
                }.getOrNull()?.takeIf { it.isNotEmpty() }?.let(results::add)
                runCatching {
                    QRCodeMultiReader().decodeMultiple(image, hints)
                        .mapNotNull { it.text?.trim() }
                        .filter { it.isNotEmpty() }
                }.getOrDefault(emptyList()).forEach(results::add)
            }
            return results.toList()
        } finally {
            if (scaled !== bitmap) scaled.recycle()
        }
    }
}
