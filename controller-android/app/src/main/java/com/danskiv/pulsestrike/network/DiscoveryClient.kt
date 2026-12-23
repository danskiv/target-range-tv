package com.danskiv.pulsestrike.network

import android.content.Context
import android.net.wifi.WifiManager
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.SocketTimeoutException
import java.nio.charset.StandardCharsets
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * UDP :8096 LAN discovery listener + active "PULSE_DISCOVER" probe.
 * Acquires WifiManager.MulticastLock while active, deduplicates hosts by (tv_ip, ws_port)
 * with 3500ms TTL, and notifies listener on changes.
 */
class DiscoveryClient(
    context: Context,
    private val onHostsChanged: (List<ProtocolV3.DiscoveredHost>) -> Unit
) {
    private val appContext = context.applicationContext
    private val running = AtomicBoolean(false)
    private val hosts = ConcurrentHashMap<String, ProtocolV3.DiscoveredHost>()

    private var multicastLock: WifiManager.MulticastLock? = null
    private var socket: DatagramSocket? = null
    private var listenThread: Thread? = null
    private var probeThread: Thread? = null

    fun start() {
        if (!running.compareAndSet(false, true)) return
        hosts.clear()
        acquireMulticastLock()

        val sock = try {
            DatagramSocket(null).apply {
                reuseAddress = true
                broadcast = true
                soTimeout = SOCKET_TIMEOUT_MS
                bind(InetSocketAddress(ProtocolV3.BEACON_PORT))
            }
        } catch (_: Exception) {
            // Fallback to ephemeral port if :8096 cannot be bound, probe replies still arrive unicast.
            try {
                DatagramSocket().apply {
                    broadcast = true
                    soTimeout = SOCKET_TIMEOUT_MS
                }
            } catch (_: Exception) {
                running.set(false)
                releaseMulticastLock()
                return
            }
        }
        socket = sock

        listenThread = Thread({
            val buf = ByteArray(2048)
            var lastPruneMs = System.currentTimeMillis()
            while (running.get()) {
                try {
                    val packet = DatagramPacket(buf, buf.size)
                    sock.receive(packet)
                    val json = String(packet.data, packet.offset, packet.length, StandardCharsets.UTF_8)
                    val nowMs = System.currentTimeMillis()
                    val parsed = ProtocolV3.parseBeacon(json, nowMs)
                    if (parsed != null) {
                        hosts[parsed.key] = parsed
                        pruneAndNotify(nowMs, forceNotify = true)
                        lastPruneMs = nowMs
                    }
                } catch (_: SocketTimeoutException) {
                    val nowMs = System.currentTimeMillis()
                    if (nowMs - lastPruneMs >= PRUNE_INTERVAL_MS) {
                        pruneAndNotify(nowMs, forceNotify = false)
                        lastPruneMs = nowMs
                    }
                } catch (_: Exception) {
                    if (!running.get()) break
                }
            }
        }, "PulseDiscoveryListen").apply {
            isDaemon = true
            start()
        }

        probeThread = Thread({
            val probeBytes = ProtocolV3.DISCOVER_PROBE.toByteArray(StandardCharsets.UTF_8)
            while (running.get()) {
                sendProbePackets(sock, probeBytes)
                try {
                    Thread.sleep(PROBE_INTERVAL_MS)
                } catch (_: InterruptedException) {
                    break
                }
            }
        }, "PulseDiscoveryProbe").apply {
            isDaemon = true
            start()
        }
    }

    fun stop() {
        if (!running.compareAndSet(true, false)) return
        try {
            socket?.close()
        } catch (_: Exception) {
        }
        socket = null
        listenThread?.interrupt()
        probeThread?.interrupt()
        listenThread = null
        probeThread = null
        hosts.clear()
        releaseMulticastLock()
    }

    private fun sendProbePackets(sock: DatagramSocket, probeBytes: ByteArray) {
        val targets = linkedSetOf<InetAddress>()
        try {
            targets.add(InetAddress.getByName("255.255.255.255"))
            val ifaces = NetworkInterface.getNetworkInterfaces()
            while (ifaces != null && ifaces.hasMoreElements()) {
                val iface = ifaces.nextElement()
                if (!iface.isUp || iface.isLoopback) continue
                for (addr in iface.interfaceAddresses) {
                    val inet = addr.address
                    val broadcast = addr.broadcast
                    if (inet is Inet4Address && broadcast is Inet4Address) {
                        targets.add(broadcast)
                    }
                }
            }
        } catch (_: Exception) {
        }

        for (target in targets) {
            try {
                val packet = DatagramPacket(probeBytes, probeBytes.size, target, ProtocolV3.BEACON_PORT)
                sock.send(packet)
            } catch (_: Exception) {
            }
        }
    }

    private fun pruneAndNotify(nowMs: Long, forceNotify: Boolean) {
        var removed = false
        val iter = hosts.entries.iterator()
        while (iter.hasNext()) {
            val entry = iter.next()
            if (nowMs - entry.value.lastSeenLocalMs > ProtocolV3.BEACON_TTL_MS) {
                iter.remove()
                removed = true
            }
        }
        if (forceNotify || removed) {
            val snapshot = hosts.values
                .sortedWith(compareBy<ProtocolV3.DiscoveredHost> { it.hostName }.thenBy { it.tvIp })
            onHostsChanged(snapshot)
        }
    }

    private fun acquireMulticastLock() {
        try {
            val wm = appContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
            if (multicastLock == null) {
                multicastLock = wm.createMulticastLock("PulseStrikeDiscovery").apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (_: Exception) {
        }
    }

    private fun releaseMulticastLock() {
        try {
            if (multicastLock?.isHeld == true) {
                multicastLock?.release()
            }
        } catch (_: Exception) {
        }
    }

    companion object {
        private const val SOCKET_TIMEOUT_MS = 400
        private const val PRUNE_INTERVAL_MS = 500L
        private const val PROBE_INTERVAL_MS = 1000L
    }
}
