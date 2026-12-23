package com.danskiv.pulsestrike.network

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import java.net.InetAddress
import java.net.Socket
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import javax.net.SocketFactory

/**
 * Low-latency WebSocket client to ws://<ip>:<port>/ws/ctrl with TCP_NODELAY.
 *
 * Separates:
 * 1) Conflated 1-slot 60 Hz (16.67ms) AIM sender so high-rate aim never starves actions.
 * 2) Reliable FIFO action queue (HELLO, FIRE_START, FIRE_STOP, RELOAD, CALIB_*, PING, etc.).
 * 3) PING every 2000ms, 6000ms silence timeout, exponential backoff reconnect
 *    (250 -> 500 -> 1000 -> 2000 -> 4000ms, capped at 15s grace) with fail-safe local firing reset.
 */
class PulseWsClient(
    private val listener: Listener
) {
    enum class ConnectionState {
        DISCONNECTED,
        CONNECTING,
        CONNECTED,
        RECONNECTING
    }

    interface Listener {
        fun onConnectionStateChanged(state: ConnectionState, detail: String? = null)
        fun onTvMessage(message: ProtocolV3.TvMessage)
        fun onRttUpdated(rttMs: Long)
        fun onSafetyResetFiring()
        fun onError(message: String)
    }

    private data class AimSlot(
        val nx: Double,
        val ny: Double,
        val rawQValid: Boolean
    )

    private class TcpNoDelaySocketFactory : SocketFactory() {
        private val delegate = getDefault()

        override fun createSocket(): Socket = delegate.createSocket().apply { tcpNoDelay = true }
        override fun createSocket(host: String?, port: Int): Socket =
            delegate.createSocket(host, port).apply { tcpNoDelay = true }
        override fun createSocket(host: String?, port: Int, localHost: InetAddress?, localPort: Int): Socket =
            delegate.createSocket(host, port, localHost, localPort).apply { tcpNoDelay = true }
        override fun createSocket(host: InetAddress?, port: Int): Socket =
            delegate.createSocket(host, port).apply { tcpNoDelay = true }
        override fun createSocket(address: InetAddress?, port: Int, localAddress: InetAddress?, localPort: Int): Socket =
            delegate.createSocket(address, port, localAddress, localPort).apply { tcpNoDelay = true }
    }

    private val okHttp = OkHttpClient.Builder()
        .socketFactory(TcpNoDelaySocketFactory())
        .connectTimeout(3000, TimeUnit.MILLISECONDS)
        .readTimeout(0, TimeUnit.MILLISECONDS)
        .writeTimeout(3000, TimeUnit.MILLISECONDS)
        .build()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val seqCounter = AtomicLong(0L)
    private val sendLock = Any()
    private val latestAim = AtomicReference<AimSlot?>(null)
    private val actionQueue = Channel<Pair<String, (Long, String?) -> String>>(capacity = Channel.UNLIMITED)

    private val userClosed = AtomicBoolean(false)
    private val isSocketOpen = AtomicBoolean(false)

    @Volatile private var activeWs: WebSocket? = null
    @Volatile private var targetHost: String = ""
    @Volatile private var targetPort: Int = ProtocolV3.DEFAULT_WS_PORT
    @Volatile private var targetPath: String = ProtocolV3.WS_PATH
    @Volatile private var pilotName: String = "PILOT"
    @Volatile private var deviceId: String = ""
    @Volatile private var roomCode: String? = null
    @Volatile private var reconnectToken: String? = null
    @Volatile private var playerId: String? = null
    @Volatile private var lastRxMs: Long = 0L
    @Volatile private var disconnectedSinceMs: Long = 0L

    private var connectionEpoch = AtomicLong(0L)
    private var senderJob: Job? = null
    private var aimTickerJob: Job? = null
    private var heartbeatJob: Job? = null
    private var reconnectJob: Job? = null

    fun connect(
        ip: String,
        port: Int,
        wsPath: String = ProtocolV3.WS_PATH,
        pilotName: String,
        deviceId: String,
        roomCode: String?,
        savedReconnectToken: String?
    ) {
        disconnectInternal(notifyDisconnected = false)

        this.targetHost = ip
        this.targetPort = port
        this.targetPath = if (wsPath.startsWith("/")) wsPath else "/$wsPath"
        this.pilotName = pilotName
        this.deviceId = deviceId
        this.roomCode = roomCode?.takeIf { it.isNotBlank() }
        this.reconnectToken = savedReconnectToken?.takeIf { it.isNotBlank() }
        this.playerId = null
        this.userClosed.set(false)
        this.disconnectedSinceMs = 0L

        startWorkers()
        openSocket(isReconnect = false)
    }

    fun disconnect() {
        disconnectInternal(notifyDisconnected = true)
    }

    fun shutdown() {
        disconnectInternal(notifyDisconnected = false)
        scope.cancel()
        okHttp.dispatcher.executorService.shutdown()
    }

    fun updateAim(nx: Double, ny: Double, rawQValid: Boolean) {
        latestAim.set(AimSlot(nx, ny, rawQValid))
    }

    fun sendFireStart(shotSeq: Long) {
        enqueueAction("FIRE_START") { seq, pid ->
            ProtocolV3.buildFireStart(seq, pid ?: return@enqueueAction "", shotSeq)
        }
    }

    fun sendFireStop(shotSeq: Long) {
        enqueueAction("FIRE_STOP") { seq, pid ->
            ProtocolV3.buildFireStop(seq, pid ?: return@enqueueAction "", shotSeq)
        }
    }

    fun sendReload(source: String) {
        enqueueAction("RELOAD") { seq, pid ->
            ProtocolV3.buildReload(seq, pid ?: return@enqueueAction "", source)
        }
    }

    fun sendWeaponSelect(weapon: String) {
        enqueueAction("WEAPON_SELECT") { seq, pid ->
            ProtocolV3.buildWeaponSelect(seq, pid ?: return@enqueueAction "", weapon)
        }
    }

    fun sendOverdriveTrigger() {
        enqueueAction("OVERDRIVE_TRIGGER") { seq, pid ->
            ProtocolV3.buildOverdriveTrigger(seq, pid ?: return@enqueueAction "")
        }
    }

    fun sendCalibStart() {
        enqueueAction("CALIB_START") { seq, pid ->
            ProtocolV3.buildCalibStart(seq, pid ?: return@enqueueAction "")
        }
    }

    fun sendCalibCapture(step: Int, fitOk: Boolean? = null, residual: Double? = null, reason: String? = null) {
        enqueueAction("CALIB_CAPTURE") { seq, pid ->
            ProtocolV3.buildCalibCapture(seq, pid ?: return@enqueueAction "", step, fitOk, residual, reason)
        }
    }

    fun sendCalibCancel(reason: String) {
        enqueueAction("CALIB_CANCEL") { seq, pid ->
            ProtocolV3.buildCalibCancel(seq, pid ?: return@enqueueAction "", reason)
        }
    }

    fun sendRecenter() {
        enqueueAction("RECENTER") { seq, pid ->
            ProtocolV3.buildRecenter(seq, pid ?: return@enqueueAction "")
        }
    }

    fun sendSettingsUpdate(
        sensitivity: Double,
        deadzoneDeg: Double,
        curveGamma: Double,
        tiltReloadEnabled: Boolean,
        hapticsEnabled: Boolean
    ) {
        enqueueAction("SETTINGS_UPDATE") { seq, pid ->
            ProtocolV3.buildSettingsUpdate(
                seq,
                pid ?: return@enqueueAction "",
                sensitivity,
                deadzoneDeg,
                curveGamma,
                tiltReloadEnabled,
                hapticsEnabled
            )
        }
    }

    private fun enqueueAction(tag: String, builder: (Long, String?) -> String) {
        actionQueue.trySend(tag to builder)
    }

    private fun openSocket(isReconnect: Boolean) {
        if (userClosed.get()) return
        val epoch = connectionEpoch.incrementAndGet()
        isSocketOpen.set(false)
        seqCounter.set(0L)
        drainPendingActions()

        listener.onConnectionStateChanged(
            if (isReconnect) ConnectionState.RECONNECTING else ConnectionState.CONNECTING,
            "$targetHost:$targetPort"
        )

        val url = "ws://$targetHost:$targetPort$targetPath"
        val request = Request.Builder().url(url).build()

        activeWs = okHttp.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                if (epoch != connectionEpoch.get() || userClosed.get()) {
                    webSocket.close(1000, "Stale session")
                    return
                }
                isSocketOpen.set(true)
                lastRxMs = System.currentTimeMillis()
                disconnectedSinceMs = 0L

                sendSequenced(webSocket) { seq ->
                    ProtocolV3.buildHello(
                        seq = seq,
                        name = pilotName,
                        deviceId = deviceId,
                        reconnectToken = reconnectToken,
                        roomCode = roomCode
                    )
                }
                listener.onConnectionStateChanged(ConnectionState.CONNECTED, "$targetHost:$targetPort")
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                if (epoch != connectionEpoch.get()) return
                lastRxMs = System.currentTimeMillis()
                val msg = ProtocolV3.parseTvMessage(text) ?: return
                when (msg) {
                    is ProtocolV3.TvMessage.Welcome -> {
                        playerId = msg.playerId
                        if (msg.reconnectToken.isNotBlank()) {
                            reconnectToken = msg.reconnectToken
                        }
                        if (msg.roomCode.isNotBlank()) {
                            roomCode = msg.roomCode
                        }
                    }

                    is ProtocolV3.TvMessage.Pong -> {
                        val rtt = (System.currentTimeMillis() - msg.clientTs).coerceAtLeast(0L)
                        listener.onRttUpdated(rtt)
                    }

                    else -> Unit
                }
                listener.onTvMessage(msg)
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(code, reason)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                if (epoch != connectionEpoch.get()) return
                handleDisconnect(code = code, reason = reason)
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                if (epoch != connectionEpoch.get()) return
                handleDisconnect(code = -1, reason = t.message ?: "Connection failed")
            }
        })
    }

    private fun handleDisconnect(code: Int, reason: String) {
        val wasOpen = isSocketOpen.getAndSet(false)
        if (wasOpen) {
            listener.onSafetyResetFiring()
        }
        activeWs = null

        if (userClosed.get()) {
            listener.onConnectionStateChanged(ConnectionState.DISCONNECTED, null)
            return
        }

        // Terminal protocol/room rejections do not retry blindly.
        if (code == 4001 || code == 4002 || code == 4003) {
            val label = when (code) {
                4001 -> "Room is full (4001)"
                4002 -> "Session replaced on another connection (4002)"
                4003 -> "Protocol version mismatch (4003)"
                else -> reason
            }
            listener.onError(label)
            listener.onConnectionStateChanged(ConnectionState.DISCONNECTED, label)
            return
        }

        scheduleReconnect(reason)
    }

    private fun scheduleReconnect(reason: String) {
        if (userClosed.get()) return
        if (reconnectJob?.isActive == true) return

        val now = System.currentTimeMillis()
        if (disconnectedSinceMs == 0L) {
            disconnectedSinceMs = now
        }

        reconnectJob = scope.launch {
            var attempt = 0
            while (isActive && !userClosed.get() && !isSocketOpen.get()) {
                val elapsed = System.currentTimeMillis() - disconnectedSinceMs
                if (elapsed >= RECONNECT_GRACE_CAP_MS) {
                    listener.onError("Reconnect grace expired (${reason})")
                    listener.onConnectionStateChanged(ConnectionState.DISCONNECTED, "Disconnected")
                    break
                }
                val delayMs = BACKOFF_MS[attempt.coerceAtMost(BACKOFF_MS.lastIndex)]
                listener.onConnectionStateChanged(
                    ConnectionState.RECONNECTING,
                    "Reconnecting in ${delayMs}ms..."
                )
                delay(delayMs)
                if (!isActive || userClosed.get()) break
                openSocket(isReconnect = true)
                // Wait briefly for handshake result before stepping backoff.
                delay(1500L)
                attempt++
            }
        }
    }

    private fun startWorkers() {
        senderJob?.cancel()
        aimTickerJob?.cancel()
        heartbeatJob?.cancel()

        // Reliable FIFO Action Queue worker
        senderJob = scope.launch {
            for ((_, builder) in actionQueue) {
                val ws = activeWs
                if (!isSocketOpen.get() || ws == null) continue
                val pid = playerId
                sendSequenced(ws) { seq -> builder(seq, pid) }
            }
        }

        // Conflated 1-slot 60 Hz (16.67 ms) AIM ticker
        aimTickerJob = scope.launch {
            var nextTickNs = System.nanoTime()
            while (isActive) {
                nextTickNs += AIM_PERIOD_NS
                val sample = latestAim.getAndSet(null)
                val ws = activeWs
                val pid = playerId
                if (sample != null && isSocketOpen.get() && ws != null && pid != null) {
                    sendSequenced(ws) { seq ->
                        ProtocolV3.buildAim(
                            seq = seq,
                            playerId = pid,
                            nx = sample.nx,
                            ny = sample.ny,
                            rawQValid = sample.rawQValid
                        )
                    }
                }
                val sleepNs = nextTickNs - System.nanoTime()
                if (sleepNs > 0L) {
                    delay(sleepNs / 1_000_000L)
                } else {
                    nextTickNs = System.nanoTime()
                }
            }
        }

        // Heartbeat: PING every 2000ms + 6000ms silence timeout check
        heartbeatJob = scope.launch {
            while (isActive) {
                delay(PING_INTERVAL_MS)
                val ws = activeWs
                if (isSocketOpen.get() && ws != null) {
                    val now = System.currentTimeMillis()
                    if (now - lastRxMs > SILENCE_TIMEOUT_MS) {
                        isSocketOpen.set(false)
                        listener.onSafetyResetFiring()
                        ws.cancel()
                        activeWs = null
                        scheduleReconnect("Heartbeat timeout (6000ms)")
                    } else {
                        sendSequenced(ws) { seq ->
                            ProtocolV3.buildPing(
                                seq = seq,
                                playerId = playerId,
                                clientTs = now
                            )
                        }
                    }
                }
            }
        }
    }

    private fun sendSequenced(ws: WebSocket, build: (Long) -> String) {
        synchronized(sendLock) {
            val seq = seqCounter.incrementAndGet()
            val json = build(seq)
            if (json.isNotEmpty()) {
                ws.send(json)
            }
        }
    }

    private fun disconnectInternal(notifyDisconnected: Boolean) {
        userClosed.set(true)
        connectionEpoch.incrementAndGet()
        reconnectJob?.cancel()
        reconnectJob = null
        senderJob?.cancel()
        senderJob = null
        aimTickerJob?.cancel()
        aimTickerJob = null
        heartbeatJob?.cancel()
        heartbeatJob = null

        val wasOpen = isSocketOpen.getAndSet(false)
        if (wasOpen) {
            listener.onSafetyResetFiring()
        }
        try {
            activeWs?.close(1000, "Client closed")
        } catch (_: Exception) {
        }
        activeWs = null
        drainPendingActions()
        latestAim.set(null)

        if (notifyDisconnected) {
            listener.onConnectionStateChanged(ConnectionState.DISCONNECTED, null)
        }
    }

    private fun drainPendingActions() {
        while (actionQueue.tryReceive().isSuccess) {
            // discard stale actions across disconnects
        }
    }

    companion object {
        private const val AIM_PERIOD_NS = 16_666_667L // 60 Hz (16.67 ms)
        private const val PING_INTERVAL_MS = 2000L
        private const val SILENCE_TIMEOUT_MS = 6000L
        private const val RECONNECT_GRACE_CAP_MS = 15_000L
        private val BACKOFF_MS = longArrayOf(250L, 500L, 1000L, 2000L, 4000L)
    }
}
