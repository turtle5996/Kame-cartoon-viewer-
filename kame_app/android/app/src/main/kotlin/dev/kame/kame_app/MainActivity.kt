package dev.kame.kame_app

import android.app.Activity
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Point
import android.hardware.SensorManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.view.OrientationEventListener
import android.view.Surface
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var foldableMonitor: FoldablePostureMonitor? = null
    private var orientationMode: String = "auto"
    private var lockedOrientation: Int = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
    private var hasLockedOrientation: Boolean = false
    private var isActivityResumed: Boolean = false
    private var orientationListener: OrientationEventListener? = null
    private val orientationHandler = Handler(Looper.getMainLooper())
    private var pendingSensorOrientation: Int? = null
    private var pendingOrientationRunnable: Runnable? = null
    private var lastSensorDegrees: Int = OrientationEventListener.ORIENTATION_UNKNOWN
    private var lastWideDisplay: Boolean? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        foldableMonitor?.detach()
        val monitor = FoldablePostureMonitor(this, this)
        foldableMonitor = monitor
        MethodChannel(engine.dartExecutor.binaryMessenger, "dev.kame/foldable").setMethodCallHandler { call, result ->
            when (call.method) {
                "getPostureState" -> result.success(monitor.currentSnapshotMap())
                else -> result.notImplemented()
            }
        }
        EventChannel(engine.dartExecutor.binaryMessenger, "dev.kame/foldable_events")
            .setStreamHandler(monitor)
        monitor.start()
        MethodChannel(engine.dartExecutor.binaryMessenger, "dev.kame/orientation").setMethodCallHandler { call, result ->
            when (call.method) {
                "setOrientationMode" -> {
                    val mode = call.argument<String>("mode") ?: "auto"
                    applyOrientationMode(mode)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(engine.dartExecutor.binaryMessenger, "dev.kame/storage").setMethodCallHandler { call, result ->
            when (call.method) {
                "smbShares", "smbConnect" -> {
                    @Suppress("UNCHECKED_CAST") val args = call.arguments as? Map<String, Any?> ?: emptyMap()
                    Thread {
                        try { val value = if (call.method == "smbShares") LocalSmb.shares(args) else LocalSmb.connect(args, filesDir)
                            runOnUiThread { result.success(value) }
                        } catch (e: Exception) { runOnUiThread { result.error("smb", "SMB 연결 실패: ${e.message}", null) } }
                    }.start()
                }
                "pickFolder" -> {
                    if (pending != null) { result.error("busy", "폴더 선택 중입니다", null) }
                    else {
                        pending = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or Intent.FLAG_GRANT_PREFIX_URI_PERMISSION)
                        startActivityForResult(intent, 7001)
                    }
                }
                "refresh" -> {
                    val uri = call.argument<String>("uri")
                    val path = call.argument<String>("path")
                    if (uri == null || path == null) result.error("input", "폴더 정보 없음", null)
                    else sync(Uri.parse(uri), File(path), result, null)
                }
                else -> result.notImplemented()
            }
        }
    }
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7001) return
        val result = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) { result.success(null); return }
        try {
            contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
            val id = MessageDigest.getInstance("SHA-256").digest(uri.toString().toByteArray()).joinToString("") { "%02x".format(it) }
            val root = DocumentsContract.buildDocumentUriUsingTree(uri, DocumentsContract.getTreeDocumentId(uri))
            var name = "폰 서재"
            contentResolver.query(root, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)?.use { if(it.moveToFirst()) name = it.getString(0) }
            val dest = File(filesDir, "libraries/$id")
            sync(uri, dest, result, mapOf("id" to id, "name" to name, "path" to dest.path, "uri" to uri.toString()))
        } catch (e: Exception) { result.error("permission", "폴더 권한을 다시 연결하세요: ${e.message}", null) }
    }
    private fun sync(tree: Uri, dest: File, result: MethodChannel.Result, value: Map<String, String>?) {
        Thread {
            try {
                val staging = File(dest.parentFile, "${dest.name}.staging")
                staging.deleteRecursively(); staging.mkdirs()
                fun copy(documentId: String, folder: File) {
                    val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, documentId)
                    contentResolver.query(children, arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME, DocumentsContract.Document.COLUMN_MIME_TYPE), null, null, null)?.use { cursor ->
                        while (cursor.moveToNext()) {
                            val id = cursor.getString(0) ?: continue
                            val rawName = cursor.getString(1) ?: continue
                            val mime = cursor.getString(2) ?: ""
                            if (rawName == "." || rawName == ".." || rawName.contains('/') || rawName.contains('\\')) continue
                            if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                                val target = File(folder, rawName)
                                target.mkdirs()
                                copy(id, target)
                            } else {
                                val ext = rawName.substringAfterLast('.', "").lowercase()
                                val supported = ext in listOf("cbz", "zip", "epub", "pdf", "txt", "jpg", "jpeg", "png", "webp", "gif", "bmp")
                                val epubMime = mime.equals("application/epub+zip", ignoreCase = true)
                                if (supported || epubMime) {
                                    val safeName = if (supported) rawName else "$rawName.epub"
                                    val target = File(folder, safeName)
                                    val uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
                                    val input = contentResolver.openInputStream(uri) ?: throw Exception("파일 접근 실패")
                                    input.use { source -> target.outputStream().use { source.copyTo(it) } }
                                }
                            }
                        }
                    } ?: throw Exception("폴더 접근 실패")
                }
                copy(DocumentsContract.getTreeDocumentId(tree), staging)
                val old = File(dest.parentFile, "${dest.name}.old")
                old.deleteRecursively()
                if (dest.exists() && !dest.renameTo(old)) throw Exception("기존 사본 보존 실패")
                if (!staging.renameTo(dest)) { old.renameTo(dest); throw Exception("사본 저장 실패") }
                old.deleteRecursively()
                runOnUiThread { result.success(value) }
            } catch (e: Exception) { runOnUiThread { result.error("storage", "폴더 복사 실패 · 여유 공간과 접근 권한을 확인하세요: ${e.message}", null) } }
        }.start()
    }

    override fun onResume() {
        super.onResume()
        isActivityResumed = true
        if (orientationMode == "auto") {
            val listener = ensureOrientationListener()
            if (listener.canDetectOrientation()) {
                listener.enable()
            }
        } else {
            enforceLockedOrientation()
        }
    }

    override fun onPause() {
        isActivityResumed = false
        cancelPendingSensorOrientation()
        orientationListener?.disable()
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && orientationMode != "auto") {
            enforceLockedOrientation()
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        foldableMonitor?.onConfigurationChanged()
        val nowWide = newConfig.smallestScreenWidthDp >= 550
        val foldedFromWide = lastWideDisplay == true && !nowWide
        lastWideDisplay = nowWide
        if (orientationMode != "auto") {
            enforceLockedOrientation()
        } else if (foldedFromWide) {
            resyncAutoOrientationForDisplay(preferPortraitOnFold = true)
        }
    }

    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        foldableMonitor?.onConfigurationChanged()
    }

    override fun onDestroy() {
        foldableMonitor?.detach()
        foldableMonitor = null
        cancelPendingSensorOrientation()
        orientationListener?.disable()
        super.onDestroy()
    }

    private fun currentDisplayRotation(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display?.rotation ?: Surface.ROTATION_0
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.rotation
        }
    }

    private fun currentPhysicalDisplaySize(): Pair<Int, Int> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = windowManager.maximumWindowMetrics.bounds
            bounds.width() to bounds.height()
        } else {
            val point = Point()
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay.getRealSize(point)
            point.x to point.y
        }
    }

    private fun isLandscapeNatural(): Boolean {
        val rotation = currentDisplayRotation()
        val (w, h) = currentPhysicalDisplaySize()
        if (w <= 0 || h <= 0 || w == h) {
            val configOrientation = resources.configuration.orientation
            return ((rotation == Surface.ROTATION_0 || rotation == Surface.ROTATION_180) &&
                configOrientation == Configuration.ORIENTATION_LANDSCAPE) ||
                ((rotation == Surface.ROTATION_90 || rotation == Surface.ROTATION_270) &&
                    configOrientation == Configuration.ORIENTATION_PORTRAIT)
        }
        val displayIsLandscape = w > h
        return ((rotation == Surface.ROTATION_0 || rotation == Surface.ROTATION_180) && displayIsLandscape) ||
            ((rotation == Surface.ROTATION_90 || rotation == Surface.ROTATION_270) && !displayIsLandscape)
    }

    private fun currentDisplayOrientation(): Int {
        val rotation = currentDisplayRotation()
        return if (isLandscapeNatural()) {
            when (rotation) {
                Surface.ROTATION_0 -> ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
                Surface.ROTATION_180 -> ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
                else -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            }
        } else {
            when (rotation) {
                Surface.ROTATION_90 -> ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
                Surface.ROTATION_270 -> ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
                else -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            }
        }
    }

    private fun sensorTargetFor(orientation: Int): Int? {
        if (orientation == OrientationEventListener.ORIENTATION_UNKNOWN) return null
        val adjusted = if (isLandscapeNatural()) (orientation + 270) % 360 else orientation
        return when {
            adjusted >= 330 || adjusted <= 30 -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            adjusted in 240..300 -> ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
            adjusted in 60..120 -> ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
            // 150..210 is 180-degree upside-down (blocked); other bands are hysteresis deadzones
            else -> null
        }
    }

    private fun resyncAutoOrientationForDisplay(preferPortraitOnFold: Boolean) {
        if (orientationMode != "auto") return
        cancelPendingSensorOrientation()
        val sensorTarget = sensorTargetFor(lastSensorDegrees)
        if (sensorTarget != null) {
            setHardOrientation(sensorTarget)
            return
        }
        if (preferPortraitOnFold && !isLandscapeNatural()) {
            setHardOrientation(ActivityInfo.SCREEN_ORIENTATION_PORTRAIT)
            return
        }
        if (requestedOrientation != ActivityInfo.SCREEN_ORIENTATION_PORTRAIT &&
            requestedOrientation != ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE &&
            requestedOrientation != ActivityInfo.SCREEN_ORIENTATION_REVERSE_LANDSCAPE
        ) {
            setHardOrientation(currentDisplayOrientation())
        }
    }

    private fun setHardOrientation(value: Int) {
        try {
            if (requestedOrientation != value) {
                requestedOrientation = value
            }
        } catch (_: Exception) {
        }
    }

    private fun enforceLockedOrientation() {
        if (orientationMode != "auto") {
            setHardOrientation(lockedOrientation)
        }
    }

    private fun cancelPendingSensorOrientation() {
        pendingOrientationRunnable?.let { orientationHandler.removeCallbacks(it) }
        pendingOrientationRunnable = null
        pendingSensorOrientation = null
    }

    private fun ensureOrientationListener(): OrientationEventListener {
        orientationListener?.let { return it }
        val listener = object : OrientationEventListener(this, SensorManager.SENSOR_DELAY_NORMAL) {
            override fun onOrientationChanged(orientation: Int) {
                lastSensorDegrees = orientation
                if (orientationMode != "auto" || !isActivityResumed) return
                val target = sensorTargetFor(orientation)
                if (target == null) {
                    cancelPendingSensorOrientation()
                    return
                }
                if (requestedOrientation == target) {
                    cancelPendingSensorOrientation()
                    return
                }
                if (pendingSensorOrientation == target) return
                cancelPendingSensorOrientation()
                pendingSensorOrientation = target
                val runnable = Runnable {
                    pendingSensorOrientation = null
                    pendingOrientationRunnable = null
                    if (orientationMode == "auto" && isActivityResumed) {
                        setHardOrientation(target)
                    }
                }
                pendingOrientationRunnable = runnable
                orientationHandler.postDelayed(runnable, 220L)
            }
        }
        orientationListener = listener
        return listener
    }

    private fun applyOrientationMode(rawMode: String) {
        val normalized = when (rawMode) {
            "locked", "portrait", "landscape" -> rawMode
            else -> "auto"
        }
        val wasAuto = orientationMode == "auto"
        orientationMode = normalized
        cancelPendingSensorOrientation()
        lastWideDisplay = resources.configuration.smallestScreenWidthDp >= 550

        if (normalized == "auto") {
            hasLockedOrientation = false
            val listener = ensureOrientationListener()
            if (listener.canDetectOrientation()) {
                resyncAutoOrientationForDisplay(
                    preferPortraitOnFold = resources.configuration.smallestScreenWidthDp < 550,
                )
                if (isActivityResumed) {
                    listener.enable()
                }
            } else {
                setHardOrientation(ActivityInfo.SCREEN_ORIENTATION_USER)
            }
            return
        }

        orientationListener?.disable()
        lockedOrientation = when (normalized) {
            "portrait" -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            "landscape" -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            else -> {
                if (wasAuto || !hasLockedOrientation) {
                    currentDisplayOrientation()
                } else {
                    lockedOrientation
                }
            }
        }
        hasLockedOrientation = true
        enforceLockedOrientation()
    }
}
