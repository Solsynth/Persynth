// Merge into android/app/src/main/kotlin/dev/solsynth/pet/MainActivity.kt
package dev.solsynth.pet

import dev.solsynth.pet.personad.PersonadBridge
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "snya/personad")
            .setMethodCallHandler(PersonadBridge(applicationContext))
    }
}
