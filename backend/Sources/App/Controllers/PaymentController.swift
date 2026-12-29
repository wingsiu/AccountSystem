import Fluent
import SQLKit
import Vapor

struct PaymentController {
  private static let hkTimeZone = TimeZone(identifier: "Asia/Hong_Kong")!

  // MARK: - API types

  struct PaymentRow: Content {
    var transactionId: Int
    var studentId: Int
    var studentName: String
    var classList: String?
    var net: Int?
    var discount: String?
    var minus: Double?
    var payStatus: Int
    var payType: Int
    var payDate: String?
    var bankDate: String?
    var bank: Int?
    var cheque: String?
    var remarks: String?
    /// Lesson period from view_transaction_total: `yy-minMonth-maxMonth` (e.g. 26-03-04 = Mar–Apr 2026).
    var month: String?
    /// Linked company-bank `tbl_accDetails.ref_no` (Ryymmxx), if income-linked.
    var receiptRef: String?
    var hasReceiptPhoto: Bool
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case studentId = "student_id"
      case studentName = "student_name"
      case classList = "class"
      case net
      case discount
      case minus
      case payStatus = "pay_status"
      case payType = "pay_type"
      case payDate = "pay_date"
      case bankDate = "bank_date"
      case bank
      case cheque
      case remarks
      case month
      case receiptRef = "receipt_ref"
      case hasReceiptPhoto = "has_receipt_photo"
    }
  }

  struct PaymentListResponse: Content {
    var payments: [PaymentRow]
    var summary: PaymentSummary
    /// Suggested pay_date: pay_date of the most recently updated paid transaction.
    var defaultPayDate: String?
    enum CodingKeys: String, CodingKey {
      case payments
      case summary
      case defaultPayDate = "default_pay_date"
    }
  }

  struct PaymentSummary: Content {
    var total: Int
    var unpaid: Int
    var paidNotBanked: Int
    var paidInBank: Int
    enum CodingKeys: String, CodingKey {
      case total
      case unpaid
      case paidNotBanked = "paid_not_banked"
      case paidInBank = "paid_in_bank"
    }
  }

  struct DefaultPayTypeItem: Content {
    var studentId: Int
    var payType: Int?
    enum CodingKeys: String, CodingKey {
      case studentId = "student_id"
      case payType = "pay_type"
    }
  }

  struct BatchPaymentItem: Content {
    var transactionId: Int
    var payDate: String
    var payType: Int
    var cheque: String?
    /// 0 = company, 1 = personal. Falls back to request-level `bank` if omitted.
    var bank: Int?
    /// Optional. For paid edits; cash unpaid defaults bank_date to pay_date when omitted.
    var bankDate: String?
    var remarks: String?
    /// Optional discount / minus amount. When set, recomputes `net` from list price.
    var minus: Double?
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case payDate = "pay_date"
      case payType = "pay_type"
      case cheque
      case bank
      case bankDate = "bank_date"
      case remarks
      case minus
    }
  }

  struct BatchPaymentRequest: Content {
    /// Default bank when an item omits `bank`. 0 = company, 1 = personal.
    var bank: Int?
    /// When true (default), set pay_status from pay_type (cash→2, cheque→1).
    /// When false, update other fields but leave pay_status unchanged.
    var markPaid: Bool?
    var items: [BatchPaymentItem]
    enum CodingKeys: String, CodingKey {
      case bank
      case markPaid = "mark_paid"
      case items
    }
  }

  struct BatchPaymentResult: Content {
    var updated: Int
    var payments: [PaymentRow]
    enum CodingKeys: String, CodingKey {
      case updated
      case payments
    }
  }

  struct PhotoUploadResult: Content {
    var transactionId: Int
    var filename: String
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case filename
    }
  }

  private struct PaymentRaw: Decodable {
    var transactionId: Int
    var studentId: Int
    var studentName: String
    var classList: String?
    var net: Double?
    var discount: String?
    var minus: Double?
    var payStatus: Int?
    var payType: Int?
    var payDate: String?
    var bankDate: String?
    var bank: Int?
    var cheque: String?
    var remarks: String?
    var month: String?
    var receiptRef: String?
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case studentId = "student_id"
      case studentName = "student_name"
      case classList = "class"
      case net
      case discount
      case minus
      case payStatus = "pay_status"
      case payType = "pay_type"
      case payDate = "pay_date"
      case bankDate = "bank_date"
      case bank
      case cheque
      case remarks
      case month
      case receiptRef = "receipt_ref"
    }
  }

  private struct StudentPayTypeRaw: Decodable {
    var studentId: Int
    var payType: Int?
    enum CodingKeys: String, CodingKey {
      case studentId = "student_id"
      case payType = "pay_type"
    }
  }

  // MARK: - Routes

  func list(req: Request) async throws -> PaymentListResponse {
    let db = try sqlDB(for: req)
    let payStatus = req.query[Int.self, at: "pay_status"]
    let search = req.query[String.self, at: "search"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let fromDate = try resolveDateQuery(req: req, key: "from", defaultDaysBack: 90)
    let toDate = try resolveDateQuery(req: req, key: "to", defaultDaysBack: 0)
    /// Lesson-period filter: `yy-mm-mm` from view_transaction_total (e.g. 26-03-04).
    let monthFromRaw = req.query[String.self, at: "month_from"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    let monthFrom = (monthFromRaw?.isEmpty == false) ? monthFromRaw! : "26-03-04"
    /// Exact invoice # search should find the row even if date/month filters would exclude it.
    let searchInvoiceId = Int(search)

    var whereClause = """
      WHERE t.student_id IS NOT NULL
      """
    if searchInvoiceId == nil {
      whereClause += """
          AND (
            DATE(t.created_at) BETWEEN '\(fromDate)' AND '\(toDate)'
            OR DATE(t.pay_date) BETWEEN '\(fromDate)' AND '\(toDate)'
            OR DATE(t.bank_date) BETWEEN '\(fromDate)' AND '\(toDate)'
          )
          AND vtt.month IS NOT NULL
          AND vtt.month >= '\(monthFrom.replacingOccurrences(of: "'", with: "''"))'
        """
    }
    // Exact invoice # ignores status too — always return that row when searched.
    if searchInvoiceId == nil, let payStatus, [0, 1, 2].contains(payStatus) {
      whereClause += " AND COALESCE(t.pay_status, 0) = \(payStatus)"
    }
    /// Optional bank filter: 0 = company, 1 = personal.
    if searchInvoiceId == nil, let bank = req.query[Int.self, at: "bank"], [0, 1].contains(bank) {
      whereClause += " AND t.bank = \(bank)"
    }
    if !search.isEmpty {
      let escaped = search.replacingOccurrences(of: "'", with: "''")
      if let tid = searchInvoiceId {
        whereClause += " AND t.id = \(tid)"
      } else {
        whereClause += " AND (us.student_name LIKE '%\(escaped)%' OR us.chi_name LIKE '%\(escaped)%' OR t.remarks LIKE '%\(escaped)%')"
      }
    }
    /// Match invoice pay amount: `amount` = photo OCR. `amount_mode=early_bird` → OCR ≈ list−100 (or net if EB already applied).
    if let amount = req.query[Int.self, at: "amount"], amount > 0 {
      let mode = (req.query[String.self, at: "amount_mode"] ?? "net")
        .trimmingCharacters(in: .whitespacesAndNewlines)
        .lowercased()
      let netExpr = "CEIL(COALESCE(vtt.net, t.net, 0))"
      let finalExpr = "CEIL(COALESCE(vtt.final_price, t.final_price, vtt.net, t.net, 0))"
      let minusExpr = "COALESCE(vtt.minus, t.minus, 0)"
      if mode == "early_bird" || mode == "eb" {
        whereClause += """
           AND (
             (ABS(\(minusExpr) - 100) < 0.01 AND ABS(\(netExpr) - \(amount)) <= 1)
             OR (ABS(\(minusExpr) - 100) >= 0.01 AND ABS(\(finalExpr) - 100 - \(amount)) <= 1)
             OR (ABS(\(minusExpr) - 100) >= 0.01 AND ABS(\(netExpr) - 100 - \(amount)) <= 1)
           )
          """
      } else {
        whereClause += " AND ABS(\(netExpr) - \(amount)) <= 1"
      }
    }

    let sql = """
      SELECT
        t.id AS transaction_id,
        t.student_id,
        us.student_name,
        vtt.class,
        COALESCE(vtt.net, t.net) AS net,
        COALESCE(vtt.discount, t.discount) AS discount,
        COALESCE(vtt.minus, t.minus) AS minus,
        COALESCE(t.pay_status, 0) AS pay_status,
        COALESCE(t.pay_type, 0) AS pay_type,
        DATE_FORMAT(t.pay_date, '%Y-%m-%d') AS pay_date,
        DATE_FORMAT(t.bank_date, '%Y-%m-%d') AS bank_date,
        t.bank,
        t.cheque,
        t.remarks,
        vtt.month AS month,
        (
          SELECT a.ref_no FROM income_transactions it
          JOIN tbl_accDetails a ON a.id = it.acc_detail_id
          WHERE it.transaction_id = t.id
            AND a.ref_no IS NOT NULL AND TRIM(a.ref_no) <> ''
          ORDER BY a.ref_no ASC
          LIMIT 1
        ) AS receipt_ref
      FROM transactions t
      JOIN user_students us ON us.id = t.student_id
      LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
      \(whereClause)
      ORDER BY t.pay_status ASC, vtt.month ASC, COALESCE(t.pay_date, t.created_at) ASC, t.id ASC
      LIMIT 2000
      """
    let rows = try await db.raw(SQLQueryString(sql)).all(decoding: PaymentRaw.self)
    let payments = rows.map(mapRow)

    let countsSQL = """
      SELECT
        COUNT(*) AS total,
        SUM(CASE WHEN pay_status = 0 THEN 1 ELSE 0 END) AS unpaid,
        SUM(CASE WHEN pay_status = 1 THEN 1 ELSE 0 END) AS paid_not_banked,
        SUM(CASE WHEN pay_status = 2 THEN 1 ELSE 0 END) AS paid_in_bank
      FROM transactions
      """
    struct Counts: Decodable {
      var total: Int?
      var unpaid: Int?
      var paidNotBanked: Int?
      var paidInBank: Int?
      enum CodingKeys: String, CodingKey {
        case total
        case unpaid
        case paidNotBanked = "paid_not_banked"
        case paidInBank = "paid_in_bank"
      }
    }
    let counts = try await db.raw(SQLQueryString(countsSQL)).all(decoding: Counts.self).first

    struct LatestPay: Decodable {
      var payDate: String?
      enum CodingKeys: String, CodingKey { case payDate = "pay_date" }
    }
    let latestSQL = """
      SELECT DATE_FORMAT(pay_date, '%Y-%m-%d') AS pay_date
      FROM transactions
      WHERE pay_status IN (1, 2)
        AND pay_date IS NOT NULL
      ORDER BY updated_at DESC, id DESC
      LIMIT 1
      """
    let latestPayDate = try await db.raw(SQLQueryString(latestSQL)).all(decoding: LatestPay.self).first?.payDate

    return PaymentListResponse(
      payments: payments,
      summary: PaymentSummary(
        total: counts?.total ?? payments.count,
        unpaid: counts?.unpaid ?? 0,
        paidNotBanked: counts?.paidNotBanked ?? 0,
        paidInBank: counts?.paidInBank ?? 0
      ),
      defaultPayDate: latestPayDate
    )
  }

  func defaultPayTypes(req: Request) async throws -> [DefaultPayTypeItem] {
    let db = try sqlDB(for: req)
    guard let raw = req.query[String.self, at: "student_ids"], !raw.isEmpty else {
      throw Abort(.badRequest, reason: "student_ids required")
    }
    let ids = raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    guard !ids.isEmpty else { return [] }

    let idList = ids.map(String.init).joined(separator: ",")
    let sql = """
      SELECT t.student_id, t.pay_type
      FROM transactions t
      INNER JOIN (
        SELECT student_id, MAX(id) AS max_id
        FROM transactions
        WHERE student_id IN (\(idList)) AND pay_status IN (1, 2)
        GROUP BY student_id
      ) latest ON latest.max_id = t.id
      """
    let rows = try await db.raw(SQLQueryString(sql)).all(decoding: StudentPayTypeRaw.self)
    return rows.map { DefaultPayTypeItem(studentId: $0.studentId, payType: $0.payType) }
  }

  func batchUpdate(req: Request) async throws -> BatchPaymentResult {
    let db = try sqlDB(for: req)
    let body = try req.content.decode(BatchPaymentRequest.self)
    if let bank = body.bank, ![0, 1].contains(bank) {
      throw Abort(.badRequest, reason: "bank must be 0 (company) or 1 (personal)")
    }
    guard !body.items.isEmpty else {
      throw Abort(.badRequest, reason: "items must not be empty")
    }
    guard body.items.count <= 200 else {
      throw Abort(.badRequest, reason: "Maximum 200 payments per batch")
    }

    var updatedIds: [Int] = []
    let markPaid = body.markPaid ?? true

    for item in body.items {
      let payDate = try validateDateString(item.payDate)
      guard [0, 1].contains(item.payType) else {
        throw Abort(.badRequest, reason: "pay_type must be 0 (cheque) or 1 (cash)")
      }
      let bank = item.bank ?? body.bank
      guard let bank, [0, 1].contains(bank) else {
        throw Abort(.badRequest, reason: "bank required on each item (0=company, 1=personal)")
      }

      let currentStatus = try await currentPayStatus(id: item.transactionId, db: db)

      let explicitBankDate: String?
      if let raw = item.bankDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
        explicitBankDate = try validateDateString(raw)
      } else {
        explicitBankDate = nil
      }

      let payStatusSQL: String
      let bankDateSQL: String
      if markPaid {
        // Paid: cash → 2 (in bank), cheque → 1 (paid not banked) unless bank_date set → 2.
        if currentStatus == 1 && item.payType == 0 && explicitBankDate == nil {
          throw Abort(
            .badRequest,
            reason: "Transaction \(item.transactionId): bank_date required for cheque (已付未入公司帳)"
          )
        }
        let payStatus: Int
        if let bd = explicitBankDate {
          payStatus = 2
          bankDateSQL = "'\(bd)'"
        } else if item.payType == 1 {
          // Cash → paid / in bank; bank_date = pay_date
          payStatus = 2
          bankDateSQL = "'\(payDate)'"
        } else if currentStatus == 0 {
          // Unpaid cheque → paid not banked
          payStatus = 1
          bankDateSQL = "NULL"
        } else {
          payStatus = 2
          bankDateSQL = "'\(payDate)'"
        }
        payStatusSQL = "t.pay_status = \(payStatus)"
      } else {
        // Save only: keep pay_status; only touch bank_date when explicitly provided.
        payStatusSQL = "t.pay_status = t.pay_status"
        if let bd = explicitBankDate {
          bankDateSQL = "'\(bd)'"
        } else {
          bankDateSQL = "t.bank_date"
        }
      }

      // cheque = real cheque number only (never auto R-codes)
      var chequeSQL = "NULL"
      if let cheque = item.cheque?.trimmingCharacters(in: .whitespacesAndNewlines), !cheque.isEmpty {
        let escaped = cheque.replacingOccurrences(of: "'", with: "''")
        chequeSQL = "'\(escaped)'"
      }

      var extraSets: [String] = []
      if let remarks = item.remarks {
        let trimmed = remarks.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
          extraSets.append("t.remarks = NULL")
        } else {
          let escaped = String(trimmed.prefix(200)).replacingOccurrences(of: "'", with: "''")
          extraSets.append("t.remarks = '\(escaped)'")
        }
      }
      if let minus = item.minus {
        guard minus >= 0, minus < 100_000 else {
          throw Abort(.badRequest, reason: "minus must be between 0 and 100000")
        }
        extraSets.append("t.minus = \(minus)")
        extraSets.append(
          "t.net = GREATEST(0, CEIL(COALESCE(vtt.final_price, t.final_price, 0)) - \(minus))"
        )
      }
      let extraSQL = extraSets.isEmpty ? "" : ",\n            " + extraSets.joined(separator: ",\n            ")

      let sql = """
        UPDATE transactions t
        LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
        SET t.pay_date = '\(payDate)',
            t.pay_type = \(item.payType),
            \(payStatusSQL),
            t.bank = \(bank),
            t.bank_date = \(bankDateSQL),
            t.cheque = \(chequeSQL)\(extraSQL),
            t.updated_at = NOW()
        WHERE t.id = \(item.transactionId)
        """
      try await db.raw(SQLQueryString(sql)).run()
      updatedIds.append(item.transactionId)
    }

    let payments = try await fetchPayments(ids: updatedIds, db: db)
    return BatchPaymentResult(
      updated: payments.count,
      payments: payments
    )
  }

  // MARK: - Receipt photos

  func uploadReceiptPhoto(req: Request) async throws -> PhotoUploadResult {
    guard let tid = req.parameters.get("id", as: Int.self) else {
      throw Abort(.badRequest, reason: "Invalid transaction id")
    }
    let db = try sqlDB(for: req)

    struct PayRow: Decodable {
      var payDate: String?
      enum CodingKeys: String, CodingKey { case payDate = "pay_date" }
    }
    let metaSQL = """
      SELECT DATE_FORMAT(pay_date, '%Y-%m-%d') AS pay_date
      FROM transactions WHERE id = \(tid) LIMIT 1
      """
    guard let meta = try await db.raw(SQLQueryString(metaSQL)).all(decoding: PayRow.self).first else {
      throw Abort(.notFound, reason: "Transaction \(tid) not found")
    }

    struct Form: Content {
      var file: File
      var payDate: String?
      enum CodingKeys: String, CodingKey {
        case file
        case payDate = "pay_date"
      }
    }
    let form = try req.content.decode(Form.self)
    let payDate: String
    if let override = form.payDate?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
      payDate = try validateDateString(override)
    } else if let d = meta.payDate, !d.isEmpty {
      payDate = d
    } else {
      throw Abort(.badRequest, reason: "pay_date required to name receipt photo")
    }

    let ext = ReceiptPhotoStore.extensionFor(
      contentType: form.file.contentType?.description,
      filename: form.file.filename
    )
    let data = Data(buffer: form.file.data)
    guard !data.isEmpty else {
      throw Abort(.badRequest, reason: "Empty file")
    }
    let name = try ReceiptPhotoStore.save(data: data, payDate: payDate, transactionId: tid, ext: ext)
    return PhotoUploadResult(transactionId: tid, filename: name)
  }

  struct PhotoDeleteResult: Content {
    var ok: Bool
    var transactionId: Int
    enum CodingKeys: String, CodingKey {
      case ok
      case transactionId = "transaction_id"
    }
  }

  func deleteReceiptPhoto(req: Request) async throws -> PhotoDeleteResult {
    guard let tid = req.parameters.get("id", as: Int.self) else {
      throw Abort(.badRequest, reason: "Invalid transaction id")
    }
    let deleted = try ReceiptPhotoStore.delete(transactionId: tid)
    guard deleted else {
      throw Abort(.notFound, reason: "No receipt photo for \(tid)")
    }
    _ = try? ReceiptBackfillManifest.unlinkTransaction(tid)
    return PhotoDeleteResult(ok: true, transactionId: tid)
  }

  func downloadReceiptPhoto(req: Request) async throws -> Response {
    guard let tid = req.parameters.get("id", as: Int.self) else {
      throw Abort(.badRequest, reason: "Invalid transaction id")
    }
    guard let url = ReceiptPhotoStore.findExisting(transactionId: tid) else {
      throw Abort(.notFound, reason: "No receipt photo for \(tid)")
    }
    let data = try Data(contentsOf: url)
    let ext = url.pathExtension.lowercased()
    let contentType: HTTPMediaType
    switch ext {
    case "png": contentType = .png
    case "gif": contentType = .gif
    case "pdf": contentType = .pdf
    case "webp": contentType = HTTPMediaType(type: "image", subType: "webp")
    default: contentType = .jpeg
    }
    var headers = HTTPHeaders()
    headers.contentType = contentType
    headers.add(name: .contentDisposition, value: "inline; filename=\"\(url.lastPathComponent)\"")
    return Response(status: .ok, headers: headers, body: .init(data: data))
  }

  // MARK: - Match photo → invoices

  struct MatchPhotoCandidate: Content {
    var transactionId: Int
    var studentId: Int
    var studentName: String
    var classList: String?
    var net: Int?
    var payStatus: Int
    var bank: Int?
    var payDate: String?
    var month: String?
    var score: Int
    var reasons: [String]
    var hasReceiptPhoto: Bool
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case studentId = "student_id"
      case studentName = "student_name"
      case classList = "class"
      case net
      case payStatus = "pay_status"
      case bank
      case payDate = "pay_date"
      case month
      case score
      case reasons
      case hasReceiptPhoto = "has_receipt_photo"
    }
  }

  struct MatchPhotoResponse: Content {
    var parse: ReceiptPhotoParseService.ParseResult
    var candidates: [MatchPhotoCandidate]
    /// Invoices the client should pre-check (e.g. sibling group whose nets sum to payment).
    var suggestedTransactionIds: [Int]
    enum CodingKeys: String, CodingKey {
      case parse, candidates
      case suggestedTransactionIds = "suggested_transaction_ids"
    }
  }

  /// Score unpaid (and optional paid-not-banked) invoices against screenshot OCR / payee.
  func matchPhoto(req: Request) async throws -> MatchPhotoResponse {
    struct Form: Content {
      var ocrText: String?
      var payeeName: String?
      var amount: Double?
      var payDate: String?
      var bank: Int?
      var includePaid: Bool?
      enum CodingKeys: String, CodingKey {
        case ocrText = "ocr_text"
        case payeeName = "payee_name"
        case amount
        case payDate = "pay_date"
        case bank
        case includePaid = "include_paid"
      }
    }

    let form = try req.content.decode(Form.self)
    let ocr = form.ocrText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let parsed: ReceiptPhotoParseService.ParseResult
    if !ocr.isEmpty {
      parsed = ReceiptPhotoParseService.parse(ocrText: ocr)
    } else {
      parsed = ReceiptPhotoParseService.ParseResult(
        payeeName: form.payeeName,
        bankRef: nil,
        amount: form.amount,
        payDate: form.payDate,
        bank: form.bank ?? 1,
        receiverKind: "manual",
        tokens: PayerFingerprintStore.nameTokens(form.payeeName),
        ocrPreview: form.payeeName ?? ""
      )
    }

    let payeeHint = form.payeeName ?? parsed.payeeName
    let amount = form.amount ?? parsed.amount
    let payDate = form.payDate ?? parsed.payDate
    let bankFilter = form.bank ?? parsed.bank
    let includePaid = form.includePaid ?? true

    let db = try sqlDB(for: req)

    struct Raw: Decodable {
      var transactionId: Int
      var studentId: Int
      var studentName: String
      var classList: String?
      var net: Double?
      var payStatus: Int?
      var bank: Int?
      var payDate: String?
      var month: String?
      enum CodingKeys: String, CodingKey {
        case transactionId = "transaction_id"
        case studentId = "student_id"
        case studentName = "student_name"
        case classList = "class"
        case net
        case payStatus = "pay_status"
        case bank
        case payDate = "pay_date"
        case month
      }
    }

    var statusClause = "COALESCE(t.pay_status, 0) = 0"
    if includePaid {
      statusClause = "COALESCE(t.pay_status, 0) IN (0, 1)"
    }

    let sql = """
      SELECT
        t.id AS transaction_id,
        t.student_id,
        us.student_name,
        vtt.class,
        COALESCE(vtt.net, t.net) AS net,
        COALESCE(t.pay_status, 0) AS pay_status,
        t.bank,
        DATE_FORMAT(t.pay_date, '%Y-%m-%d') AS pay_date,
        vtt.month AS month
      FROM transactions t
      JOIN user_students us ON us.id = t.student_id
      LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
      WHERE t.student_id IS NOT NULL
        AND (\(statusClause))
        AND (
          t.created_at >= DATE_SUB(CURDATE(), INTERVAL 365 DAY)
          OR t.pay_date >= DATE_SUB(CURDATE(), INTERVAL 365 DAY)
        )
      ORDER BY t.id DESC
      LIMIT 800
      """
    let rows = try await db.raw(SQLQueryString(sql)).all(decoding: Raw.self)

    let hintText = [payeeHint, ocr].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    var candidates: [MatchPhotoCandidate] = []

    for row in rows {
      var score = 0
      var reasons: [String] = []

      let fpScore = PayerFingerprintStore.bankHintScore(
        hintText: hintText.isEmpty ? nil : hintText,
        transactionId: row.transactionId,
        studentName: row.studentName
      )
      if fpScore > 0 {
        score += fpScore
        reasons.append("fingerprint +\(fpScore)")
      }

      if let amount, let net = row.net {
        let netInt = Int(ceil(net))
        let amtInt = Int(round(amount))
        if abs(netInt - amtInt) <= 1 {
          score += 40
          reasons.append("amount match")
        } else if abs(netInt - 100 - amtInt) <= 1 {
          score += 28
          reasons.append("amount early-bird")
        } else if abs(netInt - amtInt) <= 50 {
          score += 5
          reasons.append("amount near")
        }
      }

      if let payDate, let rowDate = row.payDate, !rowDate.isEmpty {
        if payDate == rowDate {
          score += 15
          reasons.append("date match")
        } else if abs(daysBetween(payDate, rowDate) ?? 99) <= 7 {
          score += 6
          reasons.append("date near")
        }
      }

      if let b = row.bank, b == bankFilter {
        score += 4
        reasons.append("bank=\(b)")
      }

      let hasPhoto = ReceiptPhotoStore.hasPhoto(transactionId: row.transactionId)
      if hasPhoto {
        score -= 8
        reasons.append("already has photo")
      }

      guard score >= 12 else { continue }

      candidates.append(
        MatchPhotoCandidate(
          transactionId: row.transactionId,
          studentId: row.studentId,
          studentName: row.studentName,
          classList: row.classList,
          net: row.net.map { Int(ceil($0)) },
          payStatus: row.payStatus ?? 0,
          bank: row.bank,
          payDate: row.payDate,
          month: row.month,
          score: score,
          reasons: reasons,
          hasReceiptPhoto: hasPhoto
        )
      )
    }

    candidates.sort { $0.score > $1.score }
    if candidates.count > 40 {
      candidates = Array(candidates.prefix(40))
    }

    let suggested = Self.suggestGroupTransactionIds(candidates: candidates, paymentAmount: amount)

    // Boost suggested group so they sort near the top and show a clear reason.
    if !suggested.isEmpty {
      let set = Set(suggested)
      for i in candidates.indices where set.contains(candidates[i].transactionId) {
        candidates[i].score += 25
        candidates[i].reasons.append("co-pay group")
      }
      candidates.sort { $0.score > $1.score }
    }

    return MatchPhotoResponse(
      parse: parsed,
      candidates: candidates,
      suggestedTransactionIds: suggested
    )
  }

  /// Pick 1 invoice that matches amount, or 2–4 fingerprint-hit unpaid invoices whose nets sum ≈ payment
  /// (one parent paying for several students in one FPS transfer).
  private static func suggestGroupTransactionIds(
    candidates: [MatchPhotoCandidate],
    paymentAmount: Double?
  ) -> [Int] {
    let unpaid = candidates.filter { $0.payStatus == 0 && ($0.net ?? 0) > 0 }
    guard !unpaid.isEmpty else { return [] }

    // Strong fingerprint hits preferred for multi-student groups.
    let fpHits = unpaid.filter { c in
      c.reasons.contains(where: { $0.hasPrefix("fingerprint") }) && c.score >= 18
    }

    if let amount = paymentAmount {
      let target = Int(round(amount))
      // Exact single match (prefer fingerprint)
      let singles = (fpHits.isEmpty ? unpaid : fpHits).filter { abs(($0.net ?? 0) - target) <= 1 }
      if let best = singles.max(by: { $0.score < $1.score }) {
        return [best.transactionId]
      }

      // One invoice per student among fingerprint hits (or top unpaid).
      var byStudent: [Int: MatchPhotoCandidate] = [:]
      for c in (fpHits.isEmpty ? unpaid : fpHits).sorted(by: { $0.score > $1.score }) {
        if byStudent[c.studentId] == nil {
          byStudent[c.studentId] = c
        }
      }
      let pool = Array(byStudent.values).sorted { $0.score > $1.score }
      if pool.count >= 2, let combo = bestSumCombo(pool: pool, target: target, maxItems: 4) {
        return combo.map { $0.transactionId }
      }

      // Early-bird style: sum of nets − 100*n ≈ amount
      if pool.count >= 2 {
        for n in 2...min(4, pool.count) {
          let subset = Array(pool.prefix(n))
          let sum = subset.reduce(0) { $0 + ($1.net ?? 0) }
          if abs(sum - 100 * n - target) <= 2 {
            return subset.map(\.transactionId)
          }
        }
      }
    }

    // No amount: if 2+ distinct students share a strong fingerprint, suggest top unpaid each.
    var byStudent: [Int: MatchPhotoCandidate] = [:]
    for c in fpHits.sorted(by: { $0.score > $1.score }) {
      if byStudent[c.studentId] == nil { byStudent[c.studentId] = c }
    }
    if byStudent.count >= 2 {
      return Array(byStudent.values.sorted { $0.score > $1.score }.prefix(4).map(\.transactionId))
    }
    return []
  }

  private static func bestSumCombo(
    pool: [MatchPhotoCandidate],
    target: Int,
    maxItems: Int
  ) -> [MatchPhotoCandidate]? {
    let n = min(pool.count, 8)
    let items = Array(pool.prefix(n))
    var best: [MatchPhotoCandidate]?
    var bestDiff = Int.max

    func search(start: Int, chosen: [MatchPhotoCandidate], sum: Int) {
      let diff = abs(sum - target)
      if !chosen.isEmpty, chosen.count >= 2, diff < bestDiff {
        bestDiff = diff
        best = chosen
      }
      if chosen.count >= maxItems || start >= items.count { return }
      for i in start..<items.count {
        let next = items[i]
        let add = next.net ?? 0
        search(start: i + 1, chosen: chosen + [next], sum: sum + add)
      }
    }
    search(start: 0, chosen: [], sum: 0)
    guard let best, bestDiff <= 2 else { return nil }
    return best
  }

  private func daysBetween(_ a: String, _ b: String) -> Int? {
    let f = DateFormatter()
    f.calendar = Calendar(identifier: .gregorian)
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = Self.hkTimeZone
    f.dateFormat = "yyyy-MM-dd"
    guard let da = f.date(from: a), let db = f.date(from: b) else { return nil }
    return Calendar.current.dateComponents([.day], from: da, to: db).day.map(abs)
  }

  // MARK: - Helpers

  private func mapRow(_ raw: PaymentRaw) -> PaymentRow {
    PaymentRow(
      transactionId: raw.transactionId,
      studentId: raw.studentId,
      studentName: raw.studentName,
      classList: raw.classList,
      net: raw.net.map { Int(ceil($0)) },
      discount: raw.discount,
      minus: raw.minus,
      payStatus: raw.payStatus ?? 0,
      payType: raw.payType ?? 0,
      payDate: raw.payDate,
      bankDate: raw.bankDate,
      bank: raw.bank,
      cheque: raw.cheque,
      remarks: raw.remarks,
      month: raw.month,
      receiptRef: raw.receiptRef,
      hasReceiptPhoto: ReceiptPhotoStore.hasPhoto(transactionId: raw.transactionId)
    )
  }

  private func fetchPayments(ids: [Int], db: SQLDatabase) async throws -> [PaymentRow] {
    guard !ids.isEmpty else { return [] }
    let idList = ids.map(String.init).joined(separator: ",")
    let sql = """
      SELECT
        t.id AS transaction_id,
        t.student_id,
        us.student_name,
        vtt.class,
        COALESCE(vtt.net, t.net) AS net,
        COALESCE(vtt.discount, t.discount) AS discount,
        COALESCE(vtt.minus, t.minus) AS minus,
        COALESCE(t.pay_status, 0) AS pay_status,
        COALESCE(t.pay_type, 0) AS pay_type,
        DATE_FORMAT(t.pay_date, '%Y-%m-%d') AS pay_date,
        DATE_FORMAT(t.bank_date, '%Y-%m-%d') AS bank_date,
        t.bank,
        t.cheque,
        t.remarks,
        vtt.month AS month,
        (
          SELECT a.ref_no FROM income_transactions it
          JOIN tbl_accDetails a ON a.id = it.acc_detail_id
          WHERE it.transaction_id = t.id
            AND a.ref_no IS NOT NULL AND TRIM(a.ref_no) <> ''
          ORDER BY a.ref_no ASC
          LIMIT 1
        ) AS receipt_ref
      FROM transactions t
      JOIN user_students us ON us.id = t.student_id
      LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
      WHERE t.id IN (\(idList))
      ORDER BY t.id
      """
    let rows = try await db.raw(SQLQueryString(sql)).all(decoding: PaymentRaw.self)
    return rows.map(mapRow)
  }

  private func currentPayStatus(id: Int, db: SQLDatabase) async throws -> Int {
    struct Row: Decodable { var payStatus: Int?; enum CodingKeys: String, CodingKey { case payStatus = "pay_status" } }
    let sql = "SELECT COALESCE(pay_status, 0) AS pay_status FROM transactions WHERE id = \(id) LIMIT 1"
    guard let row = try await db.raw(SQLQueryString(sql)).all(decoding: Row.self).first else {
      throw Abort(.notFound, reason: "Transaction \(id) not found")
    }
    return row.payStatus ?? 0
  }

  private func resolveDateQuery(req: Request, key: String, defaultDaysBack: Int) throws -> String {
    if let value = req.query[String.self, at: key], !value.isEmpty {
      return try validateDateString(value)
    }
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = Self.hkTimeZone
    let base = cal.date(byAdding: .day, value: -defaultDaysBack, to: Date()) ?? Date()
    if key == "to" {
      return Self.formatDateHK(Date())
    }
    return Self.formatDateHK(base)
  }

  private static func formatDateHK(_ date: Date) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = hkTimeZone
    let y = cal.component(.year, from: date)
    let m = cal.component(.month, from: date)
    let d = cal.component(.day, from: date)
    return String(format: "%04d-%02d-%02d", y, m, d)
  }

  private func validateDateString(_ value: String) throws -> String {
    let pattern = #"^\d{4}-\d{2}-\d{2}$"#
    guard value.range(of: pattern, options: .regularExpression) != nil else {
      throw Abort(.badRequest, reason: "Date must be YYYY-MM-DD")
    }
    return value
  }

  private func sqlDB(for req: Request) throws -> SQLDatabase {
    guard let db = req.db as? SQLDatabase else {
      throw Abort(.internalServerError, reason: "Database does not support SQL")
    }
    return db
  }
}
