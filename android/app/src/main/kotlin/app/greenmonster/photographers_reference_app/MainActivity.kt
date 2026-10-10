package app.greenmonster.photographers_reference_app

import android.content.Context
import android.content.ContentValues
import android.content.pm.PackageManager
import android.graphics.Rect
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Size
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.PI
import kotlin.math.atan
import java.io.File

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "refma/camera_capabilities",
        ).setMethodCallHandler { call, result ->
            if (call.method == "getModuleCalibrations") {
                result.success(readCameraCalibrations())
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "refma/camera_export",
        ).setMethodCallHandler { call, result ->
            if (call.method != "saveImageToPhoneGallery") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = (call.arguments as? Map<*, *>)?.get("path") as? String
            if (path.isNullOrBlank() || !File(path).isFile) {
                result.error("source_unavailable", "The temporary camera frame is unavailable.", null)
                return@setMethodCallHandler
            }
            try {
                saveImageToGallery(path)
                result.success(true)
            } catch (error: SecurityException) {
                result.error("permission_denied", "Allow Refma to add images to your photo gallery.", null)
            } catch (error: java.io.IOException) {
                result.error("insufficient_storage", "The phone gallery could not store this image.", null)
            } catch (error: Exception) {
                result.error("export_failed", error.message ?: "Could not save this image.", null)
            }
        }
    }

    /** Writes only the native camera file into MediaStore. Flutter overlay
     * widgets are never rasterized or supplied to this method. */
    @Throws(java.io.IOException::class, SecurityException::class)
    private fun saveImageToGallery(sourcePath: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
            checkSelfPermission(android.Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
        ) {
            throw SecurityException("Gallery write permission was not granted")
        }
        val source = File(sourcePath)
        val extension = source.extension.lowercase()
        val mime = when (extension) {
            "png" -> "image/png"
            "heic", "heif" -> "image/heic"
            "webp" -> "image/webp"
            else -> "image/jpeg"
        }
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "REFMA_${System.currentTimeMillis()}.$extension")
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Refma")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val resolver = contentResolver
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw java.io.IOException("Could not create a gallery destination")
        try {
            source.inputStream().use { input ->
                resolver.openOutputStream(uri)?.use { output -> input.copyTo(output) }
                    ?: throw java.io.IOException("Could not open a gallery destination")
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                values.clear()
                values.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
        } catch (error: Exception) {
            resolver.delete(uri, null, null)
            throw error
        }
    }

    /**
     * Uses Camera2 metadata for each real camera ID. No phone model lookup or
     * hard-coded focal table is involved: incomplete metadata is omitted so
     * Dart leaves that module explicitly uncalibrated.
     */
    private fun readCameraCalibrations(): List<Map<String, Any>> {
        val manager = getSystemService(Context.CAMERA_SERVICE) as CameraManager
        val cameraIds = try {
            manager.cameraIdList
        } catch (_: Exception) {
            return emptyList()
        }
        return cameraIds.mapNotNull { cameraId ->
            val characteristics = try {
                manager.getCameraCharacteristics(cameraId)
            } catch (_: Exception) {
                return@mapNotNull null
            }
            val sensor = characteristics.get(CameraCharacteristics.SENSOR_INFO_PHYSICAL_SIZE)
                ?: return@mapNotNull null
            val focals = characteristics.get(CameraCharacteristics.LENS_INFO_AVAILABLE_FOCAL_LENGTHS)
                ?.filter { it > 0f }
                ?.sorted()
                ?: return@mapNotNull null
            if (focals.isEmpty()) return@mapNotNull null

            // SENSOR_INFO_PHYSICAL_SIZE can include inactive pixels. Correct it
            // to the active array whenever Camera2 exposes both values.
            val active = characteristics.get(CameraCharacteristics.SENSOR_INFO_ACTIVE_ARRAY_SIZE)
            val pixelArray = characteristics.get(CameraCharacteristics.SENSOR_INFO_PIXEL_ARRAY_SIZE)
            val sensorWidth = activeSensorDimension(sensor.width, active, pixelArray, true)
            val sensorHeight = activeSensorDimension(sensor.height, active, pixelArray, false)
            if (sensorWidth <= 0.0 || sensorHeight <= 0.0) return@mapNotNull null

            val minimumFocal = focals.first().toDouble()
            val maximumFocal = focals.last().toDouble()
            val horizontalDegrees = fieldOfViewDegrees(sensorWidth, minimumFocal)
            val verticalDegrees = fieldOfViewDegrees(sensorHeight, minimumFocal)
            if (horizontalDegrees <= 0.0 || verticalDegrees <= 0.0) return@mapNotNull null

            mapOf(
                "moduleName" to cameraId,
                "deviceModel" to "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}",
                "source" to "Camera2 SENSOR_INFO_PHYSICAL_SIZE + LENS_INFO_AVAILABLE_FOCAL_LENGTHS",
                "horizontalDegrees" to horizontalDegrees,
                "verticalDegrees" to verticalDegrees,
                // Full-frame (36 mm horizontal) equivalent derived from this
                // exact module's actual active sensor and focal range.
                "minimumEquivalentFocalLengthMm" to 36.0 * minimumFocal / sensorWidth,
                "maximumEquivalentFocalLengthMm" to 36.0 * maximumFocal / sensorWidth,
            )
        }
    }

    private fun activeSensorDimension(
        physicalSize: Float,
        active: Rect?,
        pixelArray: Size?,
        horizontal: Boolean,
    ): Double {
        val activePixels = if (horizontal) active?.width() else active?.height()
        val fullPixels = if (horizontal) pixelArray?.width else pixelArray?.height
        val fraction = if (activePixels != null && fullPixels != null && fullPixels > 0) {
            activePixels.toDouble() / fullPixels.toDouble()
        } else {
            1.0
        }
        return physicalSize.toDouble() * fraction
    }

    private fun fieldOfViewDegrees(sensorDimensionMm: Double, focalMm: Double): Double =
        2.0 * atan(sensorDimensionMm / (2.0 * focalMm)) * 180.0 / PI
}
