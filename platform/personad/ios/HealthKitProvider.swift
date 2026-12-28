// PROTOTYPE HealthKit provider over loopback HTTP.
//
// Protocol matches the Android provider:
//   GET  /manifest -> {"name":"healthkit","tools":[ToolSpec...]}
//   POST /invoke   -> {"tool_name":"...","arguments":{...}}
//                     -> {"status":"completed","result":{...}}
// Authorization: Bearer <token>.
//
// Read authorization in HealthKit is not queryable: the system returns no
// error and no data until the user grants access via requestAuthorization().
// The host app should call requestAuthorization in onboarding rather than
// treating an empty result as "no health data".

import Foundation
import HealthKit
import Network

final class HealthKitProvider {
    private let store = HKHealthStore()
    private let queue = DispatchQueue(label: "dev.solsynth.personad.healthkit")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let token = UUID().uuidString

    private(set) var baseUrl: String = ""

    private let stepType = HKQuantityType.quantityType(forIdentifier: .stepCount)!
    private let sleepType = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!

    static let manifestJSON = """
    {"name":"healthkit","tools":[
      {"name":"health_steps","title":"HealthKit steps",
       "description":"Total step count recorded by HealthKit over the last N hours (default 24, max 168).",
       "parameters":{"type":"object","properties":{"hours":{"type":"integer","description":"Hours to look back (1-168, default 24)."}}},
       "category":"health","requires_approval":true,"max_timeout_seconds":30},
      {"name":"health_sleep","title":"HealthKit sleep",
       "description":"Recent sleep samples recorded by HealthKit summarized over the last N days (default 7, max 30).",
       "parameters":{"type":"object","properties":{"days":{"type":"integer","description":"Days to look back (1-30, default 7)."}}},
       "category":"health","requires_approval":true,"max_timeout_seconds":30}
    ]}
    """

    /// Ask for read access. Call from onboarding / before first query.
    func requestAuthorization(completion: @escaping (Error?) -> Void) {
        guard HKHealthStore.isHealthDataAvailable() else {
            completion(NSError(domain: "healthkit", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "HealthKit is not available on this device"]))
            return
        }
        store.requestAuthorization(toShare: [], read: [stepType, sleepType]) { _, error in
            completion(error)
        }
    }

    func start() throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw NSError(domain: "healthkit", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "HealthKit is not available on this device"])
        }
        let listener = try NWListener(using: .tcp, on: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                if let port = self?.listener?.port?.rawValue {
                    self?.baseUrl = "http://127.0.0.1:\(port)"
                }
                ready.signal()
            } else if case .failed = state {
                ready.signal()
            }
        }
        listener.start(queue: queue)
        if ready.wait(timeout: .now() + 5) == .timedOut || baseUrl.isEmpty {
            listener.cancel()
            self.listener = nil
            throw NSError(domain: "healthkit", code: 2,
                userInfo: [NSLocalizedDescriptionKey: "health provider failed to bind a loopback port"])
        }
    }

    func stop() {
        queue.async { [weak self] in
            self?.listener?.cancel()
            self?.listener = nil
            for connection in self?.connections.values ?? [] {
                connection.cancel()
            }
            self?.connections.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                self?.connections.removeValue(forKey: id)
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(connection: connection, buffer: Data())
    }

    private func receive(connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [weak self] data, _, isComplete, error in
            guard let self else { return }
            var accumulated = buffer
            if let data { accumulated.append(data) }
            if let request = Self.parseRequest(accumulated) {
                self.respond(connection: connection, to: request)
                return
            }
            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.receive(connection: connection, buffer: accumulated)
        }
    }

    private func respond(connection: NWConnection, to request: HttpRequest) {
        guard request.headers["authorization"] == "Bearer \(token)" else {
            send(connection, status: 401, body: "{\"error\":\"unauthorized\"}")
            return
        }
        switch (request.method, request.path) {
        case ("GET", "/manifest"):
            send(connection, status: 200, body: Self.manifestJSON)
        case ("POST", "/invoke"):
            let payload = (try? JSONSerialization.jsonObject(with: Data(request.body.utf8))) as? [String: Any]
            let toolName = payload?["tool_name"] as? String ?? ""
            let arguments = payload?["arguments"] as? [String: Any] ?? [:]
            invoke(toolName: toolName, arguments: arguments) { [weak self] body in
                self?.send(connection, status: 200, body: body)
            }
        default:
            send(connection, status: 404, body: "{\"error\":\"not found\"}")
        }
    }

    private func send(_ connection: NWConnection, status: Int, body: String) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 401: reason = "Unauthorized"
        case 404: reason = "Not Found"
        default: reason = "Error"
        }
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status) \(reason)\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "Content-Length: \(bytes.count)\r\n" +
            "Connection: close\r\n\r\n"
        var response = Data(head.utf8)
        response.append(bytes)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func invoke(toolName: String, arguments: [String: Any],
                        completion: @escaping (String) -> Void) {
        switch toolName {
        case "health_steps":
            let hours = min(max(arguments["hours"] as? Int ?? 24, 1), 168)
            querySteps(hours: hours, completion: completion)
        case "health_sleep":
            let days = min(max(arguments["days"] as? Int ?? 7, 1), 30)
            querySleep(days: days, completion: completion)
        default:
            completion(Self.failure("unknown health tool: \(toolName)"))
        }
    }

    private func querySteps(hours: Int, completion: @escaping (String) -> Void) {
        let end = Date()
        let start = end.addingTimeInterval(-Double(hours) * 3600)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let query = HKStatisticsQuery(quantityType: stepType, quantitySamplePredicate: predicate,
                                      options: .cumulativeSum) { _, statistics, error in
            if let error {
                completion(Self.failure(error.localizedDescription))
                return
            }
            let count = statistics?.sumQuantity()?.doubleValue(for: .count()) ?? 0
            completion(Self.completed([
                "hours": hours,
                "steps": count,
                "start": ISO8601DateFormatter().string(from: start),
                "end": ISO8601DateFormatter().string(from: end),
            ]))
        }
        store.execute(query)
    }

    private func querySleep(days: Int, completion: @escaping (String) -> Void) {
        let end = Date()
        let start = end.addingTimeInterval(-Double(days) * 86400)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)
        let query = HKSampleQuery(sampleType: sleepType, predicate: predicate,
                                  limit: 200, sortDescriptors: [sort]) { _, samples, error in
            if let error {
                completion(Self.failure(error.localizedDescription))
                return
            }
            let formatter = ISO8601DateFormatter()
            var sessions: [[String: Any]] = []
            for case let sample as HKCategorySample in samples ?? [] {
                if !Self.isAsleep(sample.value) { continue }
                sessions.append([
                    "start": formatter.string(from: sample.startDate),
                    "end": formatter.string(from: sample.endDate),
                    "duration_seconds": Int(sample.endDate.timeIntervalSince(sample.startDate)),
                ])
            }
            completion(Self.completed(["days": days, "sessions": sessions]))
        }
        store.execute(query)
    }

    private static func isAsleep(_ raw: Int) -> Bool {
        if #available(iOS 16.0, *) {
            switch HKCategoryValueSleepAnalysis(rawValue: raw) {
            case .asleepCore, .asleepDeep, .asleepREM, .asleepUnspecified:
                return true
            default:
                return false
            }
        } else {
            return raw == HKCategoryValueSleepAnalysis.asleep.rawValue
        }
    }

    private static func completed(_ result: [String: Any]) -> String {
        let object: [String: Any] = ["status": "completed", "result": result]
        return encode(object) ?? "{\"status\":\"failed\",\"error\":\"encode failed\"}"
    }

    private static func failure(_ message: String) -> String {
        return encode(["status": "failed", "error": message]) ??
            "{\"status\":\"failed\",\"error\":\"failed\"}"
    }

    private static func encode(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    private struct HttpRequest {
        let method: String
        let path: String
        let headers: [String: String]
        let body: String
    }

    private static func parseRequest(_ data: Data) -> HttpRequest? {
        guard let marker = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data.prefix(upTo: marker.lowerBound), encoding: .utf8) else {
            return nil
        }
        let lines = head.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = marker.upperBound
        guard data.count >= bodyStart + contentLength else { return nil }
        let bodyData = data.subdata(in: bodyStart..<(bodyStart + contentLength))
        let body = String(decoding: bodyData, as: UTF8.self)
        let path = String(parts[1]).split(separator: "?").first.map(String.init) ?? "/"
        return HttpRequest(method: String(parts[0]).uppercased(), path: path,
                           headers: headers, body: body)
    }
}
