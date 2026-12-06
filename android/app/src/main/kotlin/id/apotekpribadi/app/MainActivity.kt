package id.apotekpribadi.app

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    companion object {
        private const val PRINTER_CHANNEL = "id.apotekpribadi.app/thermal_printer"
        private const val REQ_BLUETOOTH_PERMISSIONS = 4102
        private const val CONNECT_TIMEOUT_MS = 10_000L
        private val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val printExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val timeoutExecutor: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor()

    private var pendingPermissionAction: (() -> Unit)? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PRINTER_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "listPairedDevices" -> {
                    runWithBluetoothPermission(result) {
                        listPairedDevices(result)
                    }
                }
                "printBytes" -> {
                    val address = call.argument<String>("address")?.trim()?.uppercase(Locale.ROOT).orEmpty()
                    val bytes = call.argument<ByteArray>("bytes")
                    if (address.isEmpty() || bytes == null || bytes.isEmpty()) {
                        result.error(
                            "INVALID_ARGUMENT",
                            "Alamat printer dan data ESC/POS wajib diisi.",
                            null,
                        )
                        return@setMethodCallHandler
                    }
                    runWithBluetoothPermission(result) {
                        printBytes(address, bytes, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun requiredBluetoothPermissions(): List<String> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return listOf(
                Manifest.permission.BLUETOOTH_CONNECT,
                Manifest.permission.BLUETOOTH_SCAN,
            )
        }
        return emptyList()
    }

    private fun hasAllPermissions(permissions: List<String>): Boolean {
        return permissions.all {
            checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun runWithBluetoothPermission(
        result: MethodChannel.Result,
        action: () -> Unit,
    ) {
        val needed = requiredBluetoothPermissions()
        if (needed.isEmpty() || hasAllPermissions(needed)) {
            action()
            return
        }
        if (pendingPermissionResult != null) {
            result.error(
                "PERMISSION_BUSY",
                "Permintaan izin Bluetooth sebelumnya masih menunggu respons.",
                null,
            )
            return
        }
        pendingPermissionResult = result
        pendingPermissionAction = action
        requestPermissions(needed.toTypedArray(), REQ_BLUETOOTH_PERMISSIONS)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == REQ_BLUETOOTH_PERMISSIONS) {
            val result = pendingPermissionResult
            val action = pendingPermissionAction
            pendingPermissionResult = null
            pendingPermissionAction = null
            val granted = grantResults.isNotEmpty() &&
                grantResults.all { it == PackageManager.PERMISSION_GRANTED }
            if (granted && action != null) {
                action()
            } else {
                result?.error(
                    "PERMISSION_DENIED",
                    "Izin Bluetooth (Perangkat Terdekat) ditolak. Aktifkan izin di Setelan Aplikasi.",
                    null,
                )
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun getBluetoothAdapterOrError(result: MethodChannel.Result): BluetoothAdapter? {
        val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        val adapter = manager?.adapter
        if (adapter == null) {
            result.error(
                "BLUETOOTH_UNAVAILABLE",
                "Perangkat tidak mendukung Bluetooth Classic.",
                null,
            )
            return null
        }
        if (!adapter.isEnabled) {
            result.error(
                "BLUETOOTH_DISABLED",
                "Bluetooth sedang mati. Aktifkan Bluetooth terlebih dahulu.",
                null,
            )
            return null
        }
        return adapter
    }

    @SuppressLint("MissingPermission")
    private fun listPairedDevices(result: MethodChannel.Result) {
        val adapter = getBluetoothAdapterOrError(result) ?: return
        try {
            val bonded = adapter.bondedDevices.orEmpty()
            val devices = bonded.map { device ->
                mapOf(
                    "name" to (device.name ?: "Printer Bluetooth"),
                    "address" to device.address,
                )
            }.sortedBy { it["name"]?.lowercase().orEmpty() }
            result.success(devices)
        } catch (e: SecurityException) {
            result.error(
                "PERMISSION_DENIED",
                "Akses perangkat Bluetooth ditolak: ${e.message}",
                null,
            )
        }
    }

    @SuppressLint("MissingPermission")
    private fun printBytes(
        address: String,
        bytes: ByteArray,
        result: MethodChannel.Result,
    ) {
        val adapter = getBluetoothAdapterOrError(result) ?: return
        val resultSent = AtomicBoolean(false)
        val timedOut = AtomicBoolean(false)

        fun sendSuccess() {
            if (resultSent.compareAndSet(false, true)) {
                mainHandler.post { result.success(true) }
            }
        }

        fun sendError(code: String, message: String) {
            if (resultSent.compareAndSet(false, true)) {
                mainHandler.post { result.error(code, message, null) }
            }
        }

        printExecutor.execute {
            var socket: BluetoothSocket? = null
            var timeoutTask: ScheduledFuture<*>? = null
            try {
                val device = adapter.getRemoteDevice(address)
                try {
                    adapter.cancelDiscovery()
                } catch (_: SecurityException) {
                }
                socket = device.createRfcommSocketToServiceRecord(SPP_UUID)
                val activeSocket = socket
                timeoutTask = timeoutExecutor.schedule(
                    {
                        timedOut.set(true)
                        try {
                            activeSocket.close()
                        } catch (_: IOException) {
                        }
                        sendError(
                            "PRINT_TIMEOUT",
                            "Koneksi ke printer Bluetooth melebihi batas waktu (10 detik). Pastikan printer menyala dan berada dalam jangkauan.",
                        )
                    },
                    CONNECT_TIMEOUT_MS,
                    TimeUnit.MILLISECONDS,
                )
                activeSocket.connect()
                if (timedOut.get()) {
                    return@execute
                }
                val out = activeSocket.outputStream
                out.write(bytes)
                out.flush()
                timeoutTask.cancel(false)
                if (timedOut.get()) {
                    return@execute
                }
                // Beri jeda singkat agar buffer SPP printer thermal selesai terkirim sebelum socket ditutup.
                Thread.sleep(200)
                sendSuccess()
            } catch (e: IllegalArgumentException) {
                sendError(
                    "INVALID_ADDRESS",
                    "Alamat MAC printer tidak valid: $address",
                )
            } catch (e: SecurityException) {
                sendError(
                    "PERMISSION_DENIED",
                    "Izin Bluetooth ditolak saat mencetak: ${e.message}",
                )
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                sendError(
                    "PRINT_INTERRUPTED",
                    "Proses cetak dihentikan sebelum selesai.",
                )
            } catch (e: IOException) {
                if (timedOut.get()) {
                    sendError(
                        "PRINT_TIMEOUT",
                        "Koneksi atau pengiriman data ke printer Bluetooth melebihi batas waktu (10 detik). Pastikan printer menyala dan berada dalam jangkauan.",
                    )
                } else {
                    sendError(
                        "PRINT_IO_ERROR",
                        "Gagal terhubung atau mengirim data ke printer ($address): ${e.message}",
                    )
                }
            } catch (e: Exception) {
                sendError(
                    "PRINT_UNEXPECTED_ERROR",
                    "Terjadi kesalahan tak terduga saat mencetak ke printer ($address): ${e.message ?: e::class.java.simpleName}",
                )
            } finally {
                timeoutTask?.cancel(false)
                try {
                    socket?.close()
                } catch (_: IOException) {
                }
            }
        }
    }

    override fun onDestroy() {
        timeoutExecutor.shutdownNow()
        printExecutor.shutdownNow()
        super.onDestroy()
    }
}
