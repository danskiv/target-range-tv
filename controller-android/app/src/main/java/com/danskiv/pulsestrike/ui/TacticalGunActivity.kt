package com.danskiv.pulsestrike.ui

import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.text.InputType
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.SeekBar
import android.widget.Switch
import android.widget.TextView
import com.danskiv.pulsestrike.haptic.HapticEngine
import com.danskiv.pulsestrike.math.AimMathEngine
import com.danskiv.pulsestrike.network.DiscoveryClient
import com.danskiv.pulsestrike.network.ProtocolV3
import com.danskiv.pulsestrike.network.PulseWsClient
import com.danskiv.pulsestrike.sensor.SensorTracker
import java.util.Locale
import java.util.UUID
import kotlin.math.roundToInt

/**
 * Stylized Neon Cyber Tactical Controller Activity (Portrait, Fullscreen, Keep-Screen-On).
 * Hosts Discovery/Connect view, Tactical Gun HUD view, and 5-Point Calibration overlay.
 */
class TacticalGunActivity : Activity(),
    SensorTracker.Listener,
    PulseWsClient.Listener {

    private val mainHandler = Handler(Looper.getMainLooper())
    private val prefs by lazy { getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE) }

    private lateinit var mathEngine: AimMathEngine
    private lateinit var sensorTracker: SensorTracker
    private lateinit var hapticEngine: HapticEngine
    private lateinit var discoveryClient: DiscoveryClient
    private lateinit var wsClient: PulseWsClient

    // Persistent identity & preferences
    private var deviceId: String = ""
    private var reconnectToken: String? = null
    private var accentColor: Int = Color.parseColor("#22D3EE")

    // Live session state
    private var isInHudView = false
    private var connState = PulseWsClient.ConnectionState.DISCONNECTED
    private var playerId: String? = null
    private var roomCode: String = ""
    private var roomState: String = "LOBBY"
    private var activeWeapon: String = "pistol"
    private var isFiring: Boolean = false
    private var shotSeq: Long = 0L
    private var lastTriggerDownMs: Long = 0L

    // Calibration state
    private var isCalibrating: Boolean = false
    private var calibStep: Int = 0
    private var calibTargetLabel: String = "CENTER"
    private var calibErrorHoldUntilMs: Long = 0L
    private var calibErrorClearRunnable: Runnable? = null

    // Root containers
    private lateinit var rootFrame: FrameLayout
    private lateinit var discoveryContainer: ScrollView
    private lateinit var hudRootContainer: FrameLayout
    private lateinit var calibOverlay: FrameLayout
    private lateinit var globalErrorBanner: TextView

    // Discovery views
    private lateinit var pilotNameInput: EditText
    private lateinit var discoveryListContainer: LinearLayout
    private lateinit var discoveryEmptyLabel: TextView
    private lateinit var qrUriInput: EditText
    private lateinit var manualIpPortInput: EditText
    private lateinit var manualRoomInput: EditText
    private lateinit var connectStatusText: TextView

    // HUD views
    private lateinit var pilotBadgeText: TextView
    private lateinit var roomRttText: TextView
    private lateinit var shieldText: TextView
    private lateinit var scoreText: TextView
    private lateinit var comboText: TextView
    private lateinit var calibStatusBadge: TextView
    private lateinit var btnCalibrate: Button
    private lateinit var weaponButtons: MutableMap<String, Button>
    private lateinit var ammoCountText: TextView
    private lateinit var reloadingBadge: TextView
    private lateinit var ammoProgressBar: ProgressBar
    private lateinit var btnOverdrive: Button
    private lateinit var tiltReloadBadge: TextView
    private lateinit var btnReload: Button
    private lateinit var fireTriggerBtn: Button
    private lateinit var aimTelemetryText: TextView

    // Calibration overlay views
    private lateinit var calibStepText: TextView
    private lateinit var calibLabelText: TextView
    private lateinit var calibMiniMap: CalibrationMiniMapView
    private lateinit var calibOverlayTriggerBtn: Button

    private var overdriveAnimator: ObjectAnimator? = null
    private var discoveredHosts: List<ProtocolV3.DiscoveredHost> = emptyList()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        loadPersistentIdentityAndSettings()

        hapticEngine = HapticEngine(this).apply {
            enabled = prefs.getBoolean(KEY_HAPTICS_ENABLED, true)
        }
        sensorTracker = SensorTracker(this, mathEngine, this)
        wsClient = PulseWsClient(this)
        discoveryClient = DiscoveryClient(this) { hosts ->
            mainHandler.post {
                discoveredHosts = hosts
                renderDiscoveredHosts()
            }
        }

        buildUi()
        setContentView(rootFrame)
        applyAccentTheme(accentColor)
        showDiscoveryView()

        if (!sensorTracker.hasSensor()) {
            connectStatusText.text = "Warning: No rotation vector sensor detected on device."
            connectStatusText.setTextColor(COLOR_DANGER)
        }
    }

    override fun onResume() {
        super.onResume()
        applyImmersiveMode()
        if (isInHudView) {
            sensorTracker.start()
        } else {
            discoveryClient.start()
        }
    }

    override fun onPause() {
        super.onPause()
        if (isFiring) {
            isFiring = false
            wsClient.sendFireStop(shotSeq)
            updateFireTriggerVisual(false)
        }
        if (isCalibrating) {
            isCalibrating = false
            calibOverlay.visibility = View.GONE
            mathEngine.resetCalibrationCapture()
            wsClient.sendCalibCancel("backgrounded")
        }
        sensorTracker.stop()
        discoveryClient.stop()
    }

    override fun onDestroy() {
        super.onDestroy()
        overdriveAnimator?.cancel()
        calibErrorClearRunnable?.let { mainHandler.removeCallbacks(it) }
        discoveryClient.stop()
        sensorTracker.stop()
        wsClient.shutdown()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyImmersiveMode()
        }
    }

    @Suppress("DEPRECATION")
    private fun applyImmersiveMode() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
            window.insetsController?.let { controller ->
                controller.hide(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
                controller.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            window.decorView.systemUiVisibility = (
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY
                    or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    or View.SYSTEM_UI_FLAG_FULLSCREEN
                )
        }
    }

    private fun loadPersistentIdentityAndSettings() {
        val storedId = prefs.getString(KEY_DEVICE_ID, null)
        deviceId = if (storedId.isNullOrBlank()) {
            UUID.randomUUID().toString().also {
                prefs.edit().putString(KEY_DEVICE_ID, it).apply()
            }
        } else {
            storedId
        }
        reconnectToken = prefs.getString(KEY_RECONNECT_TOKEN, null)

        val sens = prefs.getFloat(KEY_SENSITIVITY, AimMathEngine.DEFAULT_SENSITIVITY.toFloat()).toDouble()
        val dz = prefs.getFloat(KEY_DEADZONE_DEG, AimMathEngine.DEFAULT_DEADZONE_DEG.toFloat()).toDouble()
        val gamma = prefs.getFloat(KEY_CURVE_GAMMA, AimMathEngine.DEFAULT_CURVE_GAMMA.toFloat()).toDouble()
        val tiltReload = prefs.getBoolean(KEY_TILT_RELOAD, true)

        mathEngine = AimMathEngine(
            sensitivity = sens,
            deadzoneDeg = dz,
            curveGamma = gamma,
            tiltReloadEnabled = tiltReload
        )
        val savedCalib = prefs.getString(KEY_CALIB_JSON, null)
        if (!savedCalib.isNullOrBlank()) {
            mathEngine.importCalibrationJson(savedCalib)
        }
    }

    // --- SensorTracker.Listener ---

    override fun onAimSample(output: AimMathEngine.AimOutput) {
        wsClient.updateAim(output.nx, output.ny, output.rawQValid)
        mainHandler.post {
            if (isInHudView) {
                aimTelemetryText.text = String.format(
                    Locale.US,
                    "AIM %.2f, %.2f  |  ELEV %.0f°%s",
                    output.nx,
                    output.ny,
                    output.elevationDeg,
                    if (output.deadzoneLocked) " [LOCK]" else ""
                )
            }
        }
    }

    override fun onTiltReloadTriggered() {
        if (!isInHudView || isCalibrating) return
        wsClient.sendReload("tilt")
        hapticEngine.trigger("reload_done")
        mainHandler.post {
            tiltReloadBadge.text = "TILT: FIRED"
            tiltReloadBadge.setTextColor(accentColor)
            mainHandler.postDelayed({
                if (mathEngine.getSettings().tiltReloadEnabled) {
                    tiltReloadBadge.text = "TILT: ARMED"
                    tiltReloadBadge.setTextColor(COLOR_EMERALD)
                }
            }, 900L)
        }
    }

    // --- PulseWsClient.Listener ---

    override fun onConnectionStateChanged(state: PulseWsClient.ConnectionState, detail: String?) {
        mainHandler.post {
            connState = state
            when (state) {
                PulseWsClient.ConnectionState.DISCONNECTED -> {
                    if (isInHudView) {
                        connectStatusText.text = detail ?: "Disconnected from TV Host"
                        connectStatusText.setTextColor(COLOR_DANGER)
                        showDiscoveryView()
                    } else if (!detail.isNullOrBlank()) {
                        connectStatusText.text = detail
                        connectStatusText.setTextColor(COLOR_DANGER)
                    }
                }

                PulseWsClient.ConnectionState.CONNECTING -> {
                    connectStatusText.text = "Connecting to ${detail ?: "TV"}..."
                    connectStatusText.setTextColor(accentColor)
                }

                PulseWsClient.ConnectionState.CONNECTED -> {
                    connectStatusText.text = "Connected"
                    connectStatusText.setTextColor(COLOR_EMERALD)
                    showHudView()
                }

                PulseWsClient.ConnectionState.RECONNECTING -> {
                    roomRttText.text = detail ?: "RECONNECTING..."
                    roomRttText.setTextColor(COLOR_AMBER)
                }
            }
        }
    }

    override fun onTvMessage(message: ProtocolV3.TvMessage) {
        mainHandler.post {
            when (message) {
                is ProtocolV3.TvMessage.Welcome -> {
                    playerId = message.playerId
                    roomCode = message.roomCode
                    roomState = message.roomState
                    reconnectToken = message.reconnectToken
                    prefs.edit().putString(KEY_RECONNECT_TOKEN, message.reconnectToken).apply()

                    val parsedColor = try {
                        Color.parseColor(message.colorHex)
                    } catch (_: Exception) {
                        Color.parseColor("#22D3EE")
                    }
                    applyAccentTheme(parsedColor)
                    pilotBadgeText.text = "${message.playerId} · ${message.roomCode}"
                    pushCurrentSettingsToHost()
                }

                is ProtocolV3.TvMessage.StateSync -> {
                    roomState = message.state
                    if (message.state != "CALIBRATING" && isCalibrating) {
                        isCalibrating = false
                        calibOverlay.visibility = View.GONE
                    }
                }

                is ProtocolV3.TvMessage.HudSync -> {
                    activeWeapon = message.weapon
                    updateWeaponSelectorUi(message.weapon)
                    ammoCountText.text = "${message.ammo} / ${message.maxAmmo}"
                    ammoProgressBar.max = message.maxAmmo.coerceAtLeast(1)
                    ammoProgressBar.progress = message.ammo.coerceIn(0, ammoProgressBar.max)
                    reloadingBadge.visibility = if (message.reloading) View.VISIBLE else View.GONE
                    shieldText.text = "SHD ${message.shield}"
                    scoreText.text = "SCR ${message.score}"
                    comboText.text = "x${message.combo}"
                    updateOverdriveUi(message.overdrivePct)
                }

                is ProtocolV3.TvMessage.CalibPrompt -> {
                    calibStep = message.step.coerceIn(0, 4)
                    calibTargetLabel = message.label
                    isCalibrating = true
                    calibOverlay.visibility = View.VISIBLE
                    updateCalibrationOverlayUi()
                }

                is ProtocolV3.TvMessage.CalibResult -> {
                    isCalibrating = false
                    calibOverlay.visibility = View.GONE
                    if (message.ok) {
                        mathEngine.exportCalibrationJson()?.let { json ->
                            prefs.edit().putString(KEY_CALIB_JSON, json).apply()
                        }
                        updateCalibStatusBadge()
                        hapticEngine.trigger("reload_done")
                    } else {
                        showPersistentErrorBanner("CALIBRATION FAILED: ${message.reason}", 2600L)
                        hapticEngine.trigger("hazard")
                    }
                }

                is ProtocolV3.TvMessage.Haptic -> {
                    hapticEngine.trigger(message.pattern)
                }

                is ProtocolV3.TvMessage.Pong -> Unit
            }
        }
    }

    override fun onRttUpdated(rttMs: Long) {
        mainHandler.post {
            if (connState == PulseWsClient.ConnectionState.CONNECTED) {
                roomRttText.text = "${rttMs}ms · $roomState"
                roomRttText.setTextColor(
                    when {
                        rttMs <= 15L -> COLOR_EMERALD
                        rttMs <= 45L -> COLOR_AMBER
                        else -> COLOR_DANGER
                    }
                )
            }
        }
    }

    override fun onSafetyResetFiring() {
        isFiring = false
        mainHandler.post { updateFireTriggerVisual(false) }
    }

    override fun onError(message: String) {
        mainHandler.post {
            showPersistentErrorBanner(message, 2800L)
            connectStatusText.text = message
            connectStatusText.setTextColor(COLOR_DANGER)
        }
    }

    // --- Navigation & Actions ---

    private fun showDiscoveryView() {
        isInHudView = false
        isCalibrating = false
        isFiring = false
        sensorTracker.stop()
        discoveryContainer.visibility = View.VISIBLE
        hudRootContainer.visibility = View.GONE
        calibOverlay.visibility = View.GONE
        discoveryClient.start()
        renderDiscoveredHosts()
    }

    private fun showHudView() {
        isInHudView = true
        discoveryClient.stop()
        discoveryContainer.visibility = View.GONE
        hudRootContainer.visibility = View.VISIBLE
        updateCalibStatusBadge()
        sensorTracker.start()
    }

    private fun connectToHost(ip: String, port: Int, wsPath: String, targetRoom: String?) {
        val cleanIp = ip.trim()
        if (cleanIp.isEmpty() || port !in 1..65535) {
            connectStatusText.text = "Invalid IP or Port"
            connectStatusText.setTextColor(COLOR_DANGER)
            return
        }
        val pilotName = pilotNameInput.text.toString().trim().ifEmpty { "PILOT" }.take(16)
        val cleanRoom = targetRoom?.trim()?.uppercase(Locale.US)?.takeIf { it.isNotEmpty() }

        prefs.edit()
            .putString(KEY_PILOT_NAME, pilotName)
            .putString(KEY_MANUAL_IP_PORT, "$cleanIp:$port")
            .putString(KEY_MANUAL_ROOM, cleanRoom ?: "")
            .apply()

        wsClient.connect(
            ip = cleanIp,
            port = port,
            wsPath = wsPath,
            pilotName = pilotName,
            deviceId = deviceId,
            roomCode = cleanRoom,
            savedReconnectToken = reconnectToken
        )
    }

    private fun handleManualConnectClick() {
        val qrRaw = qrUriInput.text.toString().trim()
        if (qrRaw.isNotEmpty()) {
            val parsed = ProtocolV3.parseQrUri(qrRaw)
            if (parsed == null) {
                connectStatusText.text = "Invalid QR URI (expected pulsestrike://ip:port?room=XXXX)"
                connectStatusText.setTextColor(COLOR_DANGER)
                return
            }
            manualIpPortInput.setText("${parsed.ip}:${parsed.port}")
            manualRoomInput.setText(parsed.roomCode)
            connectToHost(parsed.ip, parsed.port, ProtocolV3.WS_PATH, parsed.roomCode)
            return
        }

        val ipPort = manualIpPortInput.text.toString().trim()
        val parts = ipPort.split(":")
        val ip = parts.getOrNull(0)?.trim().orEmpty()
        val port = parts.getOrNull(1)?.trim()?.toIntOrNull() ?: ProtocolV3.DEFAULT_WS_PORT
        val room = manualRoomInput.text.toString().trim().uppercase(Locale.US)
        connectToHost(ip, port, ProtocolV3.WS_PATH, room)
    }

    private fun handleTriggerDown() {
        val now = SystemClock.elapsedRealtime()
        if (now - lastTriggerDownMs < TRIGGER_DEBOUNCE_MS) return
        lastTriggerDownMs = now

        if (isCalibrating) {
            handleCalibrationCaptureTap()
            return
        }

        isFiring = true
        shotSeq += 1L
        wsClient.sendFireStart(shotSeq)
        updateFireTriggerVisual(true)
    }

    private fun handleTriggerUp() {
        if (isFiring) {
            isFiring = false
            wsClient.sendFireStop(shotSeq)
            updateFireTriggerVisual(false)
        }
    }

    private fun handleCalibrationCaptureTap() {
        val step = calibStep.coerceIn(0, 4)
        val captured = mathEngine.captureCalibrationPoint(step)
        if (!captured) {
            showPersistentErrorBanner("SENSOR NOT READY — Hold steady and retry", 2600L)
            return
        }
        hapticEngine.trigger("hit")

        if (step < 4) {
            wsClient.sendCalibCapture(step = step)
        } else {
            val fit = mathEngine.solveAndCommitCalibration()
            wsClient.sendCalibCapture(
                step = step,
                fitOk = fit.ok,
                residual = if (fit.rmsResidual.isFinite()) fit.rmsResidual else null,
                reason = fit.reason
            )
            if (fit.ok) {
                mathEngine.exportCalibrationJson()?.let { json ->
                    prefs.edit().putString(KEY_CALIB_JSON, json).apply()
                }
                updateCalibStatusBadge()
            } else {
                showPersistentErrorBanner("CALIBRATION FAILED: ${fit.reason}", 2600L)
            }
        }
    }

    private fun requestCalibrationStart() {
        if (roomState == "PLAYING") {
            AlertDialog.Builder(this)
                .setTitle("Calibrate Mid-Match?")
                .setMessage("Starting 5-point calibration will pause match play for all players until complete.")
                .setPositiveButton("CALIBRATE") { _, _ ->
                    beginCalibrationFlow()
                }
                .setNegativeButton("CANCEL", null)
                .show()
        } else {
            beginCalibrationFlow()
        }
    }

    private fun beginCalibrationFlow() {
        mathEngine.resetCalibrationCapture()
        calibStep = 0
        calibTargetLabel = "CENTER"
        wsClient.sendCalibStart()
    }

    private fun pushCurrentSettingsToHost() {
        val s = mathEngine.getSettings()
        wsClient.sendSettingsUpdate(
            sensitivity = s.sensitivity,
            deadzoneDeg = s.deadzoneDeg,
            curveGamma = s.curveGamma,
            tiltReloadEnabled = s.tiltReloadEnabled,
            hapticsEnabled = hapticEngine.enabled
        )
    }

    private fun showSettingsDialog() {
        val current = mathEngine.getSettings()
        var sens = current.sensitivity
        var dz = current.deadzoneDeg
        var gamma = current.curveGamma
        var tiltEnabled = current.tiltReloadEnabled
        var hapticsEnabled = hapticEngine.enabled

        val pad = dp(16)
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(pad, pad, pad, pad)
            setBackgroundColor(COLOR_PANEL)
        }

        fun addSlider(title: String, minVal: Double, maxVal: Double, initial: Double, fmt: String, onChange: (Double) -> Unit) {
            val label = TextView(this).apply {
                text = String.format(Locale.US, "$title: $fmt", initial)
                setTextColor(Color.WHITE)
                textSize = 14f
            }
            val bar = SeekBar(this).apply {
                max = 100
                progress = (((initial - minVal) / (maxVal - minVal)) * 100.0).roundToInt().coerceIn(0, 100)
                setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                    override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
                        val v = minVal + (progress / 100.0) * (maxVal - minVal)
                        label.text = String.format(Locale.US, "$title: $fmt", v)
                        onChange(v)
                    }
                    override fun onStartTrackingTouch(seekBar: SeekBar?) = Unit
                    override fun onStopTrackingTouch(seekBar: SeekBar?) = Unit
                })
            }
            container.addView(label)
            container.addView(bar)
        }

        addSlider("Sensitivity", 0.50, 2.00, sens, "%.2fx") { sens = it }
        addSlider("Deadzone", 0.00, 0.30, dz, "%.2f°") { dz = it }
        addSlider("Response Curve Gamma", 0.80, 1.60, gamma, "%.2f") { gamma = it }

        val tiltSwitch = Switch(this).apply {
            text = "Tilt-Down Reload Gesture"
            setTextColor(Color.WHITE)
            isChecked = tiltEnabled
            setOnCheckedChangeListener { _, isChecked -> tiltEnabled = isChecked }
        }
        val hapticSwitch = Switch(this).apply {
            text = "Tactile Haptics"
            setTextColor(Color.WHITE)
            isChecked = hapticsEnabled
            setOnCheckedChangeListener { _, isChecked -> hapticsEnabled = isChecked }
        }
        container.addView(tiltSwitch)
        container.addView(hapticSwitch)

        AlertDialog.Builder(this)
            .setTitle("CONTROLLER SETTINGS")
            .setView(container)
            .setPositiveButton("APPLY") { _, _ ->
                mathEngine.updateSettings(
                    sensitivity = sens,
                    deadzoneDeg = dz,
                    curveGamma = gamma,
                    tiltReloadEnabled = tiltEnabled
                )
                hapticEngine.enabled = hapticsEnabled
                prefs.edit()
                    .putFloat(KEY_SENSITIVITY, sens.toFloat())
                    .putFloat(KEY_DEADZONE_DEG, dz.toFloat())
                    .putFloat(KEY_CURVE_GAMMA, gamma.toFloat())
                    .putBoolean(KEY_TILT_RELOAD, tiltEnabled)
                    .putBoolean(KEY_HAPTICS_ENABLED, hapticsEnabled)
                    .apply()
                tiltReloadBadge.text = if (tiltEnabled) "TILT: ARMED" else "TILT: OFF"
                tiltReloadBadge.setTextColor(if (tiltEnabled) COLOR_EMERALD else COLOR_MUTED)
                pushCurrentSettingsToHost()
            }
            .setNegativeButton("CANCEL", null)
            .show()
    }

    private fun showPersistentErrorBanner(message: String, holdMs: Long) {
        val clampedHold = holdMs.coerceAtLeast(2500L)
        calibErrorHoldUntilMs = SystemClock.elapsedRealtime() + clampedHold
        globalErrorBanner.text = message
        globalErrorBanner.visibility = View.VISIBLE

        calibErrorClearRunnable?.let { mainHandler.removeCallbacks(it) }
        val r = Runnable {
            if (SystemClock.elapsedRealtime() >= calibErrorHoldUntilMs) {
                globalErrorBanner.visibility = View.GONE
            }
        }
        calibErrorClearRunnable = r
        mainHandler.postDelayed(r, clampedHold + 50L)
    }

    // --- UI Construction ---

    private fun buildUi() {
        rootFrame = FrameLayout(this).apply {
            setBackgroundColor(COLOR_BG)
        }

        discoveryContainer = buildDiscoveryView()
        hudRootContainer = buildHudView()
        calibOverlay = buildCalibrationOverlay()

        rootFrame.addView(discoveryContainer, matchParent())
        rootFrame.addView(hudRootContainer, matchParent())
        rootFrame.addView(calibOverlay, matchParent())

        // Global error banner sits above HUD & Calibration overlay and holds >= 2.5s.
        globalErrorBanner = TextView(this).apply {
            visibility = View.GONE
            setBackgroundColor(Color.parseColor("#DC2626"))
            setTextColor(Color.WHITE)
            typeface = Typeface.DEFAULT_BOLD
            textSize = 14f
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(14), dp(16), dp(14))
        }
        val bannerParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            Gravity.TOP
        ).apply {
            topMargin = dp(12)
            leftMargin = dp(12)
            rightMargin = dp(12)
        }
        rootFrame.addView(globalErrorBanner, bannerParams)
    }

    private fun buildDiscoveryView(): ScrollView {
        val scroll = ScrollView(this).apply {
            isFillViewport = true
            setBackgroundColor(COLOR_BG)
        }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(20), dp(28), dp(20), dp(24))
        }

        val title = TextView(this).apply {
            text = "PULSE STRIKE // v3.0"
            setTextColor(accentColor)
            textSize = 24f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
        }
        val subtitle = TextView(this).apply {
            text = "TACTICAL GYRO CONTROLLER"
            setTextColor(COLOR_MUTED)
            textSize = 12f
            letterSpacing = 0.14f
        }
        root.addView(title)
        root.addView(subtitle, lpMarginBottom(18))

        // Pilot Name Card
        val nameCard = createNeonCard()
        nameCard.addView(sectionLabel("PILOT CALLSIGN"))
        val defaultName = prefs.getString(KEY_PILOT_NAME, null)
            ?: Build.MODEL.take(10).uppercase(Locale.US).ifBlank { "PILOT" }
        pilotNameInput = createStyledEditText(defaultName, "Callsign")
        nameCard.addView(pilotNameInput)
        root.addView(nameCard, lpMarginBottom(14))

        // Discovered Hosts Card
        val discCard = createNeonCard()
        discCard.addView(sectionLabel("AUTO-DISCOVERED TV HOSTS (UDP :8096)"))
        discoveryEmptyLabel = TextView(this).apply {
            text = "Scanning LAN for Pulse Strike TV..."
            setTextColor(COLOR_MUTED)
            textSize = 13f
            setPadding(0, dp(8), 0, dp(4))
        }
        discCard.addView(discoveryEmptyLabel)
        discoveryListContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        discCard.addView(discoveryListContainer)
        root.addView(discCard, lpMarginBottom(14))

        // Manual / QR URI Fallback Card
        val manualCard = createNeonCard()
        manualCard.addView(sectionLabel("MANUAL / QR URI FALLBACK"))
        qrUriInput = createStyledEditText("", "Optional: pulsestrike://192.168.1.50:8095?room=PS42")
        manualCard.addView(qrUriInput, lpMarginBottom(10))

        val savedIpPort = prefs.getString(KEY_MANUAL_IP_PORT, "192.168.1.50:8095") ?: "192.168.1.50:8095"
        val savedRoom = prefs.getString(KEY_MANUAL_ROOM, "") ?: ""

        val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        manualIpPortInput = createStyledEditText(savedIpPort, "IP:Port (8095)")
        manualRoomInput = createStyledEditText(savedRoom, "Room (PS42)").apply {
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
        }
        row.addView(manualIpPortInput, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 2f).apply {
            rightMargin = dp(8)
        })
        row.addView(manualRoomInput, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        manualCard.addView(row, lpMarginBottom(12))

        val btnConnect = createActionButton("CONNECT TO ARENA", accentColor, Color.BLACK) {
            handleManualConnectClick()
        }
        manualCard.addView(btnConnect)
        root.addView(manualCard, lpMarginBottom(12))

        connectStatusText = TextView(this).apply {
            text = "Ready"
            setTextColor(COLOR_MUTED)
            textSize = 13f
            gravity = Gravity.CENTER
        }
        root.addView(connectStatusText)

        scroll.addView(root, matchParent())
        return scroll
    }

    private fun buildHudView(): FrameLayout {
        val frame = FrameLayout(this).apply {
            setBackgroundColor(COLOR_BG)
        }
        val mainCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(14), dp(14), dp(14), dp(14))
        }

        // 1. Top Bar: Pilot badge + RTT + Stats
        val topCard = createNeonCard()
        val topRow1 = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        pilotBadgeText = TextView(this).apply {
            text = "P1 · ----"
            setTextColor(accentColor)
            textSize = 16f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
        }
        roomRttText = TextView(this).apply {
            text = "-- ms"
            setTextColor(COLOR_EMERALD)
            textSize = 13f
            gravity = Gravity.END
        }
        topRow1.addView(pilotBadgeText, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        topRow1.addView(roomRttText)
        topCard.addView(topRow1, lpMarginBottom(8))

        val statsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        shieldText = createStatPill("SHD 100", COLOR_CYAN)
        scoreText = createStatPill("SCR 0", Color.WHITE)
        comboText = createStatPill("x0", COLOR_AMBER)
        calibStatusBadge = createStatPill("UNCALIB", COLOR_MUTED)
        statsRow.addView(shieldText, weight1())
        statsRow.addView(scoreText, weight1())
        statsRow.addView(comboText, weight1())
        statsRow.addView(calibStatusBadge, weight1())
        topCard.addView(statsRow, lpMarginBottom(8))

        // Utility buttons row
        val utilRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        val btnRecenter = createSmallChipButton("RE-CENTER") {
            mathEngine.recenter()
            wsClient.sendRecenter()
            hapticEngine.trigger("hit")
        }
        btnCalibrate = createSmallChipButton("CALIBRATE") {
            requestCalibrationStart()
        }
        val btnSettings = createSmallChipButton("SETTINGS") {
            showSettingsDialog()
        }
        val btnDisconnect = createSmallChipButton("LEAVE") {
            if (isFiring) {
                isFiring = false
                wsClient.sendFireStop(shotSeq)
            }
            wsClient.disconnect()
            showDiscoveryView()
        }
        utilRow.addView(btnRecenter, weightMarginRight(6))
        utilRow.addView(btnCalibrate, weightMarginRight(6))
        utilRow.addView(btnSettings, weightMarginRight(6))
        utilRow.addView(btnDisconnect, weight1())
        topCard.addView(utilRow)
        mainCol.addView(topCard, lpMarginBottom(10))

        // 2. Weapon Selector Bar
        val weaponRow = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
        weaponButtons = linkedMapOf()
        val weaponLabels = listOf(
            "pistol" to "PISTOL",
            "shotgun" to "SHOTGUN",
            "smg" to "SMG",
            "rail" to "RAIL"
        )
        for ((idx, pair) in weaponLabels.withIndex()) {
            val (id, label) = pair
            val btn = createSmallChipButton(label) {
                wsClient.sendWeaponSelect(id)
                hapticEngine.trigger("hit")
            }
            weaponButtons[id] = btn
            val lp = LinearLayout.LayoutParams(0, dp(42), 1f)
            if (idx < weaponLabels.lastIndex) lp.rightMargin = dp(6)
            weaponRow.addView(btn, lp)
        }
        mainCol.addView(weaponRow, lpMarginBottom(10))
        updateWeaponSelectorUi(activeWeapon)

        // 3. Ammo & Overdrive Card
        val ammoCard = createNeonCard()
        val ammoHeader = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        ammoCountText = TextView(this).apply {
            text = "8 / 8"
            setTextColor(Color.WHITE)
            textSize = 22f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
        }
        reloadingBadge = TextView(this).apply {
            text = "RELOADING..."
            setTextColor(COLOR_AMBER)
            textSize = 13f
            typeface = Typeface.DEFAULT_BOLD
            visibility = View.GONE
            gravity = Gravity.END
        }
        ammoHeader.addView(ammoCountText, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        ammoHeader.addView(reloadingBadge)
        ammoCard.addView(ammoHeader, lpMarginBottom(6))

        ammoProgressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 8
            progress = 8
        }
        ammoCard.addView(ammoProgressBar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(10)).apply {
            bottomMargin = dp(10)
        })

        btnOverdrive = createActionButton("OVERDRIVE 0%", COLOR_SURFACE_ALT, COLOR_MUTED) {
            wsClient.sendOverdriveTrigger()
        }
        ammoCard.addView(btnOverdrive)
        mainCol.addView(ammoCard, lpMarginBottom(10))

        // 4. Reload & Tilt Badge Row
        val reloadRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        btnReload = createActionButton("RELOAD", COLOR_SURFACE_ALT, Color.WHITE) {
            wsClient.sendReload("button")
            hapticEngine.trigger("hit")
        }
        val tiltOn = mathEngine.getSettings().tiltReloadEnabled
        tiltReloadBadge = TextView(this).apply {
            text = if (tiltOn) "TILT: ARMED" else "TILT: OFF"
            setTextColor(if (tiltOn) COLOR_EMERALD else COLOR_MUTED)
            textSize = 12f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
            background = neonRoundedBox(COLOR_PANEL, COLOR_BORDER, 10f)
            setPadding(dp(10), dp(12), dp(10), dp(12))
        }
        reloadRow.addView(btnReload, LinearLayout.LayoutParams(0, dp(52), 2f).apply { rightMargin = dp(8) })
        reloadRow.addView(tiltReloadBadge, LinearLayout.LayoutParams(0, dp(52), 1f))
        mainCol.addView(reloadRow, lpMarginBottom(10))

        // 5. Giant Ergonomic FIRE TRIGGER
        fireTriggerBtn = Button(this).apply {
            text = "FIRE TRIGGER"
            setTextColor(Color.WHITE)
            textSize = 24f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
            isAllCaps = true
            setOnTouchListener { _, event ->
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        handleTriggerDown()
                        true
                    }
                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        handleTriggerUp()
                        true
                    }
                    else -> false
                }
            }
        }
        updateFireTriggerVisual(false)
        mainCol.addView(fireTriggerBtn, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f).apply {
            bottomMargin = dp(6)
        })

        aimTelemetryText = TextView(this).apply {
            text = "AIM 0.50, 0.50"
            setTextColor(COLOR_MUTED)
            textSize = 11f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
        }
        mainCol.addView(aimTelemetryText)

        frame.addView(mainCol, matchParent())
        return frame
    }

    private fun buildCalibrationOverlay(): FrameLayout {
        val overlay = FrameLayout(this).apply {
            visibility = View.GONE
            setBackgroundColor(Color.parseColor("#F0070B16"))
            isClickable = true
            isFocusable = true
        }

        val col = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setPadding(dp(20), dp(42), dp(20), dp(20))
        }

        val header = TextView(this).apply {
            text = "5-POINT OPTICAL CALIBRATION"
            setTextColor(accentColor)
            textSize = 18f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
        }
        calibStepText = TextView(this).apply {
            text = "STEP 1 / 5"
            setTextColor(Color.WHITE)
            textSize = 28f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
        }
        calibLabelText = TextView(this).apply {
            text = "CENTER"
            setTextColor(COLOR_AMBER)
            textSize = 20f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
        }
        val hint = TextView(this).apply {
            text = "Aim steadily at the pulsing target on TV and tap CAPTURE."
            setTextColor(COLOR_MUTED)
            textSize = 13f
            gravity = Gravity.CENTER
        }

        calibMiniMap = CalibrationMiniMapView(this)

        calibOverlayTriggerBtn = Button(this).apply {
            text = "CAPTURE POINT"
            setTextColor(Color.BLACK)
            textSize = 20f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
            background = neonRoundedBox(COLOR_AMBER, Color.WHITE, 16f)
            setOnTouchListener { _, event ->
                if (event.actionMasked == MotionEvent.ACTION_DOWN) {
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastTriggerDownMs >= TRIGGER_DEBOUNCE_MS) {
                        lastTriggerDownMs = now
                        handleCalibrationCaptureTap()
                    }
                    true
                } else {
                    false
                }
            }
        }

        val btnCancel = createActionButton("CANCEL CALIBRATION", COLOR_SURFACE_ALT, COLOR_DANGER) {
            isCalibrating = false
            calibOverlay.visibility = View.GONE
            mathEngine.resetCalibrationCapture()
            wsClient.sendCalibCancel("user_abort")
        }

        col.addView(header, lpMarginBottom(8))
        col.addView(calibStepText, lpMarginBottom(4))
        col.addView(calibLabelText, lpMarginBottom(8))
        col.addView(hint, lpMarginBottom(16))
        col.addView(calibMiniMap, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(160)).apply {
            bottomMargin = dp(20)
        })
        col.addView(calibOverlayTriggerBtn, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f).apply {
            bottomMargin = dp(14)
        })
        col.addView(btnCancel, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(52)))

        overlay.addView(col, matchParent())
        return overlay
    }

    // --- UI Helpers & Renderers ---

    private fun renderDiscoveredHosts() {
        discoveryListContainer.removeAllViews()
        if (discoveredHosts.isEmpty()) {
            discoveryEmptyLabel.visibility = View.VISIBLE
            return
        }
        discoveryEmptyLabel.visibility = View.GONE
        for (host in discoveredHosts) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                background = neonRoundedBox(COLOR_SURFACE_ALT, accentColor, 12f)
                setPadding(dp(12), dp(10), dp(12), dp(10))
                setOnClickListener {
                    connectToHost(host.tvIp, host.wsPort, host.wsPath, host.roomCode)
                }
            }
            val title = TextView(this).apply {
                text = "${host.hostName}  [${host.roomCode}]"
                setTextColor(Color.WHITE)
                textSize = 15f
                typeface = Typeface.DEFAULT_BOLD
            }
            val meta = TextView(this).apply {
                text = "${host.tvIp}:${host.wsPort} · ${host.playersCount}/${host.maxPlayers} · ${host.roomState}  (TAP TO JOIN)"
                setTextColor(accentColor)
                textSize = 12f
            }
            row.addView(title)
            row.addView(meta)
            discoveryListContainer.addView(row, lpMarginBottom(8))
        }
    }

    private fun applyAccentTheme(color: Int) {
        accentColor = color
        pilotBadgeText.setTextColor(color)
        updateFireTriggerVisual(isFiring)
        updateWeaponSelectorUi(activeWeapon)
        calibMiniMap.setAccentColor(color)
    }

    private fun updateWeaponSelectorUi(selected: String) {
        for ((id, btn) in weaponButtons) {
            val active = id == selected
            btn.background = neonRoundedBox(
                fill = if (active) accentColor else COLOR_SURFACE_ALT,
                stroke = if (active) Color.WHITE else COLOR_BORDER,
                radiusDp = 10f
            )
            btn.setTextColor(if (active) Color.BLACK else Color.WHITE)
        }
    }

    private fun updateOverdriveUi(pct: Double) {
        val clamped = pct.coerceIn(0.0, 100.0).roundToInt()
        val ready = pct >= 100.0
        btnOverdrive.text = if (ready) "OVERDRIVE READY! [TAP]" else "OVERDRIVE $clamped%"
        if (ready) {
            btnOverdrive.background = neonRoundedBox(Color.parseColor("#701A75"), COLOR_MAGENTA, 12f)
            btnOverdrive.setTextColor(Color.WHITE)
            if (overdriveAnimator == null) {
                overdriveAnimator = ObjectAnimator.ofFloat(btnOverdrive, "alpha", 1f, 0.55f, 1f).apply {
                    duration = 700L
                    repeatCount = ValueAnimator.INFINITE
                    start()
                }
            }
        } else {
            overdriveAnimator?.cancel()
            overdriveAnimator = null
            btnOverdrive.alpha = 1f
            btnOverdrive.background = neonRoundedBox(COLOR_SURFACE_ALT, COLOR_BORDER, 12f)
            btnOverdrive.setTextColor(COLOR_MUTED)
        }
    }

    private fun updateFireTriggerVisual(pressed: Boolean) {
        val fill = if (pressed) accentColor else Color.parseColor("#111C35")
        val stroke = if (pressed) Color.WHITE else accentColor
        fireTriggerBtn.background = neonRoundedBox(fill, stroke, 18f, strokeDp = 3)
        fireTriggerBtn.setTextColor(if (pressed) Color.BLACK else Color.WHITE)
    }

    private fun updateCalibStatusBadge() {
        val ok = mathEngine.isCalibrated()
        calibStatusBadge.text = if (ok) "CALIB OK" else "UNCALIB"
        calibStatusBadge.setTextColor(if (ok) COLOR_EMERALD else COLOR_AMBER)
    }

    private fun updateCalibrationOverlayUi() {
        calibStepText.text = "STEP ${calibStep + 1} / 5"
        calibLabelText.text = calibTargetLabel
        calibMiniMap.setActiveStep(calibStep)
    }

    private fun createNeonCard(): LinearLayout = LinearLayout(this).apply {
        orientation = LinearLayout.VERTICAL
        background = neonRoundedBox(COLOR_PANEL, COLOR_BORDER, 14f)
        setPadding(dp(14), dp(12), dp(14), dp(12))
    }

    private fun sectionLabel(label: String): TextView = TextView(this).apply {
        text = label
        setTextColor(COLOR_MUTED)
        textSize = 11f
        typeface = Typeface.MONOSPACE
        letterSpacing = 0.1f
        setPadding(0, 0, 0, dp(6))
    }

    private fun createStyledEditText(initial: String, hintText: String): EditText = EditText(this).apply {
        setText(initial)
        hint = hintText
        setTextColor(Color.WHITE)
        setHintTextColor(COLOR_MUTED)
        textSize = 14f
        background = neonRoundedBox(COLOR_SURFACE_ALT, COLOR_BORDER, 10f)
        setPadding(dp(12), dp(10), dp(12), dp(10))
        isSingleLine = true
    }

    private fun createStatPill(initial: String, color: Int): TextView = TextView(this).apply {
        text = initial
        setTextColor(color)
        textSize = 12f
        typeface = Typeface.MONOSPACE
        gravity = Gravity.CENTER
    }

    private fun createSmallChipButton(label: String, onClick: () -> Unit): Button = Button(this).apply {
        text = label
        setTextColor(Color.WHITE)
        textSize = 11f
        typeface = Typeface.MONOSPACE
        setTypeface(typeface, Typeface.BOLD)
        background = neonRoundedBox(COLOR_SURFACE_ALT, COLOR_BORDER, 10f)
        setPadding(dp(4), dp(4), dp(4), dp(4))
        minHeight = 0
        minimumHeight = 0
        setOnClickListener { onClick() }
    }

    private fun createActionButton(label: String, fillColor: Int, textColor: Int, onClick: () -> Unit): Button =
        Button(this).apply {
            text = label
            setTextColor(textColor)
            textSize = 13f
            typeface = Typeface.MONOSPACE
            setTypeface(typeface, Typeface.BOLD)
            background = neonRoundedBox(fillColor, COLOR_BORDER, 12f)
            setOnClickListener { onClick() }
        }

    private fun neonRoundedBox(fill: Int, stroke: Int, radiusDp: Float, strokeDp: Int = 2): GradientDrawable =
        GradientDrawable().apply {
            shape = GradientDrawable.RECTANGLE
            cornerRadius = dpF(radiusDp)
            setColor(fill)
            setStroke(dp(strokeDp), stroke)
        }

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        resources.displayMetrics
    ).roundToInt()

    private fun dpF(value: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value,
        resources.displayMetrics
    )

    private fun matchParent() = FrameLayout.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.MATCH_PARENT
    )

    private fun lpMarginBottom(bottomDp: Int) = LinearLayout.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.WRAP_CONTENT
    ).apply { bottomMargin = dp(bottomDp) }

    private fun weight1() = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)

    private fun weightMarginRight(rightDp: Int) = LinearLayout.LayoutParams(0, dp(40), 1f).apply {
        rightMargin = dp(rightDp)
    }

    /**
     * Mini 16:9 TV target preview rendering the 5 Z-order calibration dots.
     */
    private class CalibrationMiniMapView(context: Context) : View(context) {
        private var activeStep = 0
        private var accentColor = Color.parseColor("#22D3EE")

        private val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#0F172A") }
        private val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 3f
            color = Color.parseColor("#334155")
        }
        private val donePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = COLOR_EMERALD }
        private val pendingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#475569") }
        private val activePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = COLOR_AMBER }
        private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 4f
            color = Color.WHITE
        }

        fun setActiveStep(step: Int) {
            activeStep = step.coerceIn(0, 4)
            invalidate()
        }

        fun setAccentColor(color: Int) {
            accentColor = color
            borderPaint.color = color
            invalidate()
        }

        override fun onDraw(canvas: Canvas) {
            super.onDraw(canvas)
            val w = width.toFloat()
            val h = height.toFloat()
            if (w <= 0f || h <= 0f) return

            canvas.drawRoundRect(4f, 4f, w - 4f, h - 4f, 16f, 16f, bgPaint)
            canvas.drawRoundRect(4f, 4f, w - 4f, h - 4f, 16f, 16f, borderPaint)

            val padX = w * 0.08f
            val padY = h * 0.12f
            val innerW = w - padX * 2f
            val innerH = h - padY * 2f

            for (pt in ProtocolV3.DEFAULT_CALIB_POINTS) {
                val cx = padX + pt.nx.toFloat() * innerW
                val cy = padY + pt.ny.toFloat() * innerH
                when {
                    pt.step < activeStep -> canvas.drawCircle(cx, cy, 10f, donePaint)
                    pt.step == activeStep -> {
                        canvas.drawCircle(cx, cy, 16f, activePaint)
                        canvas.drawCircle(cx, cy, 22f, ringPaint)
                    }
                    else -> canvas.drawCircle(cx, cy, 9f, pendingPaint)
                }
            }
        }
    }

    companion object {
        private const val PREFS_NAME = "pulse_strike_controller_v3"
        private const val KEY_DEVICE_ID = "device_id"
        private const val KEY_RECONNECT_TOKEN = "reconnect_token"
        private const val KEY_PILOT_NAME = "pilot_name"
        private const val KEY_MANUAL_IP_PORT = "manual_ip_port"
        private const val KEY_MANUAL_ROOM = "manual_room"
        private const val KEY_CALIB_JSON = "calib_json_v3"
        private const val KEY_SENSITIVITY = "sensitivity"
        private const val KEY_DEADZONE_DEG = "deadzone_deg"
        private const val KEY_CURVE_GAMMA = "curve_gamma"
        private const val KEY_TILT_RELOAD = "tilt_reload_enabled"
        private const val KEY_HAPTICS_ENABLED = "haptics_enabled"

        private const val TRIGGER_DEBOUNCE_MS = 100L

        private val COLOR_BG = Color.parseColor("#070B16")
        private val COLOR_PANEL = Color.parseColor("#0F172A")
        private val COLOR_SURFACE_ALT = Color.parseColor("#1E293B")
        private val COLOR_BORDER = Color.parseColor("#334155")
        private val COLOR_MUTED = Color.parseColor("#94A3B8")
        private val COLOR_CYAN = Color.parseColor("#22D3EE")
        private val COLOR_MAGENTA = Color.parseColor("#E879F9")
        private val COLOR_EMERALD = Color.parseColor("#4ADE80")
        private val COLOR_AMBER = Color.parseColor("#FBBF24")
        private val COLOR_DANGER = Color.parseColor("#F87171")
    }
}
