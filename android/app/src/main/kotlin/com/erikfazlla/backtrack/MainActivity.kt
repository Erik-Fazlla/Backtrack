package com.erikfazlla.backtrack

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var alerts: GuideAlerts? = null
    private var direction: PhoneDirection? = null
    private var chip: ChipGps? = null
    private var voice: Voice? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        alerts = GuideAlerts(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        direction = PhoneDirection(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        chip = ChipGps(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        voice = Voice(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "backtrack/terrain3d",
            Terrain3dFactory(flutterEngine.dartExecutor.binaryMessenger),
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        alerts?.dispose()
        alerts = null
        direction?.dispose()
        direction = null
        chip?.dispose()
        chip = null
        voice?.dispose()
        voice = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
