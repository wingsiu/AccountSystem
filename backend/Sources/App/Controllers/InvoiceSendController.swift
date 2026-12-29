import Fluent
import JWT
import SQLKit
import Vapor

struct InvoiceSendController {
    private static let hkTimeZone = TimeZone(identifier: "Asia/Hong_Kong")!

    // MARK: - Response types

    struct SendQueueInvoice: Content {
        var transactionId: Int
        var studentId: Int
        var studentName: String
        var chiName: String?
        var whatsapp: String?
        var whatsappName: String?
        var createdAt: String?
        var dueDate: String?
        var originalPrice: Double?
        var discount: String?
        var minus: Double?
        var remarks: String?
        var net: Int?
        var lessonCount: Int
        var julAugLessonCount: Int?
        var summerEligible: Bool?
        var earlyBirdApplied: Bool?
        var invoiceSentAt: String?
        var payStatus: Int?
        var message: String
        var waLink: String?
        var waAppLink: String?
        var waWebLink: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case studentId = "student_id"
            case studentName = "student_name"
            case chiName = "chi_name"
            case whatsapp
            case whatsappName = "whatsapp_name"
            case createdAt = "created_at"
            case dueDate = "due_date"
            case originalPrice = "original_price"
            case discount
            case minus
            case remarks
            case net
            case lessonCount = "lesson_count"
            case julAugLessonCount = "jul_aug_lesson_count"
            case summerEligible = "summer_eligible"
            case earlyBirdApplied = "early_bird_applied"
            case invoiceSentAt = "invoice_sent_at"
            case payStatus = "pay_status"
            case message
            case waLink = "wa_link"
            case waAppLink = "wa_app_link"
            case waWebLink = "wa_web_link"
        }
    }

    struct SendQueueSummary: Content {
        var total: Int
        var withWhatsapp: Int
        var missingWhatsapp: Int
        var unsent: Int
        enum CodingKeys: String, CodingKey {
            case total
            case withWhatsapp = "with_whatsapp"
            case missingWhatsapp = "missing_whatsapp"
            case unsent
        }
    }

    struct SendQueueResponse: Content {
        var fromDate: String
        var toDate: String
        var invoices: [SendQueueInvoice]
        var summary: SendQueueSummary
        enum CodingKeys: String, CodingKey {
            case fromDate = "from_date"
            case toDate = "to_date"
            case invoices
            case summary
        }
    }

    struct MarkSentRequest: Content {
        var sent: Bool?
    }

    struct MarkSentResponse: Content {
        var transactionId: Int
        var invoiceSentAt: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case invoiceSentAt = "invoice_sent_at"
        }
    }

    struct BatchMarkSentRequest: Content {
        var transactionIds: [Int]
        var sent: Bool?
        enum CodingKeys: String, CodingKey {
            case transactionIds = "transaction_ids"
            case sent
        }
    }

    struct BatchMarkSentResponse: Content {
        var updated: Int
        var transactionIds: [Int]
        enum CodingKeys: String, CodingKey {
            case updated
            case transactionIds = "transaction_ids"
        }
    }

    struct ApplyEarlyBirdRequest: Content {
        var transactionIds: [Int]
        var amount: Double?
        var remarks: String?
        /// If true, only update invoices that look like summer (Jul+Aug, >5 lessons).
        var summerOnly: Bool?
        enum CodingKeys: String, CodingKey {
            case transactionIds = "transaction_ids"
            case amount
            case remarks
            case summerOnly = "summer_only"
        }
    }

    // MARK: - Raw rows

    private struct QueueRaw: Decodable {
        var transactionId: Int
        var studentId: Int
        var studentName: String
        var chiName: String?
        var whatsapp: String?
        var whatsappName: String?
        var createdAt: String?
        var dueDate: String?
        var originalPrice: Double?
        var discount: String?
        var finalPrice: Double?
        var minus: Double?
        var remarks: String?
        var net: Double?
        var lessonCount: Int?
        var julAugLessonCount: Int?
        var summerEligible: Int?
        var invoiceSentAt: String?
        var payStatus: Int?
        var form: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case studentId = "student_id"
            case studentName = "student_name"
            case chiName = "chi_name"
            case whatsapp
            case whatsappName = "whatsapp_name"
            case createdAt = "created_at"
            case dueDate = "due_date"
            case originalPrice = "original_price"
            case discount
            case finalPrice = "final_price"
            case minus
            case remarks
            case net
            case lessonCount = "lesson_count"
            case julAugLessonCount = "jul_aug_lesson_count"
            case summerEligible = "summer_eligible"
            case invoiceSentAt = "invoice_sent_at"
            case payStatus = "pay_status"
            case form
        }
    }

    struct LessonLineRaw: Decodable {
        var classCode: String?
        var lessonDate: String?
        var startTime: String?
        var endTime: String?
        var price: Double?
        enum CodingKeys: String, CodingKey {
            case classCode = "class_code"
            case lessonDate = "lesson_date"
            case startTime = "start_time"
            case endTime = "end_time"
            case price
        }
    }

    // MARK: - Routes

    func sendQueue(req: Request) async throws -> SendQueueResponse {
        let db = try sqlDB(for: req)
        let fromDate = try resolveDateQuery(req: req, key: "from", defaultDaysBack: 7)
        let toDate = try resolveDateQuery(req: req, key: "to", defaultDaysBack: 0)
        let billingMonth = Self.resolveBillingMonth(req: req)
        let billingYear = Self.resolveBillingYear(req: req, month: billingMonth)
        let (sentFilter, waFilter) = Self.resolveSendQueueFilters(req: req)
        let earlyBird = Self.resolveEarlyBird(req: req)
        let messageHeading = req.query[String.self, at: "message_heading"]
        let messageRemarks = req.query[String.self, at: "message_remarks"]

        var whereClause = """
            WHERE DATE(t.created_at) >= '\(fromDate)'
              AND DATE(t.created_at) <= '\(toDate)'
              \(Self.lessonPeriodIncludesMonthSQL(month: billingMonth, year: billingYear))
            """

        switch sentFilter {
        case "sent":
            whereClause += " AND t.invoice_sent_at IS NOT NULL"
        case "unsent":
            // Daily queue is unpaid only. Sent / all include paid invoices so they can be resent.
            whereClause += " AND COALESCE(t.pay_status, 0) = 0 AND t.invoice_sent_at IS NULL"
        default:
            break
        }

        switch waFilter {
        case "has_wa":
            whereClause += " AND us.whatsapp IS NOT NULL AND TRIM(us.whatsapp) <> ''"
        case "missing_wa":
            whereClause += " AND (us.whatsapp IS NULL OR TRIM(us.whatsapp) = '')"
        default:
            break
        }

        let sql = """
            SELECT
              t.id AS transaction_id,
              t.student_id,
              us.student_name,
              us.chi_name,
              us.form,
              us.whatsapp,
              us.whatsapp_name,
              DATE_FORMAT(t.created_at, '%Y-%m-%d') AS created_at,
              DATE_FORMAT(t.due_date, '%Y-%m-%d') AS due_date,
              COALESCE(vtt.original_price, t.original_price) AS original_price,
              COALESCE(vtt.discount, t.discount) AS discount,
              COALESCE(vtt.final_price, t.final_price) AS final_price,
              COALESCE(vtt.minus, t.minus) AS minus,
              t.remarks AS remarks,
              COALESCE(vtt.net, t.net) AS net,
              (SELECT COUNT(*) FROM transaction_lesson tl WHERE tl.transaction_id = t.id) AS lesson_count,
              \(EarlyBirdDiscount.julAugLessonCountSQL()) AS jul_aug_lesson_count,
              CASE WHEN \(EarlyBirdDiscount.isSummerEligibleSQL()) THEN 1 ELSE 0 END AS summer_eligible,
              DATE_FORMAT(t.invoice_sent_at, '%Y-%m-%d %H:%i') AS invoice_sent_at,
              COALESCE(t.pay_status, 0) AS pay_status
            FROM transactions t
            JOIN user_students us ON us.id = t.student_id
            LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
            \(whereClause)
            ORDER BY COALESCE(t.pay_status, 0) ASC, t.created_at ASC, t.id ASC
            LIMIT 500
            """

        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: QueueRaw.self)
        let txIds = rows.map(\.transactionId)
        let linesByTx = try await fetchLessonLinesMap(transactionIds: txIds, db: db)

        var invoices: [SendQueueInvoice] = []
        for row in rows {
            let lines = linesByTx[row.transactionId] ?? []
            invoices.append(Self.makeSendQueueInvoice(
                from: row,
                lines: lines,
                billingMonth: billingMonth,
                earlyBird: earlyBird,
                messageHeading: messageHeading,
                messageRemarks: messageRemarks
            ))
        }

        let withWa = invoices.filter { !($0.whatsapp ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        let unsent = invoices.filter { ($0.invoiceSentAt ?? "").isEmpty }.count

        return SendQueueResponse(
            fromDate: fromDate,
            toDate: toDate,
            invoices: invoices,
            summary: SendQueueSummary(
                total: invoices.count,
                withWhatsapp: withWa,
                missingWhatsapp: invoices.count - withWa,
                unsent: unsent
            )
        )
    }

    /// Single invoice: WhatsApp message + links (same text as Send Invoices web UI).
    func invoiceSendInfo(req: Request) async throws -> SendQueueInvoice {
        let db = try sqlDB(for: req)
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid transaction id")
        }
        let billingMonth = Self.resolveBillingMonth(req: req)
        let earlyBird = Self.resolveEarlyBird(req: req)
        let messageHeading = req.query[String.self, at: "message_heading"]
        let messageRemarks = req.query[String.self, at: "message_remarks"]

        let sql = """
            SELECT
              t.id AS transaction_id,
              t.student_id,
              us.student_name,
              us.chi_name,
              us.form,
              us.whatsapp,
              us.whatsapp_name,
              DATE_FORMAT(t.created_at, '%Y-%m-%d') AS created_at,
              DATE_FORMAT(t.due_date, '%Y-%m-%d') AS due_date,
              COALESCE(vtt.original_price, t.original_price) AS original_price,
              COALESCE(vtt.discount, t.discount) AS discount,
              COALESCE(vtt.final_price, t.final_price) AS final_price,
              COALESCE(vtt.minus, t.minus) AS minus,
              t.remarks AS remarks,
              COALESCE(vtt.net, t.net) AS net,
              (SELECT COUNT(*) FROM transaction_lesson tl WHERE tl.transaction_id = t.id) AS lesson_count,
              \(EarlyBirdDiscount.julAugLessonCountSQL()) AS jul_aug_lesson_count,
              CASE WHEN \(EarlyBirdDiscount.isSummerEligibleSQL()) THEN 1 ELSE 0 END AS summer_eligible,
              DATE_FORMAT(t.invoice_sent_at, '%Y-%m-%d %H:%i') AS invoice_sent_at,
              COALESCE(t.pay_status, 0) AS pay_status
            FROM transactions t
            JOIN user_students us ON us.id = t.student_id
            LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
            WHERE t.id = \(id)
            LIMIT 1
            """
        guard let row = try await db.raw(SQLQueryString(sql)).all(decoding: QueueRaw.self).first else {
            throw Abort(.notFound, reason: "Invoice \(id) not found")
        }
        let lines = try await fetchLessonLines(transactionId: id, db: db)
        return Self.makeSendQueueInvoice(
            from: row,
            lines: lines,
            billingMonth: billingMonth,
            earlyBird: earlyBird,
            messageHeading: messageHeading,
            messageRemarks: messageRemarks
        )
    }

    private static func makeSendQueueInvoice(
        from row: QueueRaw,
        lines: [LessonLineRaw],
        billingMonth: Int?,
        earlyBird: Bool,
        messageHeading: String?,
        messageRemarks: String?
    ) -> SendQueueInvoice {
        let netInt = row.net.map { Int(ceil($0)) }
        let minusVal = row.minus ?? 0
        let earlyBirdApplied = abs(minusVal - EarlyBirdDiscount.amount) < 0.01
        let message = buildInvoiceMessage(
            transactionId: row.transactionId,
            studentName: row.studentName,
            chiName: row.chiName,
            net: netInt,
            dueDate: row.dueDate,
            createdAt: row.createdAt,
            discount: row.discount,
            finalPrice: row.finalPrice,
            minus: row.minus,
            remarks: row.remarks,
            lines: lines,
            billingMonth: billingMonth,
            messageHeading: messageHeading,
            messageRemarks: messageRemarks,
            earlyBird: earlyBird,
            studentForm: row.form
        )
        let wa = WhatsAppLinkBuilder.build(phone: row.whatsapp, message: message)
        return SendQueueInvoice(
            transactionId: row.transactionId,
            studentId: row.studentId,
            studentName: row.studentName,
            chiName: row.chiName,
            whatsapp: row.whatsapp,
            whatsappName: row.whatsappName,
            createdAt: row.createdAt,
            dueDate: row.dueDate,
            originalPrice: row.originalPrice,
            discount: row.discount,
            minus: row.minus,
            remarks: row.remarks,
            net: netInt,
            lessonCount: row.lessonCount ?? lines.count,
            julAugLessonCount: row.julAugLessonCount,
            summerEligible: (row.summerEligible ?? 0) == 1,
            earlyBirdApplied: earlyBirdApplied,
            invoiceSentAt: row.invoiceSentAt,
            payStatus: row.payStatus,
            message: message,
            waLink: wa?.app,
            waAppLink: wa?.app,
            waWebLink: wa?.web
        )
    }

    func markSent(req: Request) async throws -> MarkSentResponse {
        let db = try sqlDB(for: req)
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid transaction id")
        }
        let body = (try? req.content.decode(MarkSentRequest.self)) ?? MarkSentRequest(sent: true)
        let markSent = body.sent ?? true

        try await ensureTransactionExists(id: id, db: db)

        if markSent {
            let sql = """
                UPDATE transactions
                SET invoice_sent_at = NOW(), updated_at = NOW()
                WHERE id = \(id) AND pay_status = 0
                """
            try await db.raw(SQLQueryString(sql)).run()
        } else {
            let sql = """
                UPDATE transactions
                SET invoice_sent_at = NULL, updated_at = NOW()
                WHERE id = \(id)
                """
            try await db.raw(SQLQueryString(sql)).run()
        }

        let row = try await fetchInvoiceSentAt(id: id, db: db)
        return MarkSentResponse(transactionId: id, invoiceSentAt: row)
    }

    func batchMarkSent(req: Request) async throws -> BatchMarkSentResponse {
        let db = try sqlDB(for: req)
        let body = try req.content.decode(BatchMarkSentRequest.self)
        guard !body.transactionIds.isEmpty else {
            throw Abort(.badRequest, reason: "transaction_ids must not be empty")
        }
        guard body.transactionIds.count <= 200 else {
            throw Abort(.badRequest, reason: "Maximum 200 invoices per batch")
        }
        let markSent = body.sent ?? true
        let idList = body.transactionIds.map(String.init).joined(separator: ",")

        if markSent {
            let sql = """
                UPDATE transactions
                SET invoice_sent_at = NOW(), updated_at = NOW()
                WHERE id IN (\(idList)) AND pay_status = 0
                """
            try await db.raw(SQLQueryString(sql)).run()
        } else {
            let sql = """
                UPDATE transactions
                SET invoice_sent_at = NULL, updated_at = NOW()
                WHERE id IN (\(idList))
                """
            try await db.raw(SQLQueryString(sql)).run()
        }

        let updatedIds = try await fetchUpdatedSentIds(ids: body.transactionIds, markSent: markSent, db: db)
        return BatchMarkSentResponse(updated: updatedIds.count, transactionIds: updatedIds)
    }

    /// Persist early bird: minus=$100, remarks="Early bird discount", recompute net.
    func applyEarlyBird(req: Request) async throws -> EarlyBirdDiscount.ApplyResult {
        let db = try sqlDB(for: req)
        let body = try req.content.decode(ApplyEarlyBirdRequest.self)
        guard !body.transactionIds.isEmpty else {
            throw Abort(.badRequest, reason: "transaction_ids must not be empty")
        }
        guard body.transactionIds.count <= 200 else {
            throw Abort(.badRequest, reason: "Maximum 200 invoices per batch")
        }

        var ids = body.transactionIds
        if body.summerOnly ?? true {
            let idList = ids.map(String.init).joined(separator: ",")
            struct Row: Decodable { var id: Int }
            let filterSQL = """
                SELECT t.id AS id
                FROM transactions t
                WHERE t.id IN (\(idList))
                  AND (\(EarlyBirdDiscount.isSummerEligibleSQL()))
                """
            let eligible = try await db.raw(SQLQueryString(filterSQL)).all(decoding: Row.self)
            ids = eligible.map(\.id)
            if ids.isEmpty {
                throw Abort(.badRequest, reason: "No selected invoices qualify as summer (Jul+Aug lessons, >5)")
            }
        }

        let amount = body.amount ?? EarlyBirdDiscount.amount
        let remarks = body.remarks ?? EarlyBirdDiscount.remarks
        let updated = try await EarlyBirdDiscount.apply(
            transactionIds: ids,
            amount: amount,
            remarks: remarks,
            db: db
        )
        return EarlyBirdDiscount.ApplyResult(
            updated: updated.count,
            transactionIds: updated,
            amount: amount,
            remarks: remarks
        )
    }

    // MARK: - Helpers

    func sqlDB(for req: Request) throws -> SQLDatabase {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "Database does not support SQL")
        }
        return db
    }

    private func resolveDateQuery(req: Request, key: String, defaultDaysBack: Int) throws -> String {
        if let value = req.query[String.self, at: key], !value.isEmpty {
            return try validateDateString(value)
        }
        let cal = Self.hkCalendar()
        let base = cal.date(byAdding: .day, value: -defaultDaysBack, to: Date()) ?? Date()
        return Self.formatDate(base)
    }

    private func validateDateString(_ value: String) throws -> String {
        let pattern = #"^\d{4}-\d{2}-\d{2}$"#
        guard value.range(of: pattern, options: .regularExpression) != nil else {
            throw Abort(.badRequest, reason: "\(value) must be YYYY-MM-DD")
        }
        return value
    }

    private static func hkCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = hkTimeZone
        return cal
    }

    private static func formatDate(_ date: Date) -> String {
        let cal = hkCalendar()
        let y = cal.component(.year, from: date)
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Billing month for WA text: on/after the 20th → next calendar month (e.g. 25 Mar → 4).
    static func defaultBillingMonthHK(date: Date = Date()) -> Int {
        let cal = hkCalendar()
        let day = cal.component(.day, from: date)
        var month = cal.component(.month, from: date)
        if day >= 20 {
            month += 1
            if month > 12 { month = 1 }
        }
        return month
    }

    static func resolveBillingMonth(req: Request) -> Int {
        if let raw = req.query[String.self, at: "billing_month"], let value = Int(raw), (1 ... 12).contains(value) {
            return value
        }
        return defaultBillingMonthHK()
    }

    /// Calendar year for `billing_month`. Explicit `billing_year` wins; otherwise the latest
    /// occurrence of that month (the active billing month may be next month on/after the 20th).
    static func resolveBillingYear(req: Request, month: Int) -> Int {
        if let raw = req.query[String.self, at: "billing_year"], let value = Int(raw), (2000 ... 2100).contains(value) {
            return value
        }
        return billingYear(for: month)
    }

    static func billingYear(for month: Int, date: Date = Date()) -> Int {
        let cal = hkCalendar()
        let year = cal.component(.year, from: date)
        let current = cal.component(.month, from: date)
        let day = cal.component(.day, from: date)
        let active = defaultBillingMonthHK(date: date)
        let activeYear = (day >= 20 && current == 12) ? year + 1 : year
        if month == active { return activeYear }
        if month <= current { return year }
        return year - 1
    }

    /// Keep invoices that have at least one lesson in the selected calendar month and year.
    static func lessonPeriodIncludesMonthSQL(month: Int, year: Int) -> String {
        """
            AND EXISTS (
              SELECT 1
              FROM transaction_lesson tl
              JOIN lesson_students ls ON ls.id = tl.lesson_stu_id
              JOIN lessons l ON l.id = ls.lesson_id
              WHERE tl.transaction_id = t.id
                AND YEAR(l.date) = \(year)
                AND MONTH(l.date) = \(month)
            )
            """
    }

    /// `sent`: unsent | sent | all. `filter` (legacy or WA): all | has_wa | missing_wa | unsent | sent.
    static func resolveSendQueueFilters(req: Request) -> (sent: String, wa: String) {
        if let sent = req.query[String.self, at: "sent"], !sent.isEmpty {
            let wa = req.query[String.self, at: "filter"] ?? "all"
            let waNorm = (wa == "has_wa" || wa == "missing_wa") ? wa : "all"
            let sentNorm = (sent == "sent" || sent == "all") ? sent : "unsent"
            return (sentNorm, waNorm)
        }
        let legacy = req.query[String.self, at: "filter"] ?? "unsent"
        switch legacy {
        case "sent", "unsent", "all":
            return (legacy, "all")
        case "has_wa", "missing_wa":
            return ("unsent", legacy)
        default:
            return ("unsent", "all")
        }
    }

    private func ensureTransactionExists(id: Int, db: SQLDatabase) async throws {
        struct IdOnly: Decodable { var id: Int }
        let sql = "SELECT id FROM transactions WHERE id = \(id) LIMIT 1"
        guard try await db.raw(SQLQueryString(sql)).all(decoding: IdOnly.self).first != nil else {
            throw Abort(.notFound, reason: "Transaction \(id) not found")
        }
    }

    func fetchInvoiceSentAt(id: Int, db: SQLDatabase) async throws -> String? {
        struct SentOnly: Decodable {
            var invoiceSentAt: String?
            enum CodingKeys: String, CodingKey { case invoiceSentAt = "invoice_sent_at" }
        }
        let sql = """
            SELECT DATE_FORMAT(invoice_sent_at, '%Y-%m-%d %H:%i') AS invoice_sent_at
            FROM transactions WHERE id = \(id) LIMIT 1
            """
        return try await db.raw(SQLQueryString(sql)).all(decoding: SentOnly.self).first?.invoiceSentAt
    }

    private func fetchUpdatedSentIds(ids: [Int], markSent: Bool, db: SQLDatabase) async throws -> [Int] {
        let idList = ids.map(String.init).joined(separator: ",")
        let condition = markSent ? "invoice_sent_at IS NOT NULL" : "invoice_sent_at IS NULL"
        struct IdOnly: Decodable { var id: Int }
        let sql = "SELECT id FROM transactions WHERE id IN (\(idList)) AND \(condition)"
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: IdOnly.self)
        return rows.map(\.id)
    }

    func fetchLessonLines(transactionId: Int, db: SQLDatabase) async throws -> [LessonLineRaw] {
        let map = try await fetchLessonLinesMap(transactionIds: [transactionId], db: db)
        return map[transactionId] ?? []
    }

    private struct LessonLineWithTx: Decodable {
        var transactionId: Int
        var classCode: String?
        var lessonDate: String?
        var startTime: String?
        var endTime: String?
        var price: Double?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case classCode = "class_code"
            case lessonDate = "lesson_date"
            case startTime = "start_time"
            case endTime = "end_time"
            case price
        }
    }

    func fetchLessonLinesMap(transactionIds: [Int], db: SQLDatabase) async throws -> [Int: [LessonLineRaw]] {
        guard !transactionIds.isEmpty else { return [:] }
        let idList = transactionIds.map(String.init).joined(separator: ",")
        let sql = """
            SELECT transaction_id, class_code,
                   DATE_FORMAT(lesson_date, '%Y-%m-%d') AS lesson_date,
                   start_time, end_time, price
            FROM view_transactions
            WHERE transaction_id IN (\(idList))
            ORDER BY transaction_id, class_code, lesson_date
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: LessonLineWithTx.self)
        var map: [Int: [LessonLineRaw]] = [:]
        for row in rows {
            let line = LessonLineRaw(
                classCode: row.classCode,
                lessonDate: row.lessonDate,
                startTime: row.startTime,
                endTime: row.endTime,
                price: row.price
            )
            map[row.transactionId, default: []].append(line)
        }
        return map
    }

    private struct InvoicePDFRowRaw: Decodable {
        var transactionId: Int
        var studentId: Int
        var studentName: String
        var classCode: String?
        var subject: String?
        var des: String?
        var date: String?
        var startTime: String?
        var endTime: String?
        var originalPrice: Double?
        var price: Double?
        var finalPrice: Double?
        var payStatus: Int?
        var payType: Int?
        var dueDate: String?
        var payDate: String?
        var cheque: String?
        var receiptRef: String?
        var minus: Double?
        var remarks: String?
        var net: Double?
        var invoiceDate: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case studentId = "student_id"
            case studentName = "student_name"
            case classCode = "class_code"
            case subject
            case des
            case date
            case startTime = "start_time"
            case endTime = "end_time"
            case originalPrice = "original_price"
            case price
            case finalPrice = "final_price"
            case payStatus = "pay_status"
            case payType = "pay_type"
            case dueDate = "due_date"
            case payDate = "pay_date"
            case cheque
            case receiptRef = "receipt_ref"
            case minus
            case remarks
            case net
            case invoiceDate = "invoice_date"
        }
    }

    /// Resolve display name for "Issued By" from the logged-in user (JWT).
    func issuedByLabel(req: Request) async throws -> String {
        if let bearer = req.headers.bearerAuthorization {
            let payload = try req.jwt.verify(bearer.token, as: UserTokenPayload.self)
            if let user = try await AuthUserLookup.find(payload.userID, on: req.db) {
                let username = user.username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !username.isEmpty { return username }
                let email = user.email?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !email.isEmpty { return email }
            }
        }
        if let env = Environment.get("INVOICE_ISSUED_BY"), !env.isEmpty {
            return env
        }
        return "Ark Education"
    }

    /// Legacy ark fluentreports only (A5 landscape, company header, table lines).
    func buildInvoicePDF(transactionId: Int, db: SQLDatabase, issuedBy: String) async throws -> Data {
        guard LegacyInvoicePDFService.isAvailable() else {
            throw Abort(.internalServerError, reason: """
                Invoice PDF engine not installed. On the Mac running the backend run:
                cd scripts && npm install
                Then restart the backend.
                """)
        }
        return try LegacyInvoicePDFService.generate(transactionId: transactionId, issuedBy: issuedBy)
    }

    func fetchInvoicePDFData(transactionId: Int, db: SQLDatabase) async throws -> InvoicePDFBuilder.InvoiceData {
        let sql = """
            SELECT vt.transaction_id, vt.student_id, vt.student_name, vt.class_code, vt.subject, vt.des,
                   vt.date, vt.start_time, vt.end_time, vt.original_price, vt.price,
                   vt.final_price, vt.pay_status, vt.pay_type, vt.due_date, vt.pay_date, vt.cheque,
                   vt.minus, vt.remarks, vt.net,
                   DATE_FORMAT(t.created_at, '%Y-%m-%d') AS invoice_date,
                   (
                     SELECT a.ref_no FROM income_transactions it
                     JOIN tbl_accDetails a ON a.id = it.acc_detail_id
                     WHERE it.transaction_id = vt.transaction_id
                       AND a.ref_no IS NOT NULL AND TRIM(a.ref_no) <> ''
                     ORDER BY a.ref_no ASC
                     LIMIT 1
                   ) AS receipt_ref
            FROM view_transactions vt
            JOIN transactions t ON t.id = vt.transaction_id
            WHERE vt.transaction_id = \(transactionId)
            ORDER BY vt.class_code, vt.lesson_date
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: InvoicePDFRowRaw.self)
        guard let first = rows.first else {
            throw Abort(.notFound, reason: "No invoice lines for transaction \(transactionId)")
        }

        let lessonRows: [InvoicePDFBuilder.LessonRow] = rows.compactMap { row in
            guard let code = row.classCode, !code.isEmpty else { return nil }
            return InvoicePDFBuilder.LessonRow(
                subject: row.subject ?? "",
                classCode: code,
                dateLabel: row.date ?? "",
                startTime: row.startTime ?? "",
                endTime: row.endTime ?? "",
                originalPrice: row.originalPrice ?? 0,
                price: row.price ?? 0,
                discountLabel: row.des ?? ""
            )
        }

        return InvoicePDFBuilder.InvoiceData(
            transactionId: first.transactionId,
            studentId: first.studentId,
            studentName: first.studentName,
            dueDate: first.dueDate,
            payDate: first.payDate,
            invoiceDate: first.invoiceDate,
            payStatus: first.payStatus ?? 0,
            payType: first.payType,
            cheque: first.cheque,
            receiptRef: first.receiptRef,
            issuedBy: "Ark Education",
            minus: first.minus ?? 0,
            finalPrice: first.finalPrice ?? 0,
            net: first.net ?? 0,
            remarks: first.remarks,
            groups: InvoicePDFBuilder.groupRows(lessonRows)
        )
    }

    private static func resolveEarlyBird(req: Request) -> Bool {
        if let value = req.query[Bool.self, at: "early_bird"] {
            return value
        }
        let raw = req.query[String.self, at: "early_bird"]?.lowercased() ?? ""
        return raw == "true" || raw == "1" || raw == "yes"
    }

    /// Current 4-lesson summer price by form (新價).
    private static let summerListedPrice: [String: Int] = [
        "P1": 1332, "P2": 1332, "P3": 1332, "P4": 1332, "P5": 1332, "P6": 1332,
        "F1": 1368, "F2": 1404, "F3": 1440, "F4": 1476, "F5": 1512, "F6": 1548,
    ]

    /// Last year's 4-lesson price for the same form (原價).
    private static let summerLastYearPrice: [String: Int] = [
        "P1": 1296, "P2": 1296, "P3": 1296, "P4": 1296, "P5": 1296, "P6": 1296,
        "F2": 1368, "F3": 1404, "F4": 1440, "F5": 1476, "F6": 1512,
    ]

    private static func normalizeStudentForm(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        s = s.replacingOccurrences(of: ".", with: "")
        s = s.replacingOccurrences(of: " ", with: "")
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("F"), let n = Int(s.dropFirst()), (1 ... 6).contains(n) {
            return "F\(n)"
        }
        if s.hasPrefix("P"), let n = Int(s.dropFirst()), (1 ... 6).contains(n) {
            return "P\(n)"
        }
        return s
    }

    private static func summerOldNewPrices(form: String?) -> (old: Int, new: Int)? {
        guard let key = normalizeStudentForm(form), let newPrice = summerListedPrice[key] else {
            return nil
        }
        let oldPrice = summerLastYearPrice[key] ?? newPrice
        return (oldPrice, newPrice)
    }

    private static func inferFormFromClassCode(_ code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
            return nil
        }
        let upper = code.uppercased()
        // Primary-style codes e.g. EN3P1 → P3
        if let re = try? NSRegularExpression(pattern: #"P([1-6])"#),
           let m = re.firstMatch(in: upper, range: NSRange(upper.startIndex..., in: upper)),
           let r = Range(m.range(at: 1), in: upper),
           let n = Int(upper[r])
        {
            return "P\(n)"
        }
        // Secondary-style codes e.g. MA3O1, PH4Y1 → F3 / F4
        if let re = try? NSRegularExpression(pattern: #"^[A-Z]{1,3}([1-6])"#),
           let m = re.firstMatch(in: upper, range: NSRange(upper.startIndex..., in: upper)),
           let r = Range(m.range(at: 1), in: upper),
           let n = Int(upper[r])
        {
            return "F\(n)"
        }
        return nil
    }

    private static func inferFormFromNet(_ net: Int?) -> String? {
        guard let net, net > 0 else { return nil }
        for (form, price) in summerListedPrice where price == net {
            return form
        }
        return nil
    }

    /// Prefer class on invoice (e.g. MA3O1 → F3), then student form, then net matching 4-lesson price.
    private static func resolveEarlyBirdForm(
        studentForm: String?,
        lines: [LessonLineRaw],
        net: Int?
    ) -> String? {
        let classForms = lines.compactMap { inferFormFromClassCode($0.classCode) }
        let classForm = Dictionary(grouping: classForms, by: { $0 })
            .max(by: { $0.value.count < $1.value.count })?
            .key

        let studentKey = normalizeStudentForm(studentForm)
        let netForm = inferFormFromNet(net)

        if let classForm {
            return classForm
        }
        if let studentKey, summerListedPrice[studentKey] != nil {
            return studentKey
        }
        return netForm
    }

    static func buildEarlyBirdRemarks(form: String?, lines: [LessonLineRaw] = [], net: Int? = nil) -> String {
        let payNow = net.map { max(0, $0 - 100) }
        let payNowSuffix = payNow.map { "現在只需付$\($0)" } ?? ""
        let promo = payNowSuffix.isEmpty
            ? "7月19日前付款有$100早鳥優惠！"
            : "7月19日前付款有$100早鳥優惠！\(payNowSuffix)"
        let resolved = resolveEarlyBirdForm(studentForm: form, lines: lines, net: net)
        guard let prices = summerOldNewPrices(form: resolved) else {
            return promo
        }
        if prices.old == prices.new {
            return promo
        }
        return "原價$\(prices.old)四堂，新價是$\(prices.new)。\(promo)"
    }

    private static func messageMoneyHK(_ value: Double) -> String {
        let v = Int(ceil(abs(value)))
        return "HK$\(v)"
    }

    static func buildInvoiceMessage(
        transactionId: Int,
        studentName: String,
        chiName: String?,
        net: Int?,
        dueDate: String?,
        createdAt: String?,
        discount: String?,
        finalPrice: Double? = nil,
        minus: Double? = nil,
        remarks: String? = nil,
        lines: [LessonLineRaw],
        billingMonth: Int? = nil,
        messageHeading: String? = nil,
        messageRemarks: String? = nil,
        earlyBird: Bool = false,
        studentForm: String? = nil
    ) -> String {
        var parts: [String] = []
        let hasMinus = !earlyBird && (minus.map { abs($0) > 0.0001 } ?? false)

        parts.append("【Ark Education 學費發票】")
        let heading = messageHeading?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !heading.isEmpty {
            parts.append(heading)
        } else if earlyBird {
            parts.append("暑期班學費")
        } else if let billingMonth, (1 ... 12).contains(billingMonth) {
            parts.append("\(billingMonth)月份學費")
        }
        if let net {
            if earlyBird {
                let alreadyApplied = abs((minus ?? 0) - EarlyBirdDiscount.amount) < 0.01
                if alreadyApplied {
                    let list = finalPrice.map { Int(ceil($0)) } ?? (net + Int(EarlyBirdDiscount.amount))
                    parts.append("金額 Amount: HK$\(list)(19/7 前付款只需$\(net))")
                } else {
                    let discounted = max(0, net - Int(EarlyBirdDiscount.amount))
                    parts.append("金額 Amount: HK$\(net)(19/7 前付款只需$\(discounted))")
                }
            } else {
                let amountLabel = hasMinus ? "應付 Total" : "金額 Amount"
                parts.append("\(amountLabel): HK$\(net)")
            }
        }
        parts.append("Invoice #: \(transactionId)")
        if let chiName, !chiName.isEmpty {
            parts.append("學生: \(studentName) (\(chiName))")
        } else {
            parts.append("學生 Student: \(studentName)")
        }
        if let discount, !discount.isEmpty, discount != "0%" {
            parts.append("折扣 Discount: \(discount)")
        }
        if let dueDate, !dueDate.isEmpty {
            parts.append("到期 Due: \(dueDate)")
        } else if let createdAt, !createdAt.isEmpty {
            parts.append("發票日期 Invoice date: \(createdAt)")
        }
        if !lines.isEmpty {
            parts.append("")
            parts.append("課堂 Classes:")
            for line in lines.prefix(12) {
                let cls = line.classCode ?? "—"
                let dt = line.lessonDate ?? ""
                let s = line.startTime ?? ""
                let e = line.endTime ?? ""
                let time = (s.isEmpty && e.isEmpty) ? "" : (e.isEmpty ? s : "\(s)-\(e)")
                let price = line.price.map { String(format: "%.0f", $0) } ?? ""
                parts.append("• \(cls) \(dt) \(time)\(price.isEmpty ? "" : " HK$\(price)")")
            }
            if lines.count > 12 {
                parts.append("… +\(lines.count - 12) more lesson(s)")
            }
        }

        let extraRemarks: String
        if earlyBird {
            let alreadyApplied = abs((minus ?? 0) - EarlyBirdDiscount.amount) < 0.01
            let listNet: Int? = {
                if alreadyApplied {
                    return finalPrice.map { Int(ceil($0)) } ?? net.map { $0 + Int(EarlyBirdDiscount.amount) }
                }
                return net
            }()
            extraRemarks = buildEarlyBirdRemarks(form: studentForm, lines: lines, net: listNet)
        } else {
            extraRemarks = messageRemarks?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        if !extraRemarks.isEmpty {
            parts.append("")
            parts.append(extraRemarks)
        }

        if hasMinus, let minus {
            if let finalPrice {
                parts.append("原價 Original: \(messageMoneyHK(finalPrice))")
            }
            let label = minus < 0 ? "Plus" : "Minus"
            let amount = messageMoneyHK(minus < 0 ? -minus : minus)
            let remarkText = remarks?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if remarkText.isEmpty {
                parts.append("\(label): \(amount)")
            } else {
                parts.append("\(remarkText) \(label): \(amount)")
            }
        }

        parts.append("")
        parts.append("請查收發票，謝謝。")
        parts.append("如需 PDF 電子發票，請直接回覆本訊息索取（例如：要PDF、發票）。")
        parts.append("如有疑問請致電 9223-4233。")
        return parts.joined(separator: "\n")
    }

}
