package com.dartnexuslab.meddayflow

import android.app.Activity
import android.content.pm.PackageManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Lightweight native OCR bridge for Android.
 *
 * Keeps zero third-party SDK dependencies and fails gracefully with a
 * structured error if on-device text recognition is unavailable on Android.
 */
class PrescriptionOcrHandler(private val activity: Activity) {

    fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "scanFromCamera" -> {
                val hasCamera = activity.packageManager.hasSystemFeature(
                    PackageManager.FEATURE_CAMERA_ANY
                )
                if (!hasCamera) {
                    result.error(
                        "OCR_UNAVAILABLE",
                        "Camera hardware is unavailable on this device.",
                        null
                    )
                    return
                }
                result.error(
                    "OCR_UNAVAILABLE",
                    "On-device bottle OCR requires Apple Vision on iOS; please enter bottle details manually on this Android build.",
                    null
                )
            }
            "scanFromGallery" -> {
                result.error(
                    "OCR_UNAVAILABLE",
                    "On-device bottle OCR requires Apple Vision on iOS; please enter bottle details manually on this Android build.",
                    null
                )
            }
            else -> result.notImplemented()
        }
    }
}
