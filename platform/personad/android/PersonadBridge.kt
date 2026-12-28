// PROTOTYPE — copy into android/app/src/main/kotlin/dev/solsynth/pet/personad/
// after building personadmobile.aar. See ../README.md for wiring steps.
package dev.solsynth.pet.personad

import android.content.Context
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter <-> personad method channel (`snya/personad`).
 *
 * Add to MainActivity.configureFlutterEngine:
 *
 *   MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "snya/personad")
 *     .setMethodCallHandler(PersonadBridge(applicationContext))
 */
class PersonadBridge(private val context: Context) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                PersonadService.start(context)
                result.success(true)
            }
            "stop" -> {
                PersonadService.stop(context)
                result.success(true)
            }
            "runtime" -> result.success(PersonadNative.runtimeJson())
            "status" -> result.success(PersonadNative.statusJson())
            else -> result.notImplemented()
        }
    }
}
