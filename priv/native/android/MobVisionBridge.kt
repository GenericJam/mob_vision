// mob_vision plugin — Android bridge (on-device OCR / text recognition).
//
// Runs ML Kit `text-recognition` on an image FILE — no camera, no activity
// work, no runtime permission. MobPluginBootstrap.registerAll() calls
// register() at startup and hands it the Activity (MobActivityAware). The
// native thunks (nativeRegister + the deliver hooks) are exported from the
// sibling zig NIF mob_vision_nif.zig.
//
// The file is decoded here and turned upright from its EXIF orientation, so
// word and line boxes are normalized to the image as displayed (the same frame
// iOS Vision reports in). Decoding runs on a worker thread; ML Kit's
// recognizer.process() is async and calls back on the main thread.
package io.mob.vision

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.graphics.Rect
import android.media.ExifInterface
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.Executors
import org.json.JSONObject

object MobVisionBridge : io.mob.plugin.MobActivityAware {
    private var activityRef: WeakReference<Activity>? = null
    private val decoder = Executors.newSingleThreadExecutor()

    @JvmStatic external fun nativeRegister()

    // {:vision, :text, binary}
    @JvmStatic external fun nativeDeliverVisionText(pid: Long, text: String)

    // {:vision, :error, binary}
    @JvmStatic external fun nativeDeliverVisionError(pid: Long, reason: String)

    // {:vision, :words | :lines, [%{text, box: %{x, y, w, h}, confidence}]}.
    // geom holds 5 floats per item: x, y, w, h (normalized, top-left), confidence.
    @JvmStatic external fun nativeDeliverVisionBoxes(
        pid: Long,
        tag: String,
        texts: Array<String>,
        geom: FloatArray,
    )

    @JvmStatic fun register() = nativeRegister()

    override fun setActivity(activity: Activity) {
        activityRef = WeakReference(activity)
    }

    // ── Recognize text in an image file ────────────────────────────────────
    // Signature matches what the zig NIF calls: (JLjava/lang/String;)V.
    // reqJson is {"path", "languages", "words", "lines"}; languages are ignored
    // (the Latin recognizer reads English, French, ... without a hint).
    @JvmStatic
    fun recognize_text(
        pid: Long,
        reqJson: String,
    ) {
        if (activityRef?.get() == null) {
            nativeDeliverVisionError(pid, "no_activity")
            return
        }

        val req =
            try {
                JSONObject(reqJson)
            } catch (_: Throwable) {
                nativeDeliverVisionError(pid, "bad_request")
                return
            }
        val path = req.optString("path", "")
        if (path.isEmpty()) {
            nativeDeliverVisionError(pid, "bad_request")
            return
        }
        val wantWords = req.optBoolean("words", false)
        val wantLines = req.optBoolean("lines", false)

        decoder.execute {
            val bitmap =
                try {
                    decodeUpright(path)
                } catch (e: Throwable) {
                    null
                }
            if (bitmap == null) {
                nativeDeliverVisionError(pid, "no_image")
                return@execute
            }
            recognize(pid, bitmap, wantWords, wantLines)
        }
    }

    private fun recognize(
        pid: Long,
        bitmap: Bitmap,
        wantWords: Boolean,
        wantLines: Boolean,
    ) {
        val recognizer = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
        recognizer
            .process(InputImage.fromBitmap(bitmap, 0))
            .addOnSuccessListener { visionText ->
                nativeDeliverVisionText(pid, visionText.text)
                val w = bitmap.width.toFloat()
                val h = bitmap.height.toFloat()
                if (wantWords) {
                    val words = visionText.textBlocks.flatMap { b -> b.lines.flatMap { it.elements } }
                    deliverBoxes(pid, "words", words.map { Triple(it.text, it.boundingBox, it.confidence) }, w, h)
                }
                if (wantLines) {
                    val lines = visionText.textBlocks.flatMap { it.lines }
                    deliverBoxes(pid, "lines", lines.map { Triple(it.text, it.boundingBox, it.confidence) }, w, h)
                }
            }.addOnFailureListener { e ->
                nativeDeliverVisionError(pid, e.message ?: "recognition_failed")
            }.addOnCompleteListener {
                recognizer.close()
                bitmap.recycle()
            }
    }

    private fun deliverBoxes(
        pid: Long,
        tag: String,
        items: List<Triple<String, Rect?, Float>>,
        width: Float,
        height: Float,
    ) {
        val kept = items.filter { it.second != null }
        val texts = Array(kept.size) { kept[it].first }
        val geom = FloatArray(kept.size * 5)
        kept.forEachIndexed { i, (_, r, conf) ->
            val box = r!!
            val x0 = (box.left / width).coerceIn(0f, 1f)
            val y0 = (box.top / height).coerceIn(0f, 1f)
            val x1 = (box.right / width).coerceIn(0f, 1f)
            val y1 = (box.bottom / height).coerceIn(0f, 1f)
            geom[i * 5] = x0
            geom[i * 5 + 1] = y0
            geom[i * 5 + 2] = x1 - x0
            geom[i * 5 + 3] = y1 - y0
            geom[i * 5 + 4] = conf.coerceIn(0f, 1f)
        }
        nativeDeliverVisionBoxes(pid, tag, texts, geom)
    }

    // The file's pixels turned to the orientation its EXIF tag says it is
    // displayed in. Null when the file can't be decoded.
    private fun decodeUpright(path: String): Bitmap? {
        val file = File(path)
        if (!file.exists() || !file.canRead()) return null
        val raw = BitmapFactory.decodeFile(path) ?: return null
        val orientation =
            try {
                ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
            } catch (_: Throwable) {
                ExifInterface.ORIENTATION_NORMAL
            }
        val m = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> m.setScale(-1f, 1f)
            ExifInterface.ORIENTATION_ROTATE_180 -> m.setRotate(180f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> m.setScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                m.setRotate(90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_90 -> m.setRotate(90f)
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                m.setRotate(-90f)
                m.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_ROTATE_270 -> m.setRotate(-90f)
            else -> return raw
        }
        val upright = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, m, true)
        if (upright !== raw) raw.recycle()
        return upright
    }
}
