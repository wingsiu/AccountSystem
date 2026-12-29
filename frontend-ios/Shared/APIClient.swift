import Foundation

struct APIClient {
  enum ClientError: LocalizedError {
    case badURL
    case notLoggedIn
    case sessionExpired
    case httpStatus(Int, String)
    case server(String)
    case decode(String)
    case network(Error)

    var errorDescription: String? {
      switch self {
      case .badURL: return "Invalid API URL. Check the Base URL on the login screen."
      case .notLoggedIn: return "Please log in."
      case .sessionExpired: return "Session expired — please log in again."
      case .httpStatus(let code, let body):
        let snippet = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let short = snippet.count > 160 ? String(snippet.prefix(160)) + "…" : snippet
        return short.isEmpty ? "HTTP \(code)" : "HTTP \(code): \(short)"
      case .server(let msg): return msg
      case .decode(let detail): return detail
      case .network(let err): return err.localizedDescription
      }
    }
  }

  /// Detect JWT expiry / 401 so the app can return to login.
  static func isAuthFailure(_ error: Error) -> Bool {
    if case ClientError.sessionExpired = error { return true }
    if case ClientError.notLoggedIn = error { return true }
    if case ClientError.httpStatus(401, _) = error { return true }
    let msg = error.localizedDescription.lowercased()
    return msg.contains("exp claim")
      || msg.contains("expired") && (msg.contains("jwt") || msg.contains("token") || msg.contains("claim"))
      || msg.contains("unauthorized")
      || msg.contains("missing authorization")
  }

  private static func mapAuthReason(_ reason: String, status: Int? = nil) -> ClientError? {
    let lower = reason.lowercased()
    if status == 401
      || lower.contains("exp claim")
      || (lower.contains("expired") && (lower.contains("jwt") || lower.contains("claim") || lower.contains("token")))
    {
      NotificationCenter.default.post(name: .arkAdminSessionExpired, object: nil)
      return .sessionExpired
    }
    return nil
  }

  private let session: URLSession = {
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = 15
    config.timeoutIntervalForResource = 45
    config.waitsForConnectivity = false
    return URLSession(configuration: config)
  }()

  var baseURL: String {
    SharedSettings.baseURL
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
  }

  var token: String { SharedSettings.token }

  func login(username: String, password: String) async throws -> APIModels.AuthResponse {
    let url = try apiURL("/api/v1/auth/login")
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    req.timeoutInterval = 12
    let body: [String: String] = ["username": username, "password": password]
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    do {
      return try await decode(APIModels.AuthResponse.self, request: req, auth: false)
    } catch let ClientError.network(err) {
      throw mapNetworkError(err, url: url)
    }
  }

  /// Lightweight reachability check used by the login screen.
  func ping() async throws -> String {
    let url = try apiURL("/api/v1/auth/login")
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    req.timeoutInterval = 8
    req.httpBody = Data(#"{"username":"__ping__","password":"__ping__"}"#.utf8)
    do {
      let (data, response) = try await session.data(for: req)
      guard let http = response as? HTTPURLResponse else {
        throw ClientError.decode("No HTTP response from \(baseURL)")
      }
      let text = String(data: data, encoding: .utf8) ?? ""
      if http.statusCode == 401 || http.statusCode == 400 {
        return "Reachable · \(baseURL) (HTTP \(http.statusCode))"
      }
      if http.statusCode >= 400 {
        throw ClientError.httpStatus(http.statusCode, text)
      }
      return "Reachable · \(baseURL)"
    } catch let err as ClientError {
      throw err
    } catch {
      throw mapNetworkError(error, url: url)
    }
  }

  private func mapNetworkError(_ err: Error, url: URL) -> ClientError {
    let host = url.host ?? baseURL
    if let urlErr = err as? URLError {
      switch urlErr.code {
      case .timedOut:
        return .server("Timed out reaching \(host). Use Remote DDNS, or LAN only on home Wi‑Fi.")
      case .cannotConnectToHost, .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
           .dataNotAllowed:
        return .server("Cannot reach \(host). Pick Remote DDNS (ans4u.myds.me:8090). 127.0.0.1 only works in the Simulator.")
      case .appTransportSecurityRequiresSecureConnection:
        return .server("HTTP blocked by ATS for \(host). Check Info.plist NSAllowsArbitraryLoads.")
      default:
        return .server("Network error (\(urlErr.code.rawValue)) for \(host): \(urlErr.localizedDescription)")
      }
    }
    return .network(err)
  }

  func suggestFingerprints(limit: Int = 40) async throws -> [APIModels.SuggestItem] {
    let url = try apiURL("/api/v1/payer-fingerprints/suggest?limit=\(limit)")
    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    let res: APIModels.SuggestResponse = try await decode(APIModels.SuggestResponse.self, request: req)
    return res.suggestions
  }

  func parsePhoto(ocrText: String, imageData: Data? = nil) async throws -> APIModels.ParseResult {
    let url = try apiURL("/api/v1/payer-fingerprints/parse-photo")
    let boundary = "Boundary-\(UUID().uuidString)"
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    var body = Data()
    body.append(multipartField(name: "ocr_text", value: ocrText, boundary: boundary))
    if let imageData {
      body.append(multipartFile(name: "file", filename: "shot.jpg", mime: "image/jpeg", data: imageData, boundary: boundary))
    }
    body.append(Data("--\(boundary)--\r\n".utf8))
    req.httpBody = body
    return try await decode(APIModels.ParseResult.self, request: req)
  }

  func learn(
    studentId: Int,
    payeeName: String?,
    bankRef: String?,
    transactionId: Int? = nil,
    ocrText: String? = nil,
    alsoStudentIds: [Int] = []
  ) async throws -> APIModels.LearnResult {
    let extras = alsoStudentIds.filter { $0 > 0 && $0 != studentId }
    // Primary + extras in one request when NAS supports student_ids.
    var last = try await learnOnce(
      studentId: studentId,
      payeeName: payeeName,
      bankRef: bankRef,
      transactionId: transactionId,
      ocrText: ocrText,
      alsoStudentIds: extras
    )
    // Fallback: older NAS ignores student_ids — teach each co-pay student separately.
    if extras.isEmpty { return last }
    let label = last.progressLabel.lowercased()
    let taughtMany = label.contains("taught") && label.contains("student")
    if !taughtMany {
      for sid in extras {
        last = try await learnOnce(
          studentId: sid,
          payeeName: payeeName,
          bankRef: bankRef,
          transactionId: nil,
          ocrText: ocrText,
          alsoStudentIds: []
        )
      }
      last.studentId = studentId
      last.progressLabel = "\(last.progressLabel) · taught \(1 + extras.count) students (co-pay)"
    }
    return last
  }

  private func learnOnce(
    studentId: Int,
    payeeName: String?,
    bankRef: String?,
    transactionId: Int?,
    ocrText: String?,
    alsoStudentIds: [Int]
  ) async throws -> APIModels.LearnResult {
    let url = try apiURL("/api/v1/payer-fingerprints/learn")
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    var payload: [String: Any] = ["student_id": studentId]
    if let payeeName, !payeeName.isEmpty { payload["payee_name"] = payeeName }
    if let bankRef, !bankRef.isEmpty { payload["bank_ref"] = bankRef }
    if let transactionId { payload["transaction_id"] = transactionId }
    if let ocrText, !ocrText.isEmpty { payload["ocr_text"] = ocrText }
    if !alsoStudentIds.isEmpty { payload["student_ids"] = alsoStudentIds }
    req.httpBody = try JSONSerialization.data(withJSONObject: payload)
    return try await decode(APIModels.LearnResult.self, request: req)
  }

  func resetFingerprint(studentId: Int) async throws -> APIModels.LearnResult {
    let url = try apiURL("/api/v1/payer-fingerprints/reset")
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONSerialization.data(withJSONObject: ["student_id": studentId])
    return try await decode(APIModels.LearnResult.self, request: req)
  }

  func fingerprintProgress(studentId: Int) async throws -> APIModels.LearnResult {
    let url = try apiURL("/api/v1/payer-fingerprints/progress?student_id=\(studentId)")
    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    req.timeoutInterval = 12
    return try await decode(APIModels.LearnResult.self, request: req)
  }

  func searchStudents(query: String, limit: Int = 20) async throws -> [APIModels.StudentHit] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return [] }
    var comps = URLComponents(string: baseURL + "/api/v1/students")!
    comps.queryItems = [
      URLQueryItem(name: "search", value: q),
      URLQueryItem(name: "filter", value: "all"),
    ]
    guard let url = comps.url else { throw ClientError.badURL }
    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    let res: APIModels.StudentListResponse = try await decode(APIModels.StudentListResponse.self, request: req)
    return Array(res.students.prefix(limit))
  }

  /// List invoices (same API as web Payments). `payStatus`: 0=unpaid, 1=paid-not-banked, 2=paid.
  func listPayments(
    search: String? = nil,
    payStatus: Int? = nil,
    monthFrom: String = "26-03-04",
    fromDaysBack: Int = 365
  ) async throws -> APIModels.PaymentListResponse {
    var comps = URLComponents(string: baseURL + "/api/v1/payments")!
    var items: [URLQueryItem] = [
      URLQueryItem(name: "month_from", value: monthFrom),
      URLQueryItem(name: "from", value: Self.hkDate(daysBack: fromDaysBack)),
      URLQueryItem(name: "to", value: Self.hkDate(daysBack: 0)),
    ]
    let q = search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !q.isEmpty { items.append(URLQueryItem(name: "search", value: q)) }
    if let payStatus { items.append(URLQueryItem(name: "pay_status", value: String(payStatus))) }
    comps.queryItems = items
    guard let url = comps.url else { throw ClientError.badURL }
    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    req.timeoutInterval = 30
    return try await decode(APIModels.PaymentListResponse.self, request: req)
  }

  func matchPhoto(
    ocrText: String,
    payeeName: String? = nil,
    amount: Double? = nil,
    payDate: String? = nil,
    bank: Int? = nil
  ) async throws -> APIModels.MatchPhotoResponse {
    let url = try apiURL("/api/v1/payments/match-photo")
    let boundary = "Boundary-\(UUID().uuidString)"
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    var body = Data()
    body.append(multipartField(name: "ocr_text", value: ocrText, boundary: boundary))
    if let payeeName { body.append(multipartField(name: "payee_name", value: payeeName, boundary: boundary)) }
    if let amount { body.append(multipartField(name: "amount", value: String(amount), boundary: boundary)) }
    if let payDate { body.append(multipartField(name: "pay_date", value: payDate, boundary: boundary)) }
    if let bank { body.append(multipartField(name: "bank", value: String(bank), boundary: boundary)) }
    body.append(Data("--\(boundary)--\r\n".utf8))
    req.httpBody = body
    return try await decode(APIModels.MatchPhotoResponse.self, request: req)
  }

  func batchUpdate(
    bank: Int?,
    markPaid: Bool = true,
    items: [APIModels.BatchPaymentItem]
  ) async throws -> APIModels.BatchPaymentResult {
    let url = try apiURL("/api/v1/payments/batch-update")
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    let enc = JSONEncoder()
    req.httpBody = try enc.encode(APIModels.BatchPaymentRequest(bank: bank, markPaid: markPaid, items: items))
    return try await decode(APIModels.BatchPaymentResult.self, request: req)
  }

  /// Invoice PDF (same as web send-invoices download).
  func downloadInvoicePDF(transactionId: Int) async throws -> Data {
    let url = try apiURL("/api/v1/invoices/\(transactionId)/pdf")
    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    req.timeoutInterval = 60
    req.setValue("application/pdf", forHTTPHeaderField: "Accept")
    try authorize(&req)
    return try await data(for: req)
  }

  /// WhatsApp message + wa.me link for one invoice (web Send Invoices text).
  func invoiceSendInfo(transactionId: Int) async throws -> APIModels.InvoiceSendInfo {
    let url = try apiURL("/api/v1/invoices/\(transactionId)/send-info")
    var req = URLRequest(url: url)
    req.httpMethod = "GET"
    req.setValue("application/json", forHTTPHeaderField: "Accept")
    return try await decode(APIModels.InvoiceSendInfo.self, request: req)
  }

  /// Send PDF to NAS print portal (Epson). Falls back to caller using AirPrint if this fails.
  func printPortalPDF(pdfData: Data, filename: String = "invoice.pdf") async throws -> APIModels.PrintPortalResult {
    let url = try apiURL("/api/v1/print-portal/print")
    let boundary = "Boundary-\(UUID().uuidString)"
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    req.timeoutInterval = 60
    var body = Data()
    body.append(multipartField(name: "preset", value: "plain_a5l", boundary: boundary))
    body.append(multipartField(name: "color_mode", value: "monochrome", boundary: boundary))
    body.append(multipartField(name: "copies", value: "1", boundary: boundary))
    body.append(multipartFile(name: "file", filename: filename, mime: "application/pdf", data: pdfData, boundary: boundary))
    body.append(Data("--\(boundary)--\r\n".utf8))
    req.httpBody = body
    return try await decode(APIModels.PrintPortalResult.self, request: req)
  }

  func uploadReceiptPhoto(transactionId: Int, imageData: Data, payDate: String) async throws {
    let url = try apiURL("/api/v1/payments/\(transactionId)/receipt-photo")
    let boundary = "Boundary-\(UUID().uuidString)"
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    var body = Data()
    body.append(multipartField(name: "pay_date", value: payDate, boundary: boundary))
    body.append(multipartFile(name: "file", filename: "receipt.jpg", mime: "image/jpeg", data: imageData, boundary: boundary))
    body.append(Data("--\(boundary)--\r\n".utf8))
    req.httpBody = body
    try authorize(&req)
    _ = try await data(for: req)
  }

  // MARK: - Internals

  private func apiURL(_ path: String) throws -> URL {
    guard let url = URL(string: baseURL + path) else { throw ClientError.badURL }
    return url
  }

  private static func hkDate(daysBack: Int) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
    let d = cal.date(byAdding: .day, value: -daysBack, to: Date()) ?? Date()
    let c = cal.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }

  private func authorize(_ req: inout URLRequest) throws {
    let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { throw ClientError.notLoggedIn }
    req.setValue("Bearer \(t)", forHTTPHeaderField: "Authorization")
  }

  private func decode<T: Decodable>(_ type: T.Type, request: URLRequest, auth: Bool = true) async throws -> T {
    var req = request
    if auth { try authorize(&req) }
    let data = try await data(for: req)
    do {
      return try JSONDecoder().decode(T.self, from: data)
    } catch {
      if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
         let reason = obj["reason"] as? String {
        if let authErr = Self.mapAuthReason(reason) { throw authErr }
        throw ClientError.server(reason)
      }
      let snippet = String(data: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      let short = snippet.count > 180 ? String(snippet.prefix(180)) + "…" : snippet
      throw ClientError.decode(
        short.isEmpty
          ? "Could not read server response from \(baseURL)."
          : "Could not read server response from \(baseURL): \(short)"
      )
    }
  }

  private func data(for request: URLRequest) async throws -> Data {
    do {
      let (data, response) = try await session.data(for: request)
      guard let http = response as? HTTPURLResponse else {
        throw ClientError.decode("No HTTP response from \(baseURL)")
      }
      if http.statusCode >= 400 {
        let text = String(data: data, encoding: .utf8) ?? ""
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let reason = obj["reason"] as? String {
          if let authErr = Self.mapAuthReason(reason, status: http.statusCode) { throw authErr }
          throw ClientError.server(reason)
        }
        if http.statusCode == 401 {
          NotificationCenter.default.post(name: .arkAdminSessionExpired, object: nil)
          throw ClientError.sessionExpired
        }
        throw ClientError.httpStatus(http.statusCode, text)
      }
      return data
    } catch let err as ClientError {
      throw err
    } catch {
      throw ClientError.network(error)
    }
  }

  private func multipartField(name: String, value: String, boundary: String) -> Data {
    var d = Data()
    d.append(Data("--\(boundary)\r\n".utf8))
    d.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
    d.append(Data("\(value)\r\n".utf8))
    return d
  }

  private func multipartFile(name: String, filename: String, mime: String, data: Data, boundary: String) -> Data {
    var d = Data()
    d.append(Data("--\(boundary)\r\n".utf8))
    d.append(Data("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".utf8))
    d.append(Data("Content-Type: \(mime)\r\n\r\n".utf8))
    d.append(data)
    d.append(Data("\r\n".utf8))
    return d
  }
}
