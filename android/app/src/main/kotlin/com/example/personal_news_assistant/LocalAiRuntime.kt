package com.example.personal_news_assistant

import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process as AndroidProcess
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.Future

internal class LocalAiRuntime(
    context: Context,
    messenger: BinaryMessenger,
) {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { task ->
        Thread {
            AndroidProcess.setThreadPriority(AndroidProcess.THREAD_PRIORITY_BACKGROUND)
            task.run()
        }
    }
    private val timeoutMs = 120_000L
    private val channel = MethodChannel(messenger, "velion/on_device_ai")
    private val events = EventChannel(messenger, "velion/on_device_ai_stream")
    private var sink: EventChannel.EventSink? = null
    private val nativeDir = File(app.applicationInfo.nativeLibraryDir)
    private val executable = File(nativeDir, "libvelion_completion.so")
    private val modelAsset = "qwen3.5-0.8b-q4_k_m.gguf"
    private val available = Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
        executable.canExecute() &&
        (app.assets.list("")?.contains(modelAsset) == true)

    private class Request(val id: String, val result: MethodChannel.Result) {
        @Volatile var cancelled = false
        var process: Process? = null
        var task: Future<*>? = null
        lateinit var deadline: Runnable

        @Synchronized
        fun start(builder: ProcessBuilder): Process? {
            if (cancelled) return null
            return builder.start().also { process = it }
        }

        @Synchronized
        fun cancel() {
            cancelled = true
            process?.destroyForcibly()
            task?.cancel(true)
        }
    }

    private var active: Request? = null

    init {
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink?) {
                sink = eventSink
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "available" -> result.success(available)
                "generate" -> {
                    val id = call.argument<String>("id")
                    val prompt = call.argument<String>("prompt")
                    if (id == null || prompt.isNullOrBlank()) {
                        result.error("bad_request", "A prompt is required.", null)
                    } else {
                        generate(id, prompt, call.argument<Boolean>("stream") == true, call.argument<String>("jsonSchema"), result)
                    }
                }
                "cancel" -> {
                    if (active?.id == call.arguments) cancelActive()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun generate(id: String, prompt: String, streaming: Boolean, jsonSchema: String?, result: MethodChannel.Result) {
        if (!available) {
            result.error("unavailable", "On-device AI requires ARM64 Android 9 or newer.", null)
            return
        }
        if (active != null) {
            result.error("busy", "On-device AI is already working on another request.", null)
            return
        }
        val request = Request(id, result)
        active = request
        request.deadline = Runnable { cancelActive("The on-device request timed out.") }
        main.postDelayed(request.deadline, timeoutMs)
        request.task = worker.submit {
            var promptFile: File? = null
            var errorFile: File? = null
            try {
                val model = prepareModel(request)
                if (request.cancelled) return@submit
                promptFile = File.createTempFile("velion-prompt-", ".txt", app.cacheDir)
                promptFile.writeText(prompt)
                errorFile = File.createTempFile("velion-runtime-", ".log", app.cacheDir)
                val command = mutableListOf(
                    executable.absolutePath,
                    "-m", model.absolutePath,
                    "-f", promptFile.absolutePath,
                    "--no-display-prompt", "--no-conversation", "--no-warmup",
                    "--simple-io", "-c", "4096", "-n", "256", "-t", "2", "-tb", "2",
                    "-ngl", "0", "--temp", "0.25", "--no-perf",
                )
                if (jsonSchema != null) command.addAll(listOf("--json-schema", jsonSchema))
                val builder = ProcessBuilder(command).redirectError(errorFile)
                builder.environment()["LD_LIBRARY_PATH"] = nativeDir.absolutePath
                val process = request.start(builder) ?: return@submit
                process.outputStream.close()
                val answer = process.inputStream.bufferedReader().use { reader ->
                    val buffer = CharArray(256)
                    val output = StringBuilder()
                    while (!request.cancelled) {
                        val count = reader.read(buffer)
                        if (count < 0) break
                        val chunk = String(buffer, 0, count)
                        output.append(chunk)
                        if (streaming) main.post {
                            if (active === request) sink?.success(mapOf("id" to id, "text" to chunk))
                        }
                    }
                    output.toString()
                }
                if (process.waitFor() != 0) {
                    val diagnostic = errorFile.bufferedReader().useLines { it.take(10).joinToString("\n") }
                    Log.w("VelionLocalAi", diagnostic)
                    error("Model generation failed.")
                }
                main.post {
                    if (finish(request)) result.success(answer)
                }
            } catch (exception: Exception) {
                if (!request.cancelled) {
                    Log.w("VelionLocalAi", "Local inference failed", exception)
                    main.post {
                        if (finish(request)) {
                            result.error(
                                "generation_failed",
                                "On-device AI could not finish. Check available storage and try again.",
                                null,
                            )
                        }
                    }
                }
            } finally {
                promptFile?.delete()
                errorFile?.delete()
            }
        }
    }

    private fun prepareModel(request: Request): File {
        val dir = File(app.noBackupFilesDir, "local-ai")
        check(dir.isDirectory || dir.mkdirs()) { "Cannot create model directory." }
        val model = File(dir, modelAsset)
        val expectedSize = app.assets.openFd(modelAsset).use { it.length }
        if (model.length() == expectedSize) return model
        val partial = File(dir, "$modelAsset.partial")
        try {
            app.assets.open(modelAsset).use { input ->
                partial.outputStream().buffered().use { output ->
                    val buffer = ByteArray(256 * 1024)
                    while (!request.cancelled) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                    }
                }
            }
            check(!request.cancelled && partial.length() == expectedSize)
            check(partial.renameTo(model)) { "Cannot finalize model file." }
            return model
        } finally {
            partial.delete()
        }
    }

    private fun finish(request: Request): Boolean {
        if (active !== request) return false
        active = null
        main.removeCallbacks(request.deadline)
        return true
    }

    fun cancelActive(message: String = "On-device generation cancelled.") {
        val request = active ?: return
        request.cancel()
        if (finish(request)) request.result.error("cancelled", message, null)
    }

    fun close() {
        channel.setMethodCallHandler(null)
        events.setStreamHandler(null)
        sink = null
        cancelActive()
        worker.shutdownNow()
    }
}
