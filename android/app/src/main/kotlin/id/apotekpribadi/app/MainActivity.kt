package id.apotekpribadi.app

import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import android.Manifest
import android.view.WindowManager
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import android.net.Uri
import android.os.CancellationSignal
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintDocumentInfo
import android.print.PrintManager
import android.provider.Settings
import android.os.ParcelFileDescriptor
import java.io.FileOutputStream
import android.os.Build
import android.os.Handler
import io.flutter.plugin.common.MethodCall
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
        private const val DOCUMENT_PRINT_CHANNEL = "id.apotekpribadi.app/print_document"
        private const val EXPORT_CHANNEL = "id.apotekpribadi.app/export_register_npp"
        private const val REQ_BLUETOOTH_PERMISSIONS = 4102
        private const val REQ_CREATE_CSV = 4103
        private const val CONNECT_TIMEOUT_MS = 10_000L
        private const val WRITE_TIMEOUT_MS = 15_000L
        private const val WRITE_CHUNK_SIZE = 256
        private const val WRITE_CHUNK_DELAY_MS = 15L
        private const val POINTS_PER_INCH = 72f
        private const val MM_TO_MILS = 1000f / 25.4f
        private val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val printExecutor: ExecutorService = Executors.newSingleThreadExecutor()
    private val timeoutExecutor: ScheduledExecutorService = Executors.newSingleThreadScheduledExecutor()

    private var pendingPermissionAction: (() -> Unit)? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingCsvResult: MethodChannel.Result? = null
    private var pendingCsvBytes: ByteArray? = null

    private var fotoResult: MethodChannel.Result? = null


    private fun openFoto() {
        try {
            startActivityForResult(Intent(this, FotoActivity::class.java), 7230)
        } catch (_: Exception) {
            fotoResult?.error("foto", "Kamera tidak tersedia", null)
            fotoResult = null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "id.apotekpribadi.app/privasi")
            .setMethodCallHandler { call, result ->
                if (call.method != "baca") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val bytes = call.arguments as? ByteArray
                val bitmap = bytes?.let { android.graphics.BitmapFactory.decodeByteArray(it, 0, it.size) }
                if (bitmap == null) {
                    result.success(null)
                    return@setMethodCallHandler
                }
                val reader = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
                try {
                    reader.process(InputImage.fromBitmap(bitmap, 0)).addOnCompleteListener { task ->
                        reader.close()
                        bitmap.recycle()
                        val lines = if (task.isSuccessful) task.result.textBlocks.flatMap { it.lines } else null
                        if (lines != null) {
                            for (l in lines) {
                                android.util.Log.i("UKUR_OCR", "teks=[${l.text}] n="${l.confidence}")
                            }
                        }
                        result.success(lines?.map {
                            mapOf("teks" to it.text, "nilai" to it.confidence.toDouble())
                        })
                    }
                } catch (_: Exception) {
                    reader.close()
                    bitmap.recycle()
                    result.success(null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "id.apotekpribadi.app/foto")
            .setMethodCallHandler { call, result ->
                if (call.method == "tutupPratinjau") {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    return@setMethodCallHandler result.success(null)
                }
                if (fotoResult != null) return@setMethodCallHandler result.error("busy", "Foto aktif", null)
                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                fotoResult = result
                try {
                    if (call.method == "kamera") {
                        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                            openFoto()
                        } else requestPermissions(arrayOf(Manifest.permission.CAMERA), 7231)
                    } else if (call.method == "galeri") {
                        startActivityForResult(Intent(Intent.ACTION_GET_CONTENT).setType("image/*"), 7232)
                    } else {
                        fotoResult = null
                        result.notImplemented()
                    }
                } catch (_: Exception) {
                    fotoResult = null
                    result.error("foto", "Tidak tersedia", null)
                }
            }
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
                "openAppSettings" -> {
                    openAppSettings(result)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DOCUMENT_PRINT_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "printDocument" -> {
                    val jobName = call.argument<String>("jobName")?.trim().orEmpty()
                    val pageWidthMm = call.argument<Int>("pageWidthMm") ?: 0
                    val pageHeightMm = call.argument<Int>("pageHeightMm") ?: 0
                    val rawLines = call.argument<List<Map<String, Any?>>>("lines")
                    if (jobName.isEmpty() || pageWidthMm <= 0 || pageHeightMm <= 0 || rawLines.isNullOrEmpty()) {
                        result.error("INVALID_ARGUMENT", "Nama dokumen, ukuran halaman, dan baris cetak wajib diisi.", null)
                        return@setMethodCallHandler
                    }
                    val lines = rawLines.mapNotNull { raw ->
                        val divider = raw["divider"] as? Boolean ?: false
                        val text = raw["text"] as? String
                        if (!divider && text == null) return@mapNotNull null
                        DocumentLine(
                            text = text.orEmpty(),
                            bold = raw["bold"] as? Boolean ?: false,
                            sizeSp = (raw["sizeSp"] as? Number)?.toFloat() ?: 11f,
                            align = raw["align"] as? String ?: "left",
                            divider = divider,
                        )
                    }
                    if (lines.isEmpty()) {
                        result.error("INVALID_ARGUMENT", "Baris cetak tidak valid.", null)
                        return@setMethodCallHandler
                    }
                    printDocument(jobName, pageWidthMm, pageHeightMm, lines, result)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            EXPORT_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveCsv" -> saveCsv(call, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun saveCsv(call: MethodCall, result: MethodChannel.Result) {
        val fileName = call.argument<String>("fileName")?.trim().orEmpty()
        val content = call.argument<String>("content")
        if (fileName.isEmpty() || content == null) {
            result.error("INVALID_ARGUMENT", "Nama berkas dan isi CSV wajib diisi.", null)
            return
        }
        if (pendingCsvResult != null) {
            result.error("EXPORT_BUSY", "Ekspor lain sedang berjalan. Selesaikan dialog simpan terlebih dahulu.", null)
            return
        }
        pendingCsvResult = result
        pendingCsvBytes = content.toByteArray(Charsets.UTF_8)
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "text/csv"
            putExtra(Intent.EXTRA_TITLE, fileName)
        }
        try {
            startActivityForResult(intent, REQ_CREATE_CSV)
        } catch (e: Exception) {
            pendingCsvResult = null
            pendingCsvBytes = null
            result.error(
                "EXPORT_UNAVAILABLE",
                "Tidak dapat membuka dialog simpan berkas: ${e.message}",
                null,
            )
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 7230 || requestCode == 7232) {
            val callback = fotoResult
            fotoResult = null
            val jpeg = FotoActivity.jpeg
            FotoActivity.jpeg = null
            if (callback == null) return
            if (resultCode != RESULT_OK) return callback.success(null)
            if (requestCode == 7230) return callback.success(jpeg)
            val uri = data?.data ?: return callback.success(null)
            if (uri.scheme != "content") return callback.success(null)
            Thread {
                try {
                    val out = java.io.ByteArrayOutputStream()
                    contentResolver.openInputStream(uri)!!.use { input ->
                        val buf = ByteArray(16384)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            if (out.size() + n > 10000000) throw IOException()
                            out.write(buf, 0, n)
                        }
                    }
                    runOnUiThread { callback.success(out.toByteArray()) }
                } catch (_: Exception) {
                    runOnUiThread { callback.error("foto", "Foto tidak dapat dibuka", null) }
                }
            }.start()
            return
        }
        if (requestCode != REQ_CREATE_CSV) return
        val result = pendingCsvResult
        val bytes = pendingCsvBytes
        pendingCsvResult = null
        pendingCsvBytes = null
        if (result == null) return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        try {
            contentResolver.openOutputStream(uri)?.use { stream ->
                stream.write(bytes ?: ByteArray(0))
                stream.flush()
            }
            result.success(uri.toString())
        } catch (e: Exception) {
            result.error(
                "WRITE_FAILED",
                "Gagal menulis berkas CSV: ${e.message}",
                null,
            )
        }
    }

    private data class DocumentLine(
        val text: String,
        val bold: Boolean,
        val sizeSp: Float,
        val align: String,
        val divider: Boolean,
    )

    private data class VisualLine(
        val text: String?,
        val bold: Boolean,
        val sizePt: Float,
        val align: String,
        val divider: Boolean,
        val height: Float,
    )

    private fun printDocument(
        jobName: String,
        pageWidthMm: Int,
        pageHeightMm: Int,
        lines: List<DocumentLine>,
        result: MethodChannel.Result,
    ) {
        try {
            val printManager = getSystemService(Context.PRINT_SERVICE) as? PrintManager
            if (printManager == null) {
                result.error("PRINT_UNAVAILABLE", "Layanan cetak Android tidak tersedia di perangkat ini.", null)
                return
            }
            val requestedWidthMils = (pageWidthMm * MM_TO_MILS).toInt().coerceAtLeast(1000)
            val requestedHeightMils = (pageHeightMm * MM_TO_MILS).toInt().coerceAtLeast(1000)
            val defaultMediaSize = if (pageWidthMm == 210 && pageHeightMm == 297) {
                PrintAttributes.MediaSize.ISO_A4
            } else {
                PrintAttributes.MediaSize(
                    "APOTEK_NOTA_${pageWidthMm}X$pageHeightMm",
                    "Nota ${pageWidthMm}mm",
                    requestedWidthMils,
                    requestedHeightMils,
                )
            }
            val attributes = PrintAttributes.Builder()
                .setMediaSize(defaultMediaSize)
                .setResolution(PrintAttributes.Resolution("apotek", "Apotek", 300, 300))
                .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
                .build()
            val monospace = pageWidthMm <= 120
            val defaultMarginPt = if (monospace) mmToPoints(4f) else mmToPoints(10f)
            val adapter = object : PrintDocumentAdapter() {
                private var pages: List<IntRange> = emptyList()
                private var visual: List<VisualLine> = emptyList()
                private var pageWidthPt = mmToPoints(pageWidthMm.toFloat())
                private var pageHeightPt = mmToPoints(pageHeightMm.toFloat())
                private var leftMarginPt = defaultMarginPt
                private var topMarginPt = defaultMarginPt
                private var contentWidthPt = (pageWidthPt - 2f * defaultMarginPt).coerceAtLeast(24f)

                override fun onLayout(
                    oldAttributes: PrintAttributes?,
                    newAttributes: PrintAttributes,
                    cancellationSignal: CancellationSignal,
                    callback: LayoutResultCallback,
                    extras: android.os.Bundle?,
                ) {
                    if (cancellationSignal.isCanceled) {
                        callback.onLayoutCancelled()
                        return
                    }
                    val media = newAttributes.mediaSize ?: defaultMediaSize
                    pageWidthPt = milsToPoints(media.widthMils).coerceAtLeast(72f)
                    pageHeightPt = milsToPoints(media.heightMils).coerceAtLeast(72f)
                    val minMargins = newAttributes.minMargins
                    leftMarginPt = maxOf(milsToPoints(minMargins?.leftMils ?: 0), defaultMarginPt)
                    val rightMarginPt = maxOf(milsToPoints(minMargins?.rightMils ?: 0), defaultMarginPt)
                    topMarginPt = maxOf(milsToPoints(minMargins?.topMils ?: 0), defaultMarginPt)
                    val bottomMarginPt = maxOf(milsToPoints(minMargins?.bottomMils ?: 0), defaultMarginPt)
                    val availWidth = (pageWidthPt - leftMarginPt - rightMarginPt).coerceAtLeast(24f)
                    // Saat Nota 80 mm dicetak ke kertas A4 (mis. HP DeskJet 2775), pertahankan lebar kolom 80 mm agar proporsional.
                    contentWidthPt = if (monospace) {
                        val targetReceiptWidth = (mmToPoints(pageWidthMm.toFloat()) - 2f * mmToPoints(4f)).coerceAtLeast(24f)
                        minOf(availWidth, targetReceiptWidth)
                    } else {
                        availWidth
                    }
                    val contentHeight = (pageHeightPt - topMarginPt - bottomMarginPt).coerceAtLeast(24f)
                    visual = buildVisualLines(lines, contentWidthPt, monospace)
                    pages = paginate(visual, contentHeight)
                    if (cancellationSignal.isCanceled) {
                        callback.onLayoutCancelled()
                        return
                    }
                    val info = PrintDocumentInfo.Builder("$jobName.pdf")
                        .setContentType(PrintDocumentInfo.CONTENT_TYPE_DOCUMENT)
                        .setPageCount(pages.size.coerceAtLeast(1))
                        .build()
                    callback.onLayoutFinished(info, true)
                }

                override fun onWrite(
                    writtenPages: Array<out PageRange>,
                    destination: ParcelFileDescriptor,
                    cancellationSignal: CancellationSignal,
                    callback: WriteResultCallback,
                ) {
                    if (cancellationSignal.isCanceled) {
                        callback.onWriteCancelled()
                        return
                    }
                    if (pages.isEmpty()) {
                        callback.onWriteFailed("Dokumen tidak memiliki baris yang dapat dicetak.")
                        return
                    }
                    val pdf = PdfDocument()
                    try {
                        val allPages = writtenPages.isEmpty() ||
                            writtenPages.any { it.start == 0 && it.end == Int.MAX_VALUE }
                        val selected = if (allPages) {
                            pages.indices.toList()
                        } else {
                            writtenPages.flatMap { range ->
                                if (range.start > range.end) {
                                    emptyList()
                                } else {
                                    val from = range.start.coerceIn(0, pages.size - 1)
                                    val to = range.end.coerceIn(from, pages.size - 1)
                                    (from..to).toList()
                                }
                            }.distinct().sorted()
                        }
                        if (selected.isEmpty()) {
                            callback.onWriteFinished(emptyArray())
                            return
                        }
                        for (index in selected) {
                            if (cancellationSignal.isCanceled) {
                                callback.onWriteCancelled()
                                return
                            }
                            val pageInfo = PdfDocument.PageInfo.Builder(
                                pageWidthPt.toInt().coerceAtLeast(1),
                                pageHeightPt.toInt().coerceAtLeast(1),
                                index + 1,
                            ).create()
                            val page = pdf.startPage(pageInfo)
                            drawPage(
                                canvas = page.canvas,
                                visual = visual,
                                range = pages[index],
                                contentLeft = leftMarginPt,
                                contentWidth = contentWidthPt,
                                topMargin = topMarginPt,
                                monospace = monospace,
                            )
                            pdf.finishPage(page)
                        }
                        if (cancellationSignal.isCanceled) {
                            callback.onWriteCancelled()
                            return
                        }
                        FileOutputStream(destination.fileDescriptor).use { output ->
                            pdf.writeTo(output)
                            output.flush()
                        }
                        callback.onWriteFinished(selected.map { PageRange(it, it) }.toTypedArray())
                    } catch (e: Exception) {
                        callback.onWriteFailed(e.message ?: "Gagal membuat PDF.")
                    } finally {
                        pdf.close()
                    }
                }
            }
            printManager.print(jobName, adapter, attributes)
            result.success("dialog_dibuka")
        } catch (e: Exception) {
            result.error("PRINT_FAILED", e.message ?: "Dialog cetak gagal dibuka.", null)
        }
    }

    private fun textPaint(sizePt: Float, bold: Boolean, monospace: Boolean, align: String): Paint {
        return Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.BLACK
            textSize = sizePt.coerceAtLeast(6f)
            val base = if (monospace) Typeface.MONOSPACE else Typeface.DEFAULT
            typeface = if (bold) Typeface.create(base, Typeface.BOLD) else base
            textAlign = when (align) {
                "center" -> Paint.Align.CENTER
                "right" -> Paint.Align.RIGHT
                else -> Paint.Align.LEFT
            }
        }
    }

    private fun buildVisualLines(
        lines: List<DocumentLine>,
        maxWidth: Float,
        monospace: Boolean,
    ): List<VisualLine> {
        val out = mutableListOf<VisualLine>()
        for (line in lines) {
            val size = line.sizeSp.coerceAtLeast(6f)
            if (line.divider) {
                out.add(VisualLine(null, false, size, line.align, true, size * 1.2f))
                continue
            }
            val paint = textPaint(size, line.bold, monospace, line.align)
            for (paragraph in line.text.split(Regex("\\r?\\n"))) {
                for (segment in wrapText(paragraph, paint, maxWidth)) {
                    out.add(VisualLine(segment, line.bold, size, line.align, false, size * 1.35f))
                }
            }
        }
        return out
    }

    private fun wrapText(text: String, paint: Paint, maxWidth: Float): List<String> {
        if (text.isEmpty()) return listOf("")
        if (paint.measureText(text) <= maxWidth) return listOf(text)
        val out = mutableListOf<String>()
        var current = StringBuilder()
        fun flush() {
            if (current.isNotEmpty()) {
                out.add(current.toString())
                current = StringBuilder()
            }
        }
        for (word in text.split(' ')) {
            val candidate = if (current.isEmpty()) word else "$current $word"
            if (paint.measureText(candidate) <= maxWidth) {
                current = StringBuilder(candidate)
                continue
            }
            flush()
            if (paint.measureText(word) <= maxWidth) {
                current = StringBuilder(word)
                continue
            }
            var rest = word
            while (rest.isNotEmpty()) {
                val count = paint.breakText(rest, true, maxWidth, null)
                if (count <= 0) {
                    out.add(rest)
                    break
                }
                out.add(rest.substring(0, count))
                rest = rest.substring(count)
            }
        }
        flush()
        return out.ifEmpty { listOf("") }
    }

    private fun paginate(visual: List<VisualLine>, contentHeight: Float): List<IntRange> {
        if (visual.isEmpty()) return emptyList()
        val pages = mutableListOf<IntRange>()
        var start = 0
        var used = 0f
        visual.forEachIndexed { index, line ->
            if (used + line.height > contentHeight && index > start) {
                pages.add(start until index)
                start = index
                used = 0f
            }
            used += line.height
        }
        pages.add(start until visual.size)
        return pages
    }

    private fun drawPage(
        canvas: android.graphics.Canvas,
        visual: List<VisualLine>,
        range: IntRange,
        contentLeft: Float,
        contentWidth: Float,
        topMargin: Float,
        monospace: Boolean,
    ) {
        var y = topMargin
        for (index in range) {
            val line = visual[index]
            if (line.divider) {
                val paint = Paint().apply {
                    color = android.graphics.Color.BLACK
                    strokeWidth = 0.6f
                }
                val lineY = y + line.height / 2f
                canvas.drawLine(contentLeft, lineY, contentLeft + contentWidth, lineY, paint)
            } else {
                val paint = textPaint(line.sizePt, line.bold, monospace, line.align)
                val x = when (line.align) {
                    "center" -> contentLeft + contentWidth / 2f
                    "right" -> contentLeft + contentWidth
                    else -> contentLeft
                }
                canvas.drawText(line.text.orEmpty(), x, y + line.sizePt * 1.05f, paint)
            }
            y += line.height
        }
    }

    private fun mmToPoints(mm: Float): Float = mm * POINTS_PER_INCH / 25.4f

    private fun milsToPoints(mils: Int): Float = mils / 1000f * POINTS_PER_INCH

    private fun openAppSettings(result: MethodChannel.Result) {
        try {
            val intent = Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", packageName, null),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success(true)
        } catch (e: Exception) {
            result.error(
                "OPEN_SETTINGS_FAILED",
                "Tidak dapat membuka Setelan Aplikasi: ${e.message ?: e::class.java.simpleName}",
                null,
            )
        }
    }

    private fun requiredBluetoothPermissions(): List<String> {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            return listOf(Manifest.permission.BLUETOOTH_CONNECT)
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
        if (requestCode == 7231) {
            val callback = fotoResult
            if (callback == null) return
            if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
                openFoto()
            } else {
                fotoResult = null
                callback.error("izin", "Izin kamera ditolak", null)
            }
            return
        }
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
            var connectTimeoutTask: ScheduledFuture<*>? = null
            var timeoutTask: ScheduledFuture<*>? = null
            try {
                val device = adapter.getRemoteDevice(address)
                try {
                    adapter.cancelDiscovery()
                } catch (_: SecurityException) {
                }
                socket = device.createRfcommSocketToServiceRecord(SPP_UUID)
                val activeSocket = socket
                connectTimeoutTask = timeoutExecutor.schedule(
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
                connectTimeoutTask.cancel(false)
                if (timedOut.get()) {
                    return@execute
                }
                timeoutTask = timeoutExecutor.schedule(
                    {
                        timedOut.set(true)
                        try {
                            activeSocket.close()
                        } catch (_: IOException) {
                        }
                        sendError(
                            "PRINT_TIMEOUT",
                            "Pengiriman data cetak ke printer Bluetooth melebihi batas waktu (15 detik). Periksa kertas dan koneksi printer.",
                        )
                    },
                    WRITE_TIMEOUT_MS,
                    TimeUnit.MILLISECONDS,
                )
                val out = activeSocket.outputStream
                var offset = 0
                while (offset < bytes.size) {
                    if (timedOut.get() || Thread.currentThread().isInterrupted) {
                        return@execute
                    }
                    val chunkLen = minOf(WRITE_CHUNK_SIZE, bytes.size - offset)
                    out.write(bytes, offset, chunkLen)
                    out.flush()
                    offset += chunkLen
                    if (offset < bytes.size) {
                        Thread.sleep(WRITE_CHUNK_DELAY_MS)
                    }
                }
                timeoutTask.cancel(false)
                if (timedOut.get()) {
                    return@execute
                }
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
                        "Koneksi atau pengiriman data ke printer Bluetooth melebihi batas waktu. Pastikan printer menyala dan berada dalam jangkauan.",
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
                connectTimeoutTask?.cancel(false)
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
