package com.example.personal_news_assistant

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var localAi: LocalAiRuntime? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        localAi = LocalAiRuntime(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        localAi?.close()
        localAi = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onStop() {
        localAi?.cancelActive()
        super.onStop()
    }
}
