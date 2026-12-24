package edu.sgu.sgu_box

import android.content.Context
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import kotlin.math.abs

/**
 * 轻量级零依赖重力倾角传感流，用于驱动 iOS 26 风格液态玻璃实时菲涅尔高光随手持倾斜自然流转。
 * - 优先使用硬件融合的 TYPE_GRAVITY，不可用时自动降级为低通滤波的 TYPE_ACCELEROMETER
 * - 仅在 Dart 侧存在活跃监听时注册传感器，取消订阅或退后台立即释放，零额外耗电
 */
object TiltSensorStream {
    private const val CHANNEL_NAME = "sgu_box/glass_tilt"
    private const val ALPHA = 0.14f
    private const val MIN_DELTA = 0.006f
    private const val MIN_INTERVAL_NS = 16_000_000L // ~60Hz 足够丝滑且省电

    fun attach(context: Context, messenger: BinaryMessenger) {
        val appCtx = context.applicationContext
        EventChannel(messenger, CHANNEL_NAME).setStreamHandler(object : EventChannel.StreamHandler {
            private var sensorManager: SensorManager? = null
            private var listener: SensorEventListener? = null

            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                if (events == null) return
                val sm = appCtx.getSystemService(Context.SENSOR_SERVICE) as? SensorManager ?: return
                val sensor = sm.getDefaultSensor(Sensor.TYPE_GRAVITY)
                    ?: sm.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
                    ?: return

                var fx = 0f
                var fy = 0f
                var initialized = false
                var lastSentX = 0f
                var lastSentY = 0f
                var lastTs = 0L

                val l = object : SensorEventListener {
                    override fun onSensorChanged(event: SensorEvent?) {
                        val values = event?.values ?: return
                        if (values.size < 2) return
                        val now = event.timestamp
                        if (now - lastTs < MIN_INTERVAL_NS) return

                        // 将手机重力分量归一化至 [-1, 1]（默认竖屏手持略微前倾约 35° 为中性原点）
                        val rawX = (-values[0] / 9.81f).coerceIn(-1f, 1f)
                        val rawY = ((values[1] - 5.2f) / 9.81f).coerceIn(-1f, 1f)

                        if (!initialized) {
                            fx = rawX
                            fy = rawY
                            initialized = true
                        } else {
                            fx += ALPHA * (rawX - fx)
                            fy += ALPHA * (rawY - fy)
                        }

                        if (abs(fx - lastSentX) >= MIN_DELTA || abs(fy - lastSentY) >= MIN_DELTA) {
                            lastSentX = fx
                            lastSentY = fy
                            lastTs = now
                            events.success(listOf(fx.toDouble(), fy.toDouble()))
                        }
                    }

                    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
                }

                sensorManager = sm
                listener = l
                runCatching {
                    sm.registerListener(l, sensor, SensorManager.SENSOR_DELAY_GAME)
                }
            }

            override fun onCancel(arguments: Any?) {
                val l = listener
                if (l != null) {
                    runCatching { sensorManager?.unregisterListener(l) }
                }
                listener = null
                sensorManager = null
            }
        })
    }
}
