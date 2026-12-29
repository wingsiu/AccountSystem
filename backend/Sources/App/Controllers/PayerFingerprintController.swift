import Fluent
import SQLKit
import Vapor

struct PayerFingerprintController {
  struct LearnBody: Content {
    var studentId: Int?
    /// Extra students who share the same payer (one parent → several kids).
    var studentIds: [Int]?
    var transactionId: Int?
    var payeeName: String?
    var bankRef: String?
    var ocrText: String?
    enum CodingKeys: String, CodingKey {
      case studentId = "student_id"
      case studentIds = "student_ids"
      case transactionId = "transaction_id"
      case payeeName = "payee_name"
      case bankRef = "bank_ref"
      case ocrText = "ocr_text"
    }
  }

  struct SuggestItem: Content {
    var studentId: Int
    var studentName: String
    var reason: String
    var priority: Int
    var recentTransactionId: Int?
    var payeeNameCount: Int
    var tokenCount: Int
    var sampleCount: Int
    var enough: Bool
    var progressLabel: String
    enum CodingKeys: String, CodingKey {
      case studentId = "student_id"
      case studentName = "student_name"
      case reason
      case priority
      case recentTransactionId = "recent_transaction_id"
      case payeeNameCount = "payee_name_count"
      case tokenCount = "token_count"
      case sampleCount = "sample_count"
      case enough
      case progressLabel = "progress_label"
    }
  }

  struct SuggestResponse: Content {
    var suggestions: [SuggestItem]
  }

  /// Teach an unknown bank FPS / payee name → student (optional invoice).
  func learn(req: Request) async throws -> PayerFingerprintStore.LearnResult {
    let body = try req.content.decode(LearnBody.self)
    guard let db = req.db as? SQLDatabase else {
      throw Abort(.internalServerError, reason: "DB does not support SQL")
    }

    struct Meta: Decodable {
      var studentId: Int?
      var studentName: String?
      enum CodingKeys: String, CodingKey {
        case studentId = "student_id"
        case studentName = "student_name"
      }
    }

    var studentId = body.studentId
    var studentName: String?

    if let tid = body.transactionId {
      let sql = """
        SELECT t.student_id, us.student_name
        FROM transactions t
        JOIN user_students us ON us.id = t.student_id
        WHERE t.id = \(tid)
        LIMIT 1
        """
      guard let meta = try await db.raw(SQLQueryString(sql)).all(decoding: Meta.self).first,
            let sid = meta.studentId else {
        throw Abort(.notFound, reason: "Transaction \(tid) not found")
      }
      if studentId == nil { studentId = sid }
      studentName = meta.studentName
      if let given = body.studentId, given != sid {
        throw Abort(.badRequest, reason: "student_id does not match transaction \(tid)")
      }
    } else if let sid = studentId {
      let sql = """
        SELECT id AS student_id, student_name
        FROM user_students WHERE id = \(sid) LIMIT 1
        """
      guard let meta = try await db.raw(SQLQueryString(sql)).all(decoding: Meta.self).first else {
        throw Abort(.notFound, reason: "Student \(sid) not found")
      }
      studentName = meta.studentName
    }

    guard let studentId else {
      throw Abort(.badRequest, reason: "student_id or transaction_id required")
    }

    let payee = body.payeeName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let bankRef = body.bankRef?.trimmingCharacters(in: .whitespacesAndNewlines)
    let ocr = body.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines)
    guard (payee?.isEmpty == false) || (bankRef?.isEmpty == false) || (ocr?.isEmpty == false) else {
      throw Abort(.badRequest, reason: "payee_name, bank_ref, or ocr_text required")
    }

    var allIds = [studentId]
    for extra in body.studentIds ?? [] where extra > 0 && !allIds.contains(extra) {
      allIds.append(extra)
    }

    var last = try PayerFingerprintStore.learn(
      studentId: studentId,
      studentName: studentName,
      transactionId: body.transactionId,
      payeeName: payee,
      extraHintText: bankRef,
      ocrText: ocr
    )

    for sid in allIds where sid != studentId {
      let sql = """
        SELECT id AS student_id, student_name
        FROM user_students WHERE id = \(sid) LIMIT 1
        """
      let name = try await db.raw(SQLQueryString(sql)).all(decoding: Meta.self).first?.studentName
      last = try PayerFingerprintStore.learn(
        studentId: sid,
        studentName: name,
        transactionId: nil,
        payeeName: payee,
        extraHintText: bankRef,
        ocrText: ocr
      )
    }

    if allIds.count > 1 {
      last.progressLabel += " · taught \(allIds.count) students"
    }
    return last
  }

  /// Wipe fingerprints for a student (wrong photos / start over).
  func reset(req: Request) async throws -> PayerFingerprintStore.LearnResult {
    struct Body: Content {
      var studentId: Int?
      enum CodingKeys: String, CodingKey {
        case studentId = "student_id"
      }
    }
    let body = try req.content.decode(Body.self)
    guard let studentId = body.studentId, studentId > 0 else {
      throw Abort(.badRequest, reason: "student_id required")
    }
    return try PayerFingerprintStore.reset(studentId: studentId)
  }

  /// Current fingerprint progress for one student (works even if not in suggest list).
  func progress(req: Request) async throws -> ProgressResponse {
    guard let studentId = req.query[Int.self, at: "student_id"], studentId > 0 else {
      throw Abort(.badRequest, reason: "student_id required")
    }
    let p = PayerFingerprintStore.progress(forStudentId: studentId)
    return ProgressResponse(
      studentId: studentId,
      payeeNameCount: p.payeeNames,
      tokenCount: p.tokens,
      sampleCount: p.samples,
      enough: p.enough,
      progressLabel: p.label
    )
  }

  struct ProgressResponse: Content {
    var studentId: Int
    var payeeNameCount: Int
    var tokenCount: Int
    var sampleCount: Int
    var enough: Bool
    var progressLabel: String
    enum CodingKeys: String, CodingKey {
      case studentId = "student_id"
      case payeeNameCount = "payee_name_count"
      case tokenCount = "token_count"
      case sampleCount = "sample_count"
      case enough
      case progressLabel = "progress_label"
    }
  }

  /// Students that need fingerprint training (weak/no payee tokens, recent activity).
  func suggest(req: Request) async throws -> SuggestResponse {
    guard let db = req.db as? SQLDatabase else {
      throw Abort(.internalServerError, reason: "DB does not support SQL")
    }
    let limit = min(req.query[Int.self, at: "limit"] ?? 40, 100)

    struct Row: Decodable {
      var studentId: Int
      var studentName: String
      var recentTid: Int?
      var unpaidCount: Int?
      var paidCount: Int?
      enum CodingKeys: String, CodingKey {
        case studentId = "student_id"
        case studentName = "student_name"
        case recentTid = "recent_tid"
        case unpaidCount = "unpaid_count"
        case paidCount = "paid_count"
      }
    }

    let sql = """
      SELECT
        us.id AS student_id,
        us.student_name,
        MAX(t.id) AS recent_tid,
        SUM(CASE WHEN COALESCE(t.pay_status, 0) = 0 THEN 1 ELSE 0 END) AS unpaid_count,
        SUM(CASE WHEN COALESCE(t.pay_status, 0) > 0 THEN 1 ELSE 0 END) AS paid_count
      FROM user_students us
      JOIN transactions t ON t.student_id = us.id
      WHERE t.created_at >= DATE_SUB(CURDATE(), INTERVAL 180 DAY)
         OR t.pay_date >= DATE_SUB(CURDATE(), INTERVAL 180 DAY)
      GROUP BY us.id, us.student_name
      HAVING unpaid_count > 0 OR paid_count > 0
      ORDER BY unpaid_count DESC, paid_count DESC, recent_tid DESC
      LIMIT \(limit * 3)
      """
    let rows = try await db.raw(SQLQueryString(sql)).all(decoding: Row.self)

    var items: [SuggestItem] = []
    for row in rows {
      let progress = PayerFingerprintStore.progress(forStudentId: row.studentId)
      guard !progress.enough else { continue }

      var priority = 0
      var reasons: [String] = []
      if progress.payeeNames == 0 {
        priority += 50
        reasons.append("no payee fingerprint")
      } else {
        priority += 20
        reasons.append("weak (\(progress.payeeNames) payees, \(progress.samples) photos)")
      }
      let unpaid = row.unpaidCount ?? 0
      if unpaid > 0 {
        priority += min(unpaid * 5, 30)
        reasons.append("\(unpaid) unpaid")
      }
      items.append(
        SuggestItem(
          studentId: row.studentId,
          studentName: row.studentName,
          reason: reasons.joined(separator: "; "),
          priority: priority,
          recentTransactionId: row.recentTid,
          payeeNameCount: progress.payeeNames,
          tokenCount: progress.tokens,
          sampleCount: progress.samples,
          enough: progress.enough,
          progressLabel: progress.label
        )
      )
    }

    items.sort { $0.priority > $1.priority }
    if items.count > limit { items = Array(items.prefix(limit)) }
    return SuggestResponse(suggestions: items)
  }

  /// Parse screenshot OCR (client Vision text primary). Optional image accepted but unused for MVP.
  func parsePhoto(req: Request) async throws -> ReceiptPhotoParseService.ParseResult {
    struct Form: Content {
      var ocrText: String?
      var file: File?
      enum CodingKeys: String, CodingKey {
        case ocrText = "ocr_text"
        case file
      }
    }

    let form = try req.content.decode(Form.self)
    var text = form.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if text.isEmpty, let file = form.file, file.data.readableBytes > 0 {
      // No server OCR in MVP — require client Vision text
      throw Abort(
        .badRequest,
        reason: "ocr_text required (run Vision OCR on device and send text)"
      )
    }
    guard !text.isEmpty else {
      throw Abort(.badRequest, reason: "ocr_text required")
    }
    if text.count > 50_000 { text = String(text.prefix(50_000)) }
    return ReceiptPhotoParseService.parse(ocrText: text)
  }
}
