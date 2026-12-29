import Foundation
import Vapor
import SQLKit

/// Local Mac backfill: review OCR matches from Desktop/receipt-backfill-2026-04/manifest.json
struct ReceiptBackfillController {
  private static let defaultDir: String = {
    if let env = Environment.get("RECEIPT_BACKFILL_DIR"), !env.isEmpty { return env }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return "\(home)/Desktop/receipt-backfill-2026-04"
  }()

  private func folder() -> URL {
    URL(fileURLWithPath: Self.defaultDir, isDirectory: true)
  }

  private func manifestURL() -> URL {
    folder().appendingPathComponent("manifest.json")
  }

  struct StatusResponse: Content {
    var folder: String
    var folderExists: Bool
    var manifestExists: Bool
    var imageCount: Int
    enum CodingKeys: String, CodingKey {
      case folder
      case folderExists = "folder_exists"
      case manifestExists = "manifest_exists"
      case imageCount = "image_count"
    }
  }

  func getManifest(req: Request) async throws -> Response {
    _ = try? ReceiptBackfillManifest.syncDoneWithPhotos()
    let url = manifestURL()
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw Abort(.notFound, reason: "manifest.json missing — run: node scripts/receipt-backfill-scan.mjs")
    }
    let data = try Data(contentsOf: url)
    var headers = HTTPHeaders()
    headers.contentType = .json
    return Response(status: .ok, headers: headers, body: .init(data: data))
  }

  func status(req: Request) async throws -> StatusResponse {
    _ = try? ReceiptBackfillManifest.syncDoneWithPhotos()
    let dir = folder()
    let exists = FileManager.default.fileExists(atPath: dir.path)
    let manifestExists = FileManager.default.fileExists(atPath: manifestURL().path)
    var imageCount = 0
    if let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
      imageCount = files.filter { name in
        let lower = name.lowercased()
        return ["jpg", "jpeg", "png", "webp", "gif", "heic", "pdf"].contains(where: { lower.hasSuffix(".\($0)") })
      }.count
    }
    return StatusResponse(
      folder: dir.path,
      folderExists: exists,
      manifestExists: manifestExists,
      imageCount: imageCount
    )
  }

  func getImage(req: Request) async throws -> Response {
    guard let file = req.query[String.self, at: "file"]?.trimmingCharacters(in: .whitespacesAndNewlines),
          !file.isEmpty else {
      throw Abort(.badRequest, reason: "file required")
    }
    let safe = (file as NSString).lastPathComponent
    let url = folder().appendingPathComponent(safe)
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw Abort(.notFound, reason: "File not found")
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
    return Response(status: .ok, headers: headers, body: .init(data: data))
  }

  struct ConfirmBody: Content {
    var file: String
    /// Single invoice (legacy). Prefer `transactionIds` for one photo → many invoices.
    var transactionId: Int?
    var transactionIds: [Int]?
    var payDate: String?
    var bank: Int?
    var payType: Int?
    var markPaid: Bool?
    var earlyBird: Bool?
    /// Optional override when OCR amount is wrong (must still match invoice sum ±1).
    var amount: Int?
    /// Manual bank FPS / payee name to teach fingerprint (for unknown payers).
    var payeeName: String?
    enum CodingKeys: String, CodingKey {
      case file
      case transactionId = "transaction_id"
      case transactionIds = "transaction_ids"
      case payDate = "pay_date"
      case bank
      case payType = "pay_type"
      case markPaid = "mark_paid"
      case earlyBird = "early_bird"
      case amount
      case payeeName = "payee_name"
    }

    func resolvedIds() throws -> [Int] {
      var ids = transactionIds ?? []
      if let one = transactionId { ids.append(one) }
      var seen = Set<Int>()
      ids = ids.filter { seen.insert($0).inserted }
      guard !ids.isEmpty else {
        throw Abort(.badRequest, reason: "transaction_id or transaction_ids required")
      }
      guard ids.count <= 10 else {
        throw Abort(.badRequest, reason: "Maximum 10 invoices per photo")
      }
      return ids
    }
  }

  struct ConfirmResult: Content {
    var ok: Bool
    var filenames: [String]
    var transactionIds: [Int]
    enum CodingKeys: String, CodingKey {
      case ok
      case filenames
      case transactionIds = "transaction_ids"
    }
  }

  func confirm(req: Request) async throws -> ConfirmResult {
    let body = try req.content.decode(ConfirmBody.self)
    let ids = try body.resolvedIds()
    let safe = (body.file as NSString).lastPathComponent
    let src = folder().appendingPathComponent(safe)
    guard FileManager.default.fileExists(atPath: src.path) else {
      throw Abort(.notFound, reason: "Source file not found")
    }
    let db = try sqlDB(for: req)
    let data = try Data(contentsOf: src)
    let ext = ReceiptPhotoStore.extensionFor(contentType: nil, filename: safe)

    struct Meta: Decodable {
      var payDate: String?
      var payStatus: Int?
      enum CodingKeys: String, CodingKey {
        case payDate = "pay_date"
        case payStatus = "pay_status"
      }
    }

    var payDate: String?
    if let override = body.payDate?.trimmingCharacters(in: .whitespacesAndNewlines), !override.isEmpty {
      payDate = override
    }

    var filenames: [String] = []
    let markPaid = body.markPaid ?? false
    let bank = body.bank ?? 0
    let payType = body.payType ?? 1
    guard [0, 1].contains(bank), [0, 1].contains(payType) else {
      throw Abort(.badRequest, reason: "invalid bank/pay_type")
    }

    for tid in ids {
      let metaSQL = """
        SELECT DATE_FORMAT(pay_date, '%Y-%m-%d') AS pay_date, COALESCE(pay_status, 0) AS pay_status
        FROM transactions WHERE id = \(tid) LIMIT 1
        """
      guard let meta = try await db.raw(SQLQueryString(metaSQL)).all(decoding: Meta.self).first else {
        throw Abort(.notFound, reason: "Transaction \(tid) not found")
      }
      if payDate == nil, let d = meta.payDate, !d.isEmpty {
        payDate = d
      }
    }

    if (payDate == nil) {
      // Prefer OCR pay date from manifest (screenshot), not WhatsApp PHOTO- filename date.
      if let root = try? JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL())) as? [String: Any],
         let items = root["items"] as? [[String: Any]],
         let item = items.first(where: { ($0["file"] as? String) == safe }) {
        if let d = item["date"] as? String, !d.isEmpty {
          payDate = d
        }
      }
    }
    if payDate == nil {
      if let m = safe.range(of: #"PHOTO-(\d{4}-\d{2}-\d{2})"#, options: .regularExpression) {
        let s = String(safe[m])
        payDate = String(s.dropFirst(6))
      }
    }
    guard let payDate else {
      throw Abort(.badRequest, reason: "pay_date required")
    }

    // When OCR amount is known, invoice net sum (after optional early bird) must match photo.
    let ocrAmount = body.amount ?? Self.manifestAmount(forFile: safe, manifestURL: manifestURL())
    if let ocrAmount {
      struct PayRow: Decodable {
        var net: Double?
        var finalPrice: Double?
        var minus: Double?
        enum CodingKeys: String, CodingKey {
          case net
          case finalPrice = "final_price"
          case minus
        }
      }
      var sum = 0
      let earlyBird = body.earlyBird == true
      for tid in ids {
        let sql = """
          SELECT
            COALESCE(vtt.net, t.net) AS net,
            COALESCE(vtt.final_price, t.final_price) AS final_price,
            COALESCE(vtt.minus, t.minus) AS minus
          FROM transactions t
          LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
          WHERE t.id = \(tid)
          LIMIT 1
          """
        guard let row = try await db.raw(SQLQueryString(sql)).all(decoding: PayRow.self).first else {
          throw Abort(.notFound, reason: "Transaction \(tid) not found")
        }
        let net = Int(ceil(row.net ?? 0))
        let finalPrice = Int(ceil(row.finalPrice ?? 0))
        let minus = row.minus ?? 0
        let alreadyEB = abs(minus - EarlyBirdDiscount.amount) < 0.01
        if earlyBird {
          sum += alreadyEB ? net : max(0, finalPrice - Int(EarlyBirdDiscount.amount))
        } else {
          sum += net
        }
      }
      if abs(sum - ocrAmount) > 1 {
        throw Abort(
          .badRequest,
          reason: "Invoice sum \(sum) ≠ photo amount \(ocrAmount) — adjust selection or early bird"
        )
      }
    }

    for tid in ids {
      // One invoice → one photo. Allow re-confirm only for this same backfill file.
      let alreadyThisFile: Bool = {
        guard let root = try? JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL())) as? [String: Any],
              let items = root["items"] as? [[String: Any]],
              let item = items.first(where: { ($0["file"] as? String) == safe }) else { return false }
        let done = (item["done"] as? Bool) == true || (item["status"] as? String) == "done"
        guard done else { return false }
        var claimed: [Int] = []
        if let one = item["confirmed_transaction_id"] as? Int { claimed.append(one) }
        if let one = item["confirmed_transaction_id"] as? NSNumber { claimed.append(one.intValue) }
        if let arr = item["confirmed_transaction_ids"] as? [Int] { claimed.append(contentsOf: arr) }
        if let arr = item["confirmed_transaction_ids"] as? [NSNumber] { claimed.append(contentsOf: arr.map(\.intValue)) }
        return claimed.contains(tid)
      }()
      if ReceiptPhotoStore.hasPhoto(transactionId: tid), !alreadyThisFile {
        throw Abort(
          .conflict,
          reason: "Invoice #\(tid) already has a receipt photo — remove it in Payments first, or pick another invoice"
        )
      }
      if let other = ReceiptBackfillManifest.otherFileClaims(transactionId: tid, excludingFile: safe), !alreadyThisFile {
        throw Abort(
          .conflict,
          reason: "Invoice #\(tid) is already linked to \(other)"
        )
      }
    }

    for tid in ids {
      let metaSQL = """
        SELECT DATE_FORMAT(pay_date, '%Y-%m-%d') AS pay_date, COALESCE(pay_status, 0) AS pay_status
        FROM transactions WHERE id = \(tid) LIMIT 1
        """
      guard let meta = try await db.raw(SQLQueryString(metaSQL)).all(decoding: Meta.self).first else {
        throw Abort(.notFound, reason: "Transaction \(tid) not found")
      }

      if body.earlyBird == true {
        try await EarlyBirdDiscount.applyOne(transactionId: tid, db: db)
      }
      let status = meta.payStatus ?? 0
      if markPaid && status == 0 {
        let payStatus = payType == 1 ? 2 : 1
        let bankDateSQL = payType == 1 ? "'\(payDate)'" : "NULL"
        let updateSQL = """
          UPDATE transactions
          SET pay_date = '\(payDate)',
              pay_type = \(payType),
              pay_status = \(payStatus),
              bank = \(bank),
              bank_date = \(bankDateSQL),
              updated_at = NOW()
          WHERE id = \(tid) AND COALESCE(pay_status, 0) = 0
          """
        try await db.raw(SQLQueryString(updateSQL)).run()
      } else if status > 0 {
        // Already paid: still apply the confirmed photo pay date (and bank_date if banked).
        let bankDateSQL = status == 2 ? "'\(payDate)'" : "bank_date"
        let updateSQL = """
          UPDATE transactions
          SET pay_date = '\(payDate)',
              bank_date = \(bankDateSQL),
              updated_at = NOW()
          WHERE id = \(tid)
          """
        try await db.raw(SQLQueryString(updateSQL)).run()
      }

      let name = try ReceiptPhotoStore.save(
        data: data,
        payDate: payDate,
        transactionId: tid,
        ext: ext
      )
      filenames.append(name)
    }

    try ReceiptBackfillManifest.markDoneExclusive(file: safe, transactionIds: ids)

    // Teach payee fingerprint for unknown bank FPS names (manual and/or OCR preview)
    struct TxMeta: Decodable {
      var studentId: Int?
      var studentName: String?
      enum CodingKeys: String, CodingKey {
        case studentId = "student_id"
        case studentName = "student_name"
      }
    }
    var ocrHint: String?
    if let root = try? JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL())) as? [String: Any],
       let items = root["items"] as? [[String: Any]],
       let item = items.first(where: { ($0["file"] as? String) == safe }) {
      ocrHint = item["ocr_preview"] as? String
    }
    let manualPayee = body.payeeName?.trimmingCharacters(in: .whitespacesAndNewlines)
    for tid in ids {
      let metaSQL = """
        SELECT t.student_id, us.student_name
        FROM transactions t
        JOIN user_students us ON us.id = t.student_id
        WHERE t.id = \(tid) LIMIT 1
        """
      guard let meta = try await db.raw(SQLQueryString(metaSQL)).all(decoding: TxMeta.self).first,
            let sid = meta.studentId else { continue }
      let payee = (manualPayee?.isEmpty == false) ? manualPayee : meta.studentName
      _ = try? PayerFingerprintStore.learn(
        studentId: sid,
        studentName: meta.studentName,
        transactionId: tid,
        payeeName: payee,
        extraHintText: ocrHint
      )
    }

    return ConfirmResult(ok: true, filenames: filenames, transactionIds: ids)
  }

  private func sqlDB(for req: Request) throws -> SQLDatabase {
    guard let db = req.db as? SQLDatabase else {
      throw Abort(.internalServerError, reason: "Database does not support SQL")
    }
    return db
  }

  /// OCR amount from local manifest for this backfill file, if any.
  private static func manifestAmount(forFile file: String, manifestURL url: URL) -> Int? {
    guard FileManager.default.fileExists(atPath: url.path),
          let root = try? JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
          let items = root["items"] as? [[String: Any]],
          let item = items.first(where: { ($0["file"] as? String) == file }) else { return nil }
    if let n = item["amount"] as? Int { return n }
    if let n = item["amount"] as? NSNumber { return n.intValue }
    if let d = item["amount"] as? Double { return Int(d.rounded()) }
    return nil
  }
}
