package edu.sgu.sgu_box

import org.junit.Assert.*
import org.junit.Test

class TimetableGridTest {
    private val width = 720
    private val height = 1600
    private val pixels = IntArray(width * height) { 0xffdde1ef.toInt() }
    private val grid = TimetableGrid(width, height, pixels)
    private val anchors = (1..9).associateWith { 290 + (it - 1) * 130 }

    private fun rect(x: Int, y: Int, w: Int, h: Int, color: Int) {
        for (row in y until y + h) pixels.fill(color, row * width + x, row * width + x + w)
    }

    private fun card(day: Int, top: Int, h: Int) {
        val left = 64 + (day - 1) * 93
        rect(left, top, 84, h, 0xff6bcfcf.toInt())
        rect(left + 8, top + 8, 57, 20, -1)
        rect(left + 8, top + 36, 30, 18, -1)
    }

    @Test fun separateDaysAndSectionsWithoutImportingFooter() {
        for (day in 2..4) card(day, 515, 250)
        card(2, 775, 250)
        card(5, 1035, 302)
        rect(64, 1450, 84, 110, 0xff4383e9.toInt())
        rect(80, 1450, 30, 110, -1)
        val cards = grid.detect(anchors)
        assertEquals(listOf(2, 3, 4, 2, 5), cards.map { it.day })
        assertEquals(listOf(3, 3, 3, 5, 7), cards.map { it.start })
        assertEquals(listOf(4, 4, 4, 6, null), cards.map { it.end })
        val output = IntArray(width * 50) { -1 }
        grid.unfold(cards.first(), output, width, 0, 50)
        assertEquals(57 * 20 + 30 * 18, output.count { it != -1 })
    }

    @Test fun uncertainLayoutFallsBackToPlainText() {
        card(1, 255, 250)
        assertTrue(grid.detect(mapOf(1 to 290, 2 to 420)).isEmpty())
        assertTrue(grid.detect(mapOf(1 to 290, 2 to 300, 3 to 310)).isEmpty())
    }

    @Test fun recoverMissingSectionNumbersWhenOneLabelIsRecognized() {
        anchors.values.forEach { y -> rect(22, y - 9, 8, 19, -0x1000000) }
        card(2, 515, 250)
        val sparse = mapOf(3 to 552)
        assertTrue(grid.detect(sparse).isEmpty())
        val card = grid.detect(grid.sectionCenters(sparse)).single()
        assertEquals(3, card.start)
        assertEquals(4, card.end)
    }

    @Test fun calculateSampleSizeAvoidsZeroAndScalesLargeBitmaps() {
        assertEquals(1, TimetableOcr.calculateSampleSize(1080, 2400))
        assertEquals(2, TimetableOcr.calculateSampleSize(2400, 3000))
        assertEquals(4, TimetableOcr.calculateSampleSize(1200, 8000))
        assertEquals(1, TimetableOcr.calculateSampleSize(0, 0))
    }
}
