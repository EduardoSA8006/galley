package online.eduardoalves.galleybench.flutter_epub_viewer

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "galleybench/launch")
            .setMethodCallHandler { call, result ->
                if (call.method == "launchArgs") {
                    result.success(
                        mapOf(
                            "book" to intent.getStringExtra("book"),
                            "mode" to intent.getStringExtra("mode"),
                            "autoOpen" to intent.getBooleanExtra("autoOpen", false),
                            "filesDir" to getExternalFilesDir(null)?.absolutePath,
                        ),
                    )
                } else {
                    result.notImplemented()
                }
            }
    }
}
