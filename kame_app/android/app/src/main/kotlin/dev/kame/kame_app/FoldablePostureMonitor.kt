package dev.kame.kame_app

import android.app.Activity
import android.os.Build
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import androidx.window.layout.FoldingFeature
import androidx.window.layout.WindowInfoTracker
import androidx.window.layout.WindowLayoutInfo
import androidx.window.layout.WindowMetricsCalculator
import io.flutter.plugin.common.EventChannel
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/**
 * Event-driven foldable posture monitor built on Jetpack WindowManager.
 *
 * - Collects WindowInfoTracker.windowLayoutInfo inside repeatOnLifecycle(STARTED)
 *   so background states never consume CPU or leak Activity context.
 * - Uses hybrid classification (WindowSizeClass width dp + FoldingFeature) so
 *   split-screen / pop-up windows (< 600dp) fall back to the compact (folded)
 *   profile instead of squeezing unfolded multi-column layouts.
 * - Debounces rapid fold/unfold bursts to prevent UI flicker.
 */
class FoldablePostureMonitor(
    private val activity: Activity,
    private val lifecycleOwner: LifecycleOwner,
) : EventChannel.StreamHandler {

    data class PostureSnapshot(
        val effectivePosture: String,
        val hasFoldingFeature: Boolean,
        val foldingState: String,
        val isSeparating: Boolean,
        val foldingOrientation: String,
        val windowWidthDp: Double,
        val windowHeightDp: Double,
        val windowSizeClass: String,
        val isInMultiWindow: Boolean,
        val narrowMultiWindowOverride: Boolean,
    ) {
        fun toMap(): Map<String, Any> = mapOf(
            "effectivePosture" to effectivePosture,
            "hasFoldingFeature" to hasFoldingFeature,
            "foldingState" to foldingState,
            "isSeparating" to isSeparating,
            "foldingOrientation" to foldingOrientation,
            "windowWidthDp" to windowWidthDp,
            "windowHeightDp" to windowHeightDp,
            "windowSizeClass" to windowSizeClass,
            "isInMultiWindow" to isInMultiWindow,
            "narrowMultiWindowOverride" to narrowMultiWindowOverride,
        )
    }

    companion object {
        private const val COMPACT_WIDTH_BREAKPOINT_DP = 600.0
        private const val EXPANDED_WIDTH_BREAKPOINT_DP = 840.0
        private const val WIDE_INNER_MIN_HEIGHT_DP = 500.0
        private const val DEBOUNCE_MS = 180L
    }

    private var eventSink: EventChannel.EventSink? = null
    private var collectionJob: Job? = null
    private var latestLayoutInfo: WindowLayoutInfo? = null
    private var latestSnapshot: PostureSnapshot? = null
    private var lastEmittedSnapshot: PostureSnapshot? = null

    private val configTriggers = MutableSharedFlow<Unit>(
        extraBufferCapacity = 1,
        onBufferOverflow = BufferOverflow.DROP_OLDEST,
    )

    fun start() {
        if (collectionJob?.isActive == true) return
        collectionJob = lifecycleOwner.lifecycleScope.launch {
            lifecycleOwner.repeatOnLifecycle(Lifecycle.State.STARTED) {
                var pendingEmitJob: Job? = null
                combine(
                    WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity),
                    configTriggers.onStart { emit(Unit) },
                ) { layoutInfo, _ ->
                    latestLayoutInfo = layoutInfo
                    computeSnapshot(layoutInfo)
                }.collect { snapshot ->
                    latestSnapshot = snapshot
                    val sink = eventSink ?: return@collect
                    if (lastEmittedSnapshot == null) {
                        lastEmittedSnapshot = snapshot
                        sink.success(snapshot.toMap())
                    } else if (snapshot != lastEmittedSnapshot) {
                        pendingEmitJob?.cancel()
                        pendingEmitJob = launch {
                            delay(DEBOUNCE_MS)
                            val activeSink = eventSink ?: return@launch
                            if (snapshot != lastEmittedSnapshot) {
                                lastEmittedSnapshot = snapshot
                                activeSink.success(snapshot.toMap())
                            }
                        }
                    } else {
                        pendingEmitJob?.cancel()
                        pendingEmitJob = null
                    }
                }
            }
        }
    }

    fun onConfigurationChanged() {
        configTriggers.tryEmit(Unit)
    }

    fun currentSnapshotMap(): Map<String, Any> {
        val snapshot = latestSnapshot ?: computeSnapshot(latestLayoutInfo)
        latestSnapshot = snapshot
        return snapshot.toMap()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        lastEmittedSnapshot = null
        start()
        val initial = latestSnapshot ?: computeSnapshot(latestLayoutInfo)
        latestSnapshot = initial
        lastEmittedSnapshot = initial
        events?.success(initial.toMap())
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    fun detach() {
        eventSink = null
        collectionJob?.cancel()
        collectionJob = null
        lastEmittedSnapshot = null
    }

    private fun computeSnapshot(layoutInfo: WindowLayoutInfo?): PostureSnapshot {
        val bounds = WindowMetricsCalculator.getOrCreate()
            .computeCurrentWindowMetrics(activity)
            .bounds
        val density = activity.resources.displayMetrics.density.coerceAtLeast(1f).toDouble()
        val rawWidthDp = bounds.width() / density
        val rawHeightDp = bounds.height() / density
        // Round to whole dp so sub-pixel jitter does not cause duplicate events.
        val widthDp = rawWidthDp.roundToInt().toDouble()
        val heightDp = rawHeightDp.roundToInt().toDouble()

        val sizeClass = when {
            widthDp < COMPACT_WIDTH_BREAKPOINT_DP -> "compact"
            widthDp < EXPANDED_WIDTH_BREAKPOINT_DP -> "medium"
            else -> "expanded"
        }

        val inMultiWindow = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            activity.isInMultiWindowMode
        } else {
            false
        }

        val foldingFeature = layoutInfo
            ?.displayFeatures
            ?.filterIsInstance<FoldingFeature>()
            ?.firstOrNull()

        val hasFeature = foldingFeature != null
        val foldingState = when (foldingFeature?.state) {
            FoldingFeature.State.FLAT -> "flat"
            FoldingFeature.State.HALF_OPENED -> "half_opened"
            else -> "none"
        }
        val isSeparating = foldingFeature?.isSeparating == true
        val foldingOrientation = when (foldingFeature?.orientation) {
            FoldingFeature.Orientation.VERTICAL -> "vertical"
            FoldingFeature.Orientation.HORIZONTAL -> "horizontal"
            else -> "none"
        }

        // Hybrid rule: actual app window width (WindowSizeClass) takes priority over
        // physical FoldingFeature when the window is narrowed (split-screen / pop-up).
        val isCompactWidth = widthDp < COMPACT_WIDTH_BREAKPOINT_DP
        val narrowOverride = isCompactWidth && (hasFeature || inMultiWindow)
        val effectivePosture = when {
            isCompactWidth -> "folded"
            hasFeature -> "unfolded"
            heightDp >= WIDE_INNER_MIN_HEIGHT_DP -> "unfolded"
            else -> "folded"
        }

        return PostureSnapshot(
            effectivePosture = effectivePosture,
            hasFoldingFeature = hasFeature,
            foldingState = foldingState,
            isSeparating = isSeparating,
            foldingOrientation = foldingOrientation,
            windowWidthDp = widthDp,
            windowHeightDp = heightDp,
            windowSizeClass = sizeClass,
            isInMultiWindow = inMultiWindow,
            narrowMultiWindowOverride = narrowOverride,
        )
    }
}
