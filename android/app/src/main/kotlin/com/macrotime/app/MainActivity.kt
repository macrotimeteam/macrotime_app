package com.macrotime.app

import android.net.Uri
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs
import kotlin.math.min

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "macrotime/food_vision")
            .setMethodCallHandler { call, result ->
                val path = call.argument<String>("path")
                if (call.method != "inspect" || call.argument<Boolean>("schedule") != true) {
                    result.notImplemented()
                } else if (path == null) {
                    result.error("unreadable_photo", null, null)
                } else {
                    readSchedule(path, result)
                }
            }
    }

    private fun readSchedule(path: String, result: MethodChannel.Result) {
        val image = try {
            InputImage.fromFilePath(this, Uri.fromFile(File(path)))
        } catch (_: Exception) {
            result.error("unreadable_photo", null, null)
            return
        }
        val reader = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        reader.process(image)
            .addOnSuccessListener { text ->
                val lines = text.textBlocks.flatMap { it.lines }.filter { it.boundingBox != null }
                val rows = mutableListOf<MutableList<Text.Line>>()
                for (line in lines.sortedBy { it.boundingBox!!.centerY() }) {
                    val box = line.boundingBox!!
                    val row = rows.lastOrNull()
                    val anchor = row?.first()?.boundingBox
                    if (row != null && anchor != null &&
                        abs(anchor.centerY() - box.centerY()) <=
                            min(anchor.height(), box.height()) / 2
                    ) {
                        row.add(line)
                    } else {
                        rows.add(mutableListOf(line))
                    }
                }
                result.success(mapOf("lines" to rows.map { row ->
                    row.sortedBy { it.boundingBox!!.left }.joinToString(" | ") { it.text }
                }))
            }
            .addOnFailureListener { result.error("unreadable_photo", null, null) }
            .addOnCompleteListener { reader.close() }
    }
}
