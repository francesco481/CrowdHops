package com.example.crowdhops

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The phone's sensors for the Dart side, with no radio of its own:
 * 1) GPS through Android LocationManager (GPS_PROVIDER, no internet needed),
 *    as `gnss` events on [EVENT_CHANNEL];
 * 2) the compass heading, as a separate stream ([headingStream]).
 * The Bluetooth links of the mesh are in MeshV1Ble.kt.
 */
class MeshTransportPlugin(
    private val activity: Activity
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        const val METHOD_CHANNEL = "crowdhops/mesh_transport"
        const val EVENT_CHANNEL = "crowdhops/mesh_events"
        // The instance that holds the GPS listener (see MeshV1Ble.active).
        private var active: MeshTransportPlugin? = null
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var eventSink: EventChannel.EventSink? = null

    private var locationManager: LocationManager? = null
    private var magneticDeclination: Float? = null
    val headingStream: EventChannel.StreamHandler = CompassHeadingStream(activity) {
        magneticDeclination
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startGnss" -> {
                startGnss()
                result.success(null)
            }
            "stopGnss" -> {
                try {
                    locationManager?.removeUpdates(locationListener)
                } catch (_: Throwable) {}
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Stops the GPS and the compass. Called when the Flutter engine goes away,
     *  so a closed app does not keep the GPS on. */
    fun shutdown() {
        try {
            locationManager?.removeUpdates(locationListener)
        } catch (_: Throwable) {}
        headingStream.onCancel(null)
        mainHandler.removeCallbacksAndMessages(null)
        eventSink = null
        if (active === this) active = null
    }

    @SuppressLint("MissingPermission")
    private fun startGnss() {
        active?.takeIf { it !== this }?.shutdown()
        active = this
        locationManager = activity.getSystemService(Context.LOCATION_SERVICE) as? LocationManager
        val lm = locationManager ?: return
        try {
            lm.requestLocationUpdates(LocationManager.GPS_PROVIDER, 1000L, 1f, locationListener)
            val last = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
            if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER) &&
                last != null && System.currentTimeMillis() - last.time in 0L..30_000L
            ) {
                locationListener.onLocationChanged(last)
            }
        } catch (_: Throwable) {}
    }

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            magneticDeclination = GeomagneticField(
                location.latitude.toFloat(),
                location.longitude.toFloat(),
                location.altitude.toFloat(),
                location.time
            ).declination
            emitEvent(mapOf("kind" to "gnss", "lat" to location.latitude, "lng" to location.longitude))
        }

        override fun onProviderDisabled(provider: String) {
            magneticDeclination = null
            emitEvent(mapOf("kind" to "gnss"))
        }

        @Deprecated("Deprecated in API 29")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }

    private fun emitEvent(payload: Map<String, Any>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }
}

private class CompassHeadingStream(
    private val activity: Activity,
    private val declination: () -> Float?
) : EventChannel.StreamHandler, SensorEventListener {
    private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val rotation = FloatArray(9)
    private val screenRotation = FloatArray(9)
    private val orientation = FloatArray(3)
    private var sink: EventChannel.EventSink? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        val sensor = sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            ?: sensors.getDefaultSensor(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR)
        if (sensor == null || !sensors.registerListener(this, sensor, 60_000)) {
            events?.error("heading_unavailable", "No compass sensor", null)
            return
        }
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sensors.unregisterListener(this)
        sink = null
    }

    @Suppress("DEPRECATION")
    override fun onSensorChanged(event: SensorEvent) {
        val correction = declination()
        if (correction == null || event.accuracy == SensorManager.SENSOR_STATUS_UNRELIABLE) {
            sink?.success(null)
            return
        }

        SensorManager.getRotationMatrixFromVector(rotation, event.values)
        val (x, y) = when (activity.windowManager.defaultDisplay.rotation) {
            Surface.ROTATION_90 -> SensorManager.AXIS_Y to SensorManager.AXIS_MINUS_X
            Surface.ROTATION_180 -> SensorManager.AXIS_MINUS_X to SensorManager.AXIS_MINUS_Y
            Surface.ROTATION_270 -> SensorManager.AXIS_MINUS_Y to SensorManager.AXIS_X
            else -> SensorManager.AXIS_X to SensorManager.AXIS_Y
        }
        SensorManager.remapCoordinateSystem(rotation, x, y, screenRotation)
        SensorManager.getOrientation(screenRotation, orientation)
        val heading = Math.toDegrees(orientation[0].toDouble()) + correction
        sink?.success((heading + 360.0) % 360.0)
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit
}
