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

    @Test fun detectFiveColumnPastelCardsWithDividersAndIgnoreBottomPill() {
        val w = 898
        val h = 2000
        val buf = IntArray(w * h) { 0xfff3f2f7.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        fun pastelCard(left: Int, top: Int, rh: Int, bg: Int, ink: Int) {
            fill(left, top, 148, rh, bg)
            fill(left + 12, top + 16, 86, 22, ink)
            fill(left + 12, top + rh - 42, 74, 18, ink)
        }
        val fiveAnchors = (1..11).associateWith { 359 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        // 顶部周一蓝色胶囊（含白字）与底部悬浮导航栏高亮胶囊（含白图标），均不应短路或误识为课程
        fill(135, 255, 102, 32, 0xff2563eb.toInt())
        fill(165, 263, 40, 14, -1)
        // 周二 3-4, 5-6, 7-8 连续堆叠，中间带中性灰分隔线
        pastelCard(271, 593, 261, 0xfffcecf4.toInt(), 0xff9d174d.toInt())
        fill(108, 856, 790, 2, 0xff7d7d7f.toInt())
        pastelCard(271, 861, 263, 0xfff2eefd.toInt(), 0xff6b21a8.toInt())
        fill(108, 1126, 790, 2, 0xff737277.toInt())
        pastelCard(271, 1132, 263, 0xffeef6fb.toInt(), 0xff1d4ed8.toInt())
        // 周三 3-4
        pastelCard(430, 596, 254, 0xffecf6eb.toInt(), 0xff166534.toInt())
        // 周四 3-4, 5-6, 7-8（在 3-4 蓝卡和 5-6 橙卡之间模拟 JPEG 串色灰线 chroma=9, lum=126）
        pastelCard(585, 592, 263, 0xffeaf5fb.toInt(), 0xff0369a1.toInt())
        fill(580, 856, 160, 2, 0xff7c7e85.toInt())
        pastelCard(585, 861, 262, 0xfffff3e0.toInt(), 0xffc2410c.toInt())
        pastelCard(585, 1131, 264, 0xffe8f4fd.toInt(), 0xff1e40af.toInt())
        // 周五 5-6
        pastelCard(745, 864, 256, 0xffecf6eb.toInt(), 0xff15803d.toInt())
        // 底部悬浮导航栏高亮胶囊（chroma=53 且含白色图标，高度 118px 落在第 11 节下方）
        fill(275, 1801, 142, 118, 0xffbdd7f2.toInt())
        fill(330, 1830, 32, 30, -1)

        val pastelGrid = TimetableGrid(w, h, buf)
        val cards = pastelGrid.detect(fiveAnchors, headers, headerBottom = 290)
        assertEquals(8, cards.size)
        assertTrue(cards.all { it.style == TimetableGrid.CardStyle.TINTED_CARD })
        assertEquals(
            listOf(
                Triple(2, 3, 4),
                Triple(3, 3, 4),
                Triple(4, 3, 4),
                Triple(2, 5, 6),
                Triple(4, 5, 6),
                Triple(5, 5, 6),
                Triple(2, 7, 8),
                Triple(4, 7, 8),
            ),
            cards.map { Triple(it.day, it.start, it.end) },
        )
    }

    @Test fun resolveColumnsInfersMissingFirstDayAndFallsBackOnBadHeaders() {
        val g = TimetableGrid(898, 2000, IntArray(898 * 2000) { -1 })
        // 缺了周一天头时，应自动向前补齐周一且不会越界臆造周六
        val inferred = g.resolveColumns(mapOf(2 to 346, 3 to 503, 4 to 660, 5 to 818))
        assertEquals(listOf(1, 2, 3, 4, 5), inferred.map { it.day })
        // 表头间距异常或数量不足时回退 7 列均分
        assertEquals((1..7).toList(), g.resolveColumns(mapOf(1 to 160)).map { it.day })
        assertEquals((1..7).toList(), g.resolveColumns(mapOf(1 to 120, 2 to 220, 3 to 600)).map { it.day })
    }

    @Test fun pickDayHeadersChoosesClosestFullRow() {
        val matches = listOf(
            TimetableOcr.HeaderMatch(6, 300, 120, 145),
            TimetableOcr.HeaderMatch(1, 186, 270, 290),
            TimetableOcr.HeaderMatch(2, 346, 271, 290),
            TimetableOcr.HeaderMatch(3, 503, 270, 289),
            TimetableOcr.HeaderMatch(4, 660, 272, 291),
            TimetableOcr.HeaderMatch(5, 818, 270, 290),
        )
        val picked = TimetableOcr.pickDayHeaders(matches, 898)
        assertEquals(listOf(1, 2, 3, 4, 5), picked.dayCenters.keys.sorted())
        assertEquals(291, picked.bottom)
    }

    @Test fun singleSaturatedWhiteTextPillDoesNotShortCircuitPastelGrid() {
        val w = 898
        val h = 2000
        val buf = IntArray(w * h) { 0xffffffff.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        val fiveAnchors = (1..10).associateWith { 360 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        // 周二 3-4 模拟 1 张深色高亮“当前课程”白字卡，其余为浅色底深字卡，用浅灰 #E5E7EB 分隔
        fill(271, 593, 148, 260, 0xff2563eb.toInt())
        fill(285, 615, 70, 22, -1)
        fill(285, 650, 55, 20, -1)
        fill(108, 855, 790, 2, 0xffe5e7eb.toInt())
        fill(271, 861, 148, 262, 0xfffcecf4.toInt())
        fill(285, 880, 80, 22, 0xff9d174d.toInt())
        fill(430, 595, 148, 258, 0xffecf6eb.toInt())
        fill(444, 615, 80, 22, 0xff166534.toInt())
        fill(585, 595, 148, 258, 0xffeaf5fb.toInt())
        fill(599, 615, 80, 22, 0xff0369a1.toInt())

        val cards = TimetableGrid(w, h, buf).detect(fiveAnchors, headers, headerBottom = 290)
        assertEquals(4, cards.size)
        assertTrue(cards.all { it.style == TimetableGrid.CardStyle.TINTED_CARD })
    }

    @Test fun lightGrayAndDarkModeDividersAndBlueSlateBackground() {
        val w = 898
        val h = 1600
        val darkBuf = IntArray(w * h) { 0xff0f172a.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) darkBuf.fill(color, r * w + x, r * w + x + rw)
        }
        val fiveAnchors = (1..8).associateWith { 360 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        fill(271, 593, 148, 260, 0xff1e3a8a.toInt())
        fill(285, 615, 80, 22, 0xffdbeafe.toInt())
        fill(108, 855, 790, 2, 0xff333333.toInt())
        fill(271, 861, 148, 262, 0xff312e81.toInt())
        fill(285, 880, 80, 22, 0xffe0e7ff.toInt())
        val darkCards = TimetableGrid(w, h, darkBuf).detect(fiveAnchors, headers, headerBottom = 290)
        assertEquals(listOf(3 to 4, 5 to 6), darkCards.map { it.start to it.end })

        // 微着色浅底 #EEF2FF（chroma=17）+ 浅灰 #D1D5DB 分隔线
        val tintedBuf = IntArray(w * h) { 0xffeef2ff.toInt() }
        fun fillTinted(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) tintedBuf.fill(color, r * w + x, r * w + x + rw)
        }
        fillTinted(271, 593, 148, 260, 0xfffcecf4.toInt())
        fillTinted(285, 615, 80, 22, 0xff9d174d.toInt())
        fillTinted(108, 855, 790, 2, 0xffd1d5db.toInt())
        fillTinted(271, 861, 148, 262, 0xffecf6eb.toInt())
        fillTinted(285, 880, 80, 22, 0xff166534.toInt())
        val tintedCards = TimetableGrid(w, h, tintedBuf).detect(fiveAnchors, headers, headerBottom = 290)
        assertEquals(listOf(3 to 4, 5 to 6), tintedCards.map { it.start to it.end })
    }

    @Test fun sectionCentersPreservesOcrAnchorsAndRejectsWeakAlignment() {
        anchors.values.forEach { y -> rect(22, y - 9, 8, 19, -0x1000000) }
        val mixed = mapOf(1 to 292, 2 to 500, 3 to 700)
        // 仅 1/3 对齐（1*2 < 3），不得采用误对齐的编号
        assertEquals(mixed, grid.sectionCenters(mixed))
        // 7 列标准 margin=width/12 下缺失周一天头仍可补全 1..7
        val seven = TimetableGrid(720, 1600, IntArray(720 * 1600) { -1 })
        val headers2to7 = (2..7).associateWith { (60 + (it - 0.5) * 93).toInt() }
        assertEquals((1..7).toList(), seven.resolveColumns(headers2to7).map { it.day })
    }

    @Test fun anchorCapTruncatedDoublePeriodMarksIncomplete() {
        val w = 898
        val h = 2000
        val buf = IntArray(w * h) { 0xffffffff.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        // 仅识别出 1..8 节锚点（y8=1305, pitch=135, anchorCap≈1389），8-9 连堂课（top=1243，span 截断后≈1.08）被截断
        val eightAnchors = (1..8).associateWith { 360 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        fill(271, 1243, 148, 255, 0xfffcecf4.toInt())
        fill(285, 1265, 80, 22, 0xff9d174d.toInt())

        val cards = TimetableGrid(w, h, buf).detect(eightAnchors, headers, headerBottom = 290)
        assertEquals(1, cards.size)
        assertEquals(8, cards.single().start)
        assertNull(cards.single().end)
    }

    @Test fun mixedTwoWhiteAndOneLightCardPreservesAllThree() {
        val w = 898
        val h = 2000
        val buf = IntArray(w * h) { 0xffffffff.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        val fiveAnchors = (1..10).associateWith { 360 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        // 2 张深色高亮白字卡 + 1 张浅色底深字卡
        fill(271, 593, 148, 260, 0xff2563eb.toInt())
        fill(285, 615, 70, 22, -1)
        fill(285, 650, 55, 20, -1)
        fill(430, 593, 148, 260, 0xff1d4ed8.toInt())
        fill(444, 615, 70, 22, -1)
        fill(444, 650, 55, 20, -1)
        fill(585, 595, 148, 258, 0xfffcecf4.toInt())
        fill(599, 615, 80, 22, 0xff9d174d.toInt())

        val cards = TimetableGrid(w, h, buf).detect(fiveAnchors, headers, headerBottom = 290)
        assertEquals(3, cards.size)
        assertEquals(listOf(2, 3, 4), cards.map { it.day })
    }

    @Test fun darkModeSlateBlueDividerSplitsCardsAndEngineErrorIsReadable() {
        val w = 898
        val h = 1600
        val darkBuf = IntArray(w * h) { 0xff0f172a.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) darkBuf.fill(color, r * w + x, r * w + x + rw)
        }
        val fiveAnchors = (1..9).associateWith { 360 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        fill(271, 593, 148, 260, 0xff1e3a8a.toInt())
        fill(285, 615, 80, 22, 0xffdbeafe.toInt())
        fill(108, 855, 790, 2, 0xff1e293b.toInt()) // slate-800 蓝灰分隔线
        fill(271, 861, 148, 262, 0xff312e81.toInt())
        fill(285, 880, 80, 22, 0xffe0e7ff.toInt())
        fill(108, 1125, 790, 2, 0xff334155.toInt()) // slate-700 蓝灰分隔线
        fill(271, 1131, 148, 262, 0xff1e3a8a.toInt())
        fill(285, 1150, 80, 22, 0xffdbeafe.toInt())

        val cards = TimetableGrid(w, h, darkBuf).detect(fiveAnchors, headers, headerBottom = 290)
        assertEquals(listOf(3 to 4, 5 to 6, 7 to 8), cards.map { it.start to it.end })

        assertEquals("无权读取所选图片，请重新选择", TimetableOcr.describeEngineError(SecurityException("denied")))
        assertEquals("离线识别组件缺失，请重新安装最新版本", TimetableOcr.describeEngineError(UnsatisfiedLinkError("lib")))
        assertEquals("识别引擎异常，请重试或粘贴文字", TimetableOcr.describeEngineError(object : RuntimeException() {}))
    }

    @Test fun decemberMonthHeaderNumberDoesNotPoisonAnchorsOrAnchorCap() {
        val w = 898
        val h = 2000
        val buf = IntArray(w * h) { 0xfff3f2f7.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        // 模拟 12 月左上角月份 "12" 落在 y=260，且仅展示 1..11 节
        val candidates = mutableListOf(12 to 260)
        for (sec in 1..11) candidates.add(sec to (359 + (sec - 1) * 135))
        fill(271, 593, 148, 261, 0xfffcecf4.toInt())
        fill(285, 615, 80, 22, 0xff9d174d.toInt())
        fill(430, 863, 148, 261, 0xffecf6eb.toInt())
        fill(444, 885, 80, 22, 0xff166534.toInt())

        val g = TimetableGrid(w, h, buf)
        val clean = g.selectConsistentAnchors(candidates)
        assertFalse(clean.containsKey(12))
        assertEquals(11, clean.size)
        val cards = g.detect(clean, headers, headerBottom = 290)
        assertEquals(listOf(Triple(2, 3, 4), Triple(3, 5, 6)), cards.map { Triple(it.day, it.start, it.end) })
    }

    @Test fun centeredSectionNumbersAndNonAdjacentAnchorsDetectExactSections() {
        val w = 898
        val h = 2000
        val buf = IntArray(w * h) { 0xffffffff.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        // WakeUp/强智风格：第 1 节上沿 y=300、行高 130，节次号居中于 365, 495, 625... 且只识别到奇数跳号锚点
        val sparseOddAnchors = mapOf(1 to 365, 3 to 625, 5 to 885, 7 to 1145, 9 to 1405)
        // 第 1-2 节 (top=302, h=256) 与 第 3-4 节 (top=562, h=256)
        fill(112, 302, 148, 256, 0xfffcecf4.toInt())
        fill(126, 326, 80, 22, 0xff9d174d.toInt())
        fill(271, 562, 148, 256, 0xffeaf5fb.toInt())
        fill(285, 586, 80, 22, 0xff0369a1.toInt())

        val cards = TimetableGrid(w, h, buf).detect(sparseOddAnchors, headers, headerBottom = 285)
        assertEquals(listOf(Triple(1, 1, 2), Triple(2, 3, 4)), cards.map { Triple(it.day, it.start, it.end) })
    }

    @Test fun bareWakeUpDayHeadersAndSectionPairTokensParsed() {
        assertEquals(1, TimetableOcr.parseSectionNumber("01"))
        assertEquals(3, TimetableOcr.parseSectionNumber("第3-4节"))
        assertEquals(5, TimetableOcr.parseSectionNumber("第三大节"))
        assertEquals(1 to false, TimetableOcr.parseDayHeaderToken("周一12/21"))
        assertEquals(5 to false, TimetableOcr.parseDayHeaderToken("Fri"))
        assertEquals(2 to true, TimetableOcr.parseDayHeaderToken("二"))

        val bareMatches = listOf(
            TimetableOcr.HeaderMatch(1, 140, 220, 244, bare = true),
            TimetableOcr.HeaderMatch(2, 260, 221, 244, bare = true),
            TimetableOcr.HeaderMatch(3, 380, 220, 244, bare = true),
            TimetableOcr.HeaderMatch(4, 500, 220, 244, bare = true),
            TimetableOcr.HeaderMatch(5, 620, 221, 244, bare = true),
        )
        val picked = TimetableOcr.pickDayHeaders(bareMatches, 720)
        assertEquals(listOf(1, 2, 3, 4, 5), picked.dayCenters.keys.sorted())
    }

    @Test fun adjacentDifferentColorCardsWithoutDividerStaySeparate() {
        val w = 898
        val h = 1800
        val buf = IntArray(w * h) { 0xffffffff.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        val fiveAnchors = (1..9).associateWith { 360 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        // 周二 3-4（粉色）与 5-6（蓝色）之间只有 4px 白缝、无灰线
        fill(271, 593, 148, 266, 0xfffcecf4.toInt())
        fill(285, 615, 80, 22, 0xff9d174d.toInt())
        fill(271, 863, 148, 266, 0xffe0f2fe.toInt())
        fill(285, 885, 80, 22, 0xff0369a1.toInt())
        // 周四 3-4（绿卡）与 5-6（橙卡）0px 紧贴无白缝
        fill(585, 593, 148, 270, 0xffdcfce7.toInt())
        fill(599, 615, 80, 22, 0xff166534.toInt())
        fill(585, 863, 148, 270, 0xffffedd5.toInt())
        fill(599, 885, 80, 22, 0xffc2410c.toInt())

        val cards = TimetableGrid(w, h, buf).detect(fiveAnchors, headers, headerBottom = 290)
        assertEquals(
            listOf(Triple(2, 3, 4), Triple(4, 3, 4), Triple(2, 5, 6), Triple(4, 5, 6)),
            cards.map { Triple(it.day, it.start, it.end) },
        )
    }

    @Test fun plainWhiteTableFallsBackToTextBoxGridDetection() {
        val w = 898
        val h = 1600
        val buf = IntArray(w * h) { 0xffffffff.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        val fiveAnchors = (1..8).associateWith { 360 + (it - 1) * 135 }
        val headers = mapOf(1 to 186, 2 to 346, 3 to 503, 4 to 660, 5 to 818)
        // 纯白底表格，仅有 1px 浅灰水平分隔线（每 2 节一条）
        fill(108, 569, 780, 1, 0xffd1d5db.toInt())
        fill(108, 839, 780, 1, 0xffd1d5db.toInt())
        fill(108, 1109, 780, 1, 0xffd1d5db.toInt())
        val boxes = listOf(
            TimetableGrid.TextBox("高等数学", 285, 320, 400, 348),
            TimetableGrid.TextBox("笃行楼A302", 285, 358, 405, 384),
            TimetableGrid.TextBox("数据结构", 445, 600, 555, 628),
            TimetableGrid.TextBox("科技楼201", 445, 638, 555, 664),
        )
        val cards = TimetableGrid(w, h, buf).detect(fiveAnchors, headers, headerBottom = 290, textBoxes = boxes)
        assertEquals(2, cards.size)
        assertEquals(TimetableGrid.CardStyle.TEXT_BOX, cards[0].style)
        assertEquals(Triple(2, 1, 2), Triple(cards[0].day, cards[0].start, cards[0].end))
        assertEquals("高等数学\n笃行楼A302", cards[0].text)
        assertEquals(Triple(3, 3, 4), Triple(cards[1].day, cards[1].start, cards[1].end))
        assertEquals("数据结构\n科技楼201", cards[1].text)
    }

    @Test fun darkModeSectionCentersRecoverMissingAnchors() {
        val w = 720
        val h = 1600
        val darkBuf = IntArray(w * h) { 0xff0f172a.toInt() }
        for (sec in 1..9) {
            val y = 290 + (sec - 1) * 130
            for (r in (y - 9) until (y + 10)) {
                darkBuf.fill(0xffcbd5e1.toInt(), r * w + 22, r * w + 30)
            }
        }
        val darkGrid = TimetableGrid(w, h, darkBuf)
        val recovered = darkGrid.sectionCenters(mapOf(3 to 550))
        assertEquals(9, recovered.size)
        assertEquals(290, recovered[1])
        assertEquals(1330, recovered[9])
    }

    @Test fun whiteBorderedWarmYellowCardAndGradientBackgroundStayCleanWhiteOnColor() {
        val w = 908
        val h = 2000
        // 模拟 WakeUp 垂直浅紫渐变背景 #EAECFA -> #D4DAEC
        val buf = IntArray(w * h)
        for (y in 0 until h) {
            val t = y.toDouble() / h
            val r = (234 - 22 * t).toInt()
            val g = (236 - 18 * t).toInt()
            val b = (250 - 14 * t).toInt()
            val bg = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
            buf.fill(bg, y * w, (y + 1) * w)
        }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (row in y until y + rh) buf.fill(color, row * w + x, row * w + x + rw)
        }
        fun wakeUpCard(left: Int, top: Int, rh: Int, color: Int) {
            // 3px 纯白外描边 + 内部彩卡 + 白色文字行
            fill(left - 3, top - 3, 108, rh + 6, -1)
            fill(left, top, 102, rh, color)
            fill(left + 10, top + 16, 72, 22, -1)
            fill(left + 10, top + 52, 64, 20, -1)
        }
        val headers = mapOf(1 to 136, 2 to 254, 3 to 372, 4 to 490, 5 to 608, 6 to 726, 7 to 844)
        val anchors8 = (1..8).associateWith { 375 + (it - 1) * 165 }
        wakeUpCard(203, 660, 318, 0xff6ccecf.toInt()) // 青色
        wakeUpCard(203, 990, 318, 0xffebd7bc.toInt()) // 暖黄色 chroma=47
        wakeUpCard(203, 1320, 318, 0xffe1a2b7.toInt()) // 粉色 7-8 完整末节

        val cards = TimetableGrid(w, h, buf).detect(anchors8, headers, headerBottom = 315)
        assertEquals(3, cards.size)
        assertTrue(cards.all { it.style == TimetableGrid.CardStyle.WHITE_ON_COLOR })
        assertEquals(listOf(3 to 4, 5 to 6, 7 to 8), cards.map { it.start to it.end })
    }

    @Test fun footerTopBlocksBottomNavAndAdsEvenWithSparseAnchors() {
        val boxes = listOf(
            TimetableGrid.TextBox("日程", 100, 1730, 180, 1765),
            TimetableGrid.TextBox("课表", 310, 1731, 390, 1765),
            TimetableGrid.TextBox("学习", 520, 1730, 600, 1766),
            TimetableGrid.TextBox("我的", 730, 1730, 810, 1765),
        )
        val footerTop = TimetableOcr.detectFooterTop(boxes, 2000, 908)
        assertEquals(1720, footerTop)

        val w = 908
        val h = 2000
        val buf = IntArray(w * h) { 0xffdde1ef.toInt() }
        fun fill(x: Int, y: Int, rw: Int, rh: Int, color: Int) {
            for (r in y until y + rh) buf.fill(color, r * w + x, r * w + x + rw)
        }
        val headers = mapOf(1 to 136, 2 to 254, 3 to 372, 4 to 490, 5 to 608, 6 to 726, 7 to 844)
        // 仅 4 个锚点（<5，不触发 anchorCap）
        val sparse4 = mapOf(1 to 375, 2 to 540, 3 to 705, 4 to 870)
        fill(203, 660, 102, 318, 0xff6ccecf.toInt())
        fill(213, 680, 70, 22, -1)
        // 底部广告块在 y=1800（位于 footerTop=1720 之下）
        fill(203, 1800, 102, 140, 0xffe1a2b7.toInt())
        fill(213, 1820, 70, 22, -1)

        val cards = TimetableGrid(w, h, buf).detect(sparse4, headers, headerBottom = 315, footerTop = footerTop)
        assertEquals(1, cards.size)
        assertEquals(3 to 4, cards.single().start to cards.single().end)
    }
}
