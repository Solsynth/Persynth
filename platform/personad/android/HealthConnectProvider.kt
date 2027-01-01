package dev.solsynth.pet.personad

import android.content.Context
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.StepsRecord
import androidx.health.connect.client.request.AggregateRequest
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.time.Duration
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * PROTOTYPE loopback HTTP tool provider that exposes Health Connect data to
 * personad.
 *
 * Protocol (shared with all native providers):
 *   GET  /manifest  -> {"name":"...","tools":[contract.ToolSpec...]}
 *   POST /invoke    -> request  {"tool_name":"...","arguments":{...}}
 *                      response {"status":"completed","result":{...}}
 * Authorization: Bearer <token>, where <token> is generated per start().
 *
 * The app still needs a Health Connect permission onboarding screen (use
 * PermissionController.createRequestPermissionResultContract() in an Activity
 * and request the same permissions returned by requiredPermissions()).
 */
class HealthConnectProvider(private val context: Context) {
    private var server: ServerSocket? = null
    private var acceptThread: Thread? = null
    private val running = AtomicBoolean(false)
    private val workers = Executors.newFixedThreadPool(3)

    var baseUrl: String = ""
        private set
    var token: String = ""
        private set

    private val requiredPermissions: Set<String> = setOf(
        HealthPermission.getReadPermission(StepsRecord::class),
        HealthPermission.getReadPermission(SleepSessionRecord::class),
    )

    fun start() {
        if (!running.compareAndSet(false, true)) return
        token = UUID.randomUUID().toString()
        val socket = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        server = socket
        baseUrl = "http://127.0.0.1:${socket.localPort}"
        acceptThread = Thread {
            while (running.get() && !socket.isClosed) {
                try {
                    val client = socket.accept()
                    workers.submit { client.use { handleClient(it) } }
                } catch (_: Exception) {
                    if (!running.get()) break
                }
            }
        }.apply {
            name = "personad-health-provider"
            isDaemon = true
            start()
        }
    }

    fun stop() {
        if (!running.compareAndSet(true, false)) return
        try {
            server?.close()
        } catch (_: Exception) {
        }
        server = null
        workers.shutdownNow()
    }

    private fun handleClient(socket: Socket) {
        socket.soTimeout = 10_000
        val input = BufferedInputStream(socket.getInputStream())
        val request = readRequest(input) ?: return
        val output = socket.getOutputStream()
        if (request.headers["authorization"] != "Bearer $token") {
            writeJson(output, 401, """{"error":"unauthorized"}""")
            return
        }
        try {
            when {
                request.method == "GET" && request.path == "/manifest" ->
                    writeJson(output, 200, manifest().toString())

                request.method == "POST" && request.path == "/invoke" -> {
                    val body = JSONObject(request.body.ifBlank { "{}" })
                    val toolName = body.optString("tool_name")
                    val arguments = body.optJSONObject("arguments") ?: JSONObject()
                    val result = invoke(toolName, arguments)
                    writeJson(output, 200, result.toString())
                }

                else -> writeJson(output, 404, """{"error":"not found"}""")
            }
        } catch (error: Exception) {
            val failure = JSONObject()
                .put("status", "failed")
                .put("error", error.message ?: error.javaClass.simpleName)
            writeJson(output, 200, failure.toString())
        }
    }

    private fun manifest(): JSONObject {
        val tools = JSONArray()
        tools.put(
            JSONObject()
                .put("name", "health_steps")
                .put("title", "Health Connect steps")
                .put("description", "Total step count recorded by Health Connect over the last N hours (default 24, max 168).")
                .put("parameters", JSONObject(
                    """{"type":"object","properties":{"hours":{"type":"integer","description":"Hours to look back (1-168, default 24)."}}}"""
                ))
                .put("category", "health")
                .put("requires_approval", true)
                .put("max_timeout_seconds", 30),
        )
        tools.put(
            JSONObject()
                .put("name", "health_sleep")
                .put("title", "Health Connect sleep")
                .put("description", "Recent sleep sessions recorded by Health Connect with duration and timestamps (default 7 days, max 30).")
                .put("parameters", JSONObject(
                    """{"type":"object","properties":{"days":{"type":"integer","description":"Days to look back (1-30, default 7)."}}}"""
                ))
                .put("category", "health")
                .put("requires_approval", true)
                .put("max_timeout_seconds", 30),
        )
        return JSONObject()
            .put("name", "health_connect")
            .put("tools", tools)
    }

    private fun invoke(toolName: String, arguments: JSONObject): JSONObject {
        val sdkStatus = HealthConnectClient.getSdkStatus(context)
        if (sdkStatus != HealthConnectClient.SDK_AVAILABLE) {
            return failure("Health Connect is not available on this device")
        }
        val client = HealthConnectClient.getOrCreate(context)
        return runBlocking {
            val granted = client.permissionController.getGrantedPermissions()
            val missing = requiredPermissions.filterNot { it in granted }
            if (missing.isNotEmpty()) {
                return@runBlocking failure("Health Connect permission not granted; open Snya health setup to allow steps and sleep")
            }
            when (toolName) {
                "health_steps" -> {
                    val hours = arguments.optInt("hours", 24).coerceIn(1, 168).toLong()
                    val end = Instant.now()
                    val start = end.minus(Duration.ofHours(hours))
                    val request = AggregateRequest(
                        metrics = setOf(StepsRecord.COUNT_TOTAL),
                        timeRangeFilter = TimeRangeFilter.between(start, end),
                    )
                    val response = client.aggregate(request)
                    val steps = response[StepsRecord.COUNT_TOTAL] ?: 0L
                    completed(JSONObject()
                        .put("hours", hours)
                        .put("steps", steps)
                        .put("start", start.toString())
                        .put("end", end.toString()))
                }

                "health_sleep" -> {
                    val days = arguments.optInt("days", 7).coerceIn(1, 30).toLong()
                    val end = Instant.now()
                    val start = end.minus(Duration.ofDays(days))
                    val records = mutableListOf<SleepSessionRecord>()
                    var pageToken: String? = null
                    do {
                        val page = client.readRecords(
                            ReadRecordsRequest(
                                recordType = SleepSessionRecord::class,
                                timeRangeFilter = TimeRangeFilter.between(start, end),
                                ascendingOrder = false,
                                pageSize = 50,
                                pageToken = pageToken,
                            )
                        )
                        records.addAll(page.records)
                        pageToken = page.pageToken
                    } while (pageToken != null && records.size < 100)
                    val sessions = JSONArray()
                    for (record in records) {
                        sessions.put(
                            JSONObject()
                                .put("start", record.startTime.toString())
                                .put("end", record.endTime.toString())
                                .put("duration_seconds", Duration.between(record.startTime, record.endTime).seconds)
                        )
                    }
                    completed(JSONObject().put("days", days).put("sessions", sessions))
                }

                else -> failure("unknown health tool: $toolName")
            }
        }
    }

    private fun completed(result: JSONObject): JSONObject =
        JSONObject().put("status", "completed").put("result", result)

    private fun failure(message: String): JSONObject =
        JSONObject().put("status", "failed").put("error", message)

    private data class HttpRequest(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
        val body: String,
    )

    private fun readRequest(input: InputStream): HttpRequest? {
        val raw = StringBuilder()
        var matched = 0
        while (matched < 4) {
            val value = input.read()
            if (value < 0) return null
            raw.append(value.toChar())
            matched = when {
                value == '\r'.code && (matched == 0 || matched == 2) -> matched + 1
                value == '\n'.code && (matched == 1 || matched == 3) -> matched + 1
                else -> 0
            }
            if (raw.length > 32 * 1024) return null
        }
        val lines = raw.toString().split("\r\n")
        val requestLine = lines.firstOrNull()?.split(" ") ?: return null
        if (requestLine.size < 2) return null
        val headers = mutableMapOf<String, String>()
        for (line in lines.drop(1)) {
            val index = line.indexOf(':')
            if (index <= 0) continue
            headers[line.substring(0, index).trim().lowercase()] = line.substring(index + 1).trim()
        }
        val length = headers["content-length"]?.toIntOrNull()?.coerceIn(0, 1_000_000) ?: 0
        val bodyBytes = ByteArray(length)
        var read = 0
        while (read < length) {
            val count = input.read(bodyBytes, read, length - read)
            if (count < 0) break
            read += count
        }
        return HttpRequest(
            method = requestLine[0].uppercase(),
            path = requestLine[1].substringBefore('?'),
            headers = headers,
            body = String(bodyBytes, 0, read, Charsets.UTF_8),
        )
    }

    private fun writeJson(output: OutputStream, status: Int, body: String) {
        val bytes = body.toByteArray(Charsets.UTF_8)
        val reason = when (status) {
            200 -> "OK"
            401 -> "Unauthorized"
            404 -> "Not Found"
            else -> "Error"
        }
        val headers = buildString {
            append("HTTP/1.1 $status $reason\r\n")
            append("Content-Type: application/json; charset=utf-8\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Connection: close\r\n")
            append("\r\n")
        }
        output.write(headers.toByteArray(Charsets.US_ASCII))
        output.write(bytes)
        output.flush()
    }
}
