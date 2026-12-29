import Fluent
import Foundation
import SQLKit
import Vapor

struct BillingController {
    private static let hkTimeZone = TimeZone(identifier: "Asia/Hong_Kong")!

    // MARK: - Response types

    struct PreviewLesson: Content {
        var lessonStuId: Int
        var classCode: String
        var teacher: String?
        var lessonDate: String
        var startTime: String?
        var endTime: String?
        var room: String?
        var price: Double
        var subjectCode: String?
        var onAnchorDate: Bool
        enum CodingKeys: String, CodingKey {
            case lessonStuId = "lesson_stu_id"
            case classCode = "class_code"
            case teacher
            case lessonDate = "lesson_date"
            case startTime = "start_time"
            case endTime = "end_time"
            case room
            case price
            case subjectCode = "subject_code"
            case onAnchorDate = "on_anchor_date"
        }
    }

    struct DiscountTier: Content {
        var subjectCount: Int
        var des: String?
        var discount: Double
        enum CodingKeys: String, CodingKey {
            case subjectCount = "subject_count"
            case des
            case discount
        }
    }

    struct PreviewStudent: Content {
        var studentId: Int
        var studentName: String
        var chiName: String?
        var telS: String?
        var telP: String?
        var lessons: [PreviewLesson]
        var subjectCount: Int
        var originalPrice: Double
        var discount: String
        var discountRate: Double
        var finalPrice: Int
        var net: Int
        enum CodingKeys: String, CodingKey {
            case studentId = "student_id"
            case studentName = "student_name"
            case chiName = "chi_name"
            case telS = "tel_s"
            case telP = "tel_p"
            case lessons
            case subjectCount = "subject_count"
            case originalPrice = "original_price"
            case discount
            case discountRate = "discount_rate"
            case finalPrice = "final_price"
            case net
        }
    }

    struct PreviewSummary: Content {
        var studentCount: Int
        var lessonCount: Int
        var totalNet: Int
        enum CodingKeys: String, CodingKey {
            case studentCount = "student_count"
            case lessonCount = "lesson_count"
            case totalNet = "total_net"
        }
    }

    struct PreviewResponse: Content {
        var billingDate: String
        var timezone: String
        var mode: String
        var includesAllUnbilled: Bool
        var students: [PreviewStudent]
        var summary: PreviewSummary
        var discountTiers: [DiscountTier]
        enum CodingKeys: String, CodingKey {
            case billingDate = "billing_date"
            case timezone
            case mode
            case includesAllUnbilled = "includes_all_unbilled"
            case students
            case summary
            case discountTiers = "discount_tiers"
        }
    }

    struct ConfirmStudentItem: Content {
        var studentId: Int
        var lessonStuIds: [Int]
        enum CodingKeys: String, CodingKey {
            case studentId = "student_id"
            case lessonStuIds = "lesson_stu_ids"
        }
    }

    struct ConfirmRequest: Content {
        var date: String
        var items: [ConfirmStudentItem]
    }

    struct ConfirmCreatedInvoice: Content {
        var studentId: Int
        var transactionId: Int
        var lessonCount: Int
        var net: Int?
        var invoiceSentAt: String?
        enum CodingKeys: String, CodingKey {
            case studentId = "student_id"
            case transactionId = "transaction_id"
            case lessonCount = "lesson_count"
            case net
            case invoiceSentAt = "invoice_sent_at"
        }
    }

    struct ConfirmResponse: Content {
        var billingDate: String
        var created: [ConfirmCreatedInvoice]
        var message: String
        enum CodingKeys: String, CodingKey {
            case billingDate = "billing_date"
            case created
            case message
        }
    }

    // MARK: - Raw rows

    /// All fields as strings — MySQLNIO on this NAS desyncs on mixed DECIMAL/FLOAT/BOOL decode.
    private struct LessonStringRow: Decodable {
        var lessonStuId: String?
        var studentId: String?
        var studentName: String?
        var chiName: String?
        var telS: String?
        var telP: String?
        var classCode: String?
        var teacher: String?
        var lessonDate: String?
        var startTime: String?
        var endTime: String?
        var room: String?
        var price: String?
        var subjectCode: String?
        var onAnchorDate: String?
        enum CodingKeys: String, CodingKey {
            case lessonStuId = "lesson_stu_id"
            case studentId = "student_id"
            case studentName = "student_name"
            case chiName = "chi_name"
            case telS = "tel_s"
            case telP = "tel_p"
            case classCode = "class_code"
            case teacher
            case lessonDate = "lesson_date"
            case startTime = "start_time"
            case endTime = "end_time"
            case room
            case price
            case subjectCode = "subject_code"
            case onAnchorDate = "on_anchor_date"
        }

        func toLessonRow() -> LessonRow? {
            guard let lessonStuId = Int(lessonStuId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""),
                  let studentId = Int(studentId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            else { return nil }
            let priceText = (price ?? "0")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
            let priceValue = Double(priceText) ?? 0
            let anchor = (onAnchorDate ?? "0").trimmingCharacters(in: .whitespacesAndNewlines)
            return LessonRow(
                lessonStuId: lessonStuId,
                studentId: studentId,
                studentName: (studentName ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                chiName: chiName,
                telS: telS,
                telP: telP,
                classCode: classCode,
                teacher: teacher,
                lessonDate: lessonDate,
                startTime: startTime,
                endTime: endTime,
                room: room,
                price: priceValue,
                subjectCode: subjectCode,
                onAnchorDate: (Int(anchor) ?? 0) != 0
            )
        }
    }

    private struct LessonRow {
        var lessonStuId: Int
        var studentId: Int
        var studentName: String
        var chiName: String?
        var telS: String?
        var telP: String?
        var classCode: String?
        var teacher: String?
        var lessonDate: String?
        var startTime: String?
        var endTime: String?
        var room: String?
        var price: Double
        var subjectCode: String?
        var onAnchorDate: Bool
    }

    private struct DiscountStringRow: Decodable {
        var subjectCount: String?
        var des: String?
        var discount: String?
        enum CodingKeys: String, CodingKey {
            case subjectCount = "subject_count"
            case des
            case discount
        }
    }

    private struct TotalRow: Decodable {
        var originalPrice: Double?
        var discount: String?
        var finalPrice: Double?
        var net: Double?
        enum CodingKeys: String, CodingKey {
            case originalPrice = "original_price"
            case discount
            case finalPrice = "final_price"
            case net
        }
    }

    private struct InsertIdRow: Decodable {
        var id: Int
    }

    // MARK: - Routes

    func preview(req: Request) async throws -> PreviewResponse {
        let db = try sqlDB(for: req)
        let anchorDate = try resolveBillingDate(req: req)
        let studentIds = try await studentIdsWithUnbilledOnAnchor(anchorDate: anchorDate, db: db)
        let rows = try await fetchAllUnbilledLessons(forStudentIds: studentIds, anchorDate: anchorDate, db: db)
        let tiers = try await fetchDiscountTiers(db: db)
        let students = buildPreviewStudents(from: rows, anchorDate: anchorDate, tiers: tiers)

        let lessonCount = students.reduce(0) { $0 + $1.lessons.count }
        let totalNet = students.reduce(0) { $0 + $1.net }

        return PreviewResponse(
            billingDate: anchorDate,
            timezone: "Asia/Hong_Kong",
            mode: "preview",
            includesAllUnbilled: true,
            students: students,
            summary: PreviewSummary(
                studentCount: students.count,
                lessonCount: lessonCount,
                totalNet: totalNet
            ),
            discountTiers: tiers
        )
    }

    func confirm(req: Request) async throws -> ConfirmResponse {
        let db = try sqlDB(for: req)
        let body = try req.content.decode(ConfirmRequest.self)
        let billingDate = try validateDateString(body.date)
        guard !body.items.isEmpty else {
            throw Abort(.badRequest, reason: "items must not be empty")
        }

        let createdAt = Self.hkTodayString()
        let validatedByStudent = try await validateAllLessonStuIds(items: body.items, db: db)
        var created: [ConfirmCreatedInvoice] = []
        var newTransactionIds: [Int] = []

        for item in body.items {
            guard let lessonIds = validatedByStudent[item.studentId], !lessonIds.isEmpty else { continue }

            let txId = try await createInvoice(
                db: db,
                studentId: item.studentId,
                createdAt: createdAt,
                lessonStuIds: lessonIds
            )
            newTransactionIds.append(txId)
            created.append(ConfirmCreatedInvoice(
                studentId: item.studentId,
                transactionId: txId,
                lessonCount: lessonIds.count,
                net: nil,
                invoiceSentAt: nil
            ))
        }

        if !newTransactionIds.isEmpty {
            try await batchApplyTotals(transactionIds: newTransactionIds, db: db)
            let totalsById = try await fetchTransactionTotalsMap(transactionIds: newTransactionIds, db: db)
            created = created.map { row in
                let net = totalsById[row.transactionId]?.net.map { Int(ceil($0)) }
                return ConfirmCreatedInvoice(
                    studentId: row.studentId,
                    transactionId: row.transactionId,
                    lessonCount: row.lessonCount,
                    net: net,
                    invoiceSentAt: row.invoiceSentAt
                )
            }
        }

        return ConfirmResponse(
            billingDate: billingDate,
            created: created,
            message: "Created \(created.count) invoice(s). Totals recalculated from view_transaction_total."
        )
    }

    // MARK: - Helpers

    private func sqlDB(for req: Request) throws -> SQLDatabase {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "Database does not support SQL")
        }
        return db
    }

    private func resolveBillingDate(req: Request) throws -> String {
        if let date = req.query[String.self, at: "date"] {
            return try validateDateString(date)
        }
        return Self.hkTomorrowString()
    }

    private func validateDateString(_ value: String) throws -> String {
        let pattern = #"^\d{4}-\d{2}-\d{2}$"#
        guard value.range(of: pattern, options: .regularExpression) != nil else {
            throw Abort(.badRequest, reason: "date must be YYYY-MM-DD")
        }
        return value
    }

    private static func hkCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = hkTimeZone
        return cal
    }

    static func hkTomorrowString() -> String {
        let cal = hkCalendar()
        guard let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) else {
            return ""
        }
        return formatDate(tomorrow)
    }

    static func hkTodayString() -> String {
        formatDate(Date())
    }

    private static func formatDate(_ date: Date) -> String {
        let cal = hkCalendar()
        let y = cal.component(.year, from: date)
        let m = cal.component(.month, from: date)
        let d = cal.component(.day, from: date)
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Students with at least one unbilled lesson on the anchor date (e.g. tomorrow).
    private func studentIdsWithUnbilledOnAnchor(anchorDate: String, db: SQLDatabase) async throws -> [Int] {
        let sql = """
            SELECT DISTINCT ls.student_id AS student_id
            FROM lesson_students ls
            JOIN lessons l ON ls.lesson_id = l.id
            LEFT JOIN transaction_lesson tl ON tl.lesson_stu_id = ls.id
            WHERE DATE(l.date) = '\(anchorDate)'
              AND tl.lesson_stu_id IS NULL
            ORDER BY ls.student_id
            """
        struct IdRow: Decodable {
            var studentId: Int
            enum CodingKeys: String, CodingKey { case studentId = "student_id" }
        }
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: IdRow.self)
        return rows.map(\.studentId)
    }

    /// All unbilled lessons for the given students (any date).
    private func fetchAllUnbilledLessons(
        forStudentIds studentIds: [Int],
        anchorDate: String,
        db: SQLDatabase
    ) async throws -> [LessonRow] {
        guard !studentIds.isEmpty else { return [] }
        // Chunk to keep result sets small and avoid MySQL protocol desync on huge batches.
        var all: [LessonRow] = []
        let chunkSize = 50
        var start = studentIds.startIndex
        while start < studentIds.endIndex {
            let end = studentIds.index(start, offsetBy: chunkSize, limitedBy: studentIds.endIndex) ?? studentIds.endIndex
            let chunk = Array(studentIds[start..<end])
            all.append(contentsOf: try await fetchUnbilledLessonChunk(studentIds: chunk, anchorDate: anchorDate, db: db))
            start = end
        }
        return all
    }

    private func fetchUnbilledLessonChunk(
        studentIds: [Int],
        anchorDate: String,
        db: SQLDatabase
    ) async throws -> [LessonRow] {
        let idList = studentIds.map(String.init).joined(separator: ",")
        // Force every column to CHAR so MySQLNIO never hits FLOAT/DECIMAL/BOOL wire types.
        let sql = """
            SELECT
              CAST(ls.id AS CHAR) AS lesson_stu_id,
              CAST(ls.student_id AS CHAR) AS student_id,
              CAST(IFNULL(us.student_name, '') AS CHAR) AS student_name,
              CAST(us.chi_name AS CHAR) AS chi_name,
              CAST(us.tel_s AS CHAR) AS tel_s,
              CAST(us.tel_p AS CHAR) AS tel_p,
              CAST(c.class_code AS CHAR) AS class_code,
              CAST(ut.name AS CHAR) AS teacher,
              DATE_FORMAT(l.date, '%Y-%m-%d') AS lesson_date,
              TIME_FORMAT(l.start_time, '%H:%i') AS start_time,
              TIME_FORMAT(l.end_time, '%H:%i') AS end_time,
              CAST(l.room_id AS CHAR) AS room,
              CAST(FORMAT(COALESCE(l.unit_price, 0), 2) AS CHAR) AS price,
              CAST(c.subject_code AS CHAR) AS subject_code,
              CAST(CASE WHEN DATE(l.date) = '\(anchorDate)' THEN 1 ELSE 0 END AS CHAR) AS on_anchor_date
            FROM lesson_students ls
            JOIN lessons l ON ls.lesson_id = l.id
            JOIN classes c ON l.class_id = c.id
            LEFT JOIN user_teachers ut ON l.teacher_id = ut.id
            JOIN user_students us ON ls.student_id = us.id
            LEFT JOIN transaction_lesson tl ON tl.lesson_stu_id = ls.id
            WHERE ls.student_id IN (\(idList))
              AND tl.lesson_stu_id IS NULL
            ORDER BY us.student_name, l.date, l.start_time, c.class_code
            """
        do {
            let raw = try await db.raw(SQLQueryString(sql)).all(decoding: LessonStringRow.self)
            return raw.compactMap { $0.toLessonRow() }
        } catch {
            throw Abort(
                .internalServerError,
                reason: "Billing lesson query failed for students [\(idList)]: \(error)"
            )
        }
    }

    private func fetchDiscountTiers(db: SQLDatabase) async throws -> [DiscountTier] {
        let sql = """
            SELECT
              CAST(subject_count AS CHAR) AS subject_count,
              CAST(des AS CHAR) AS des,
              CAST(FORMAT(discount, 4) AS CHAR) AS discount
            FROM discounts
            ORDER BY subject_count
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: DiscountStringRow.self)
        return rows.compactMap { row in
            guard let count = Int(row.subjectCount?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") else {
                return nil
            }
            let rateText = (row.discount ?? "1")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
            let rate = Double(rateText) ?? 1
            return DiscountTier(subjectCount: count, des: row.des, discount: rate)
        }
    }

    private func buildPreviewStudents(
        from rows: [LessonRow],
        anchorDate: String,
        tiers: [DiscountTier]
    ) -> [PreviewStudent] {
        let grouped = Dictionary(grouping: rows, by: \.studentId)
        var result: [PreviewStudent] = []

        for studentId in grouped.keys.sorted() {
            guard let lessons = grouped[studentId], let first = lessons.first else { continue }

            let subjectCodes = Set(lessons.compactMap(\.subjectCode).filter { !$0.isEmpty })
            let subjectCount = subjectCodes.count
            let original = lessons.reduce(0.0) { $0 + $1.price }
            let (des, rate) = lookupDiscount(subjectCount: subjectCount, tiers: tiers)
            let final = Int(ceil(original * rate))

            let previewLessons = lessons.map { row in
                PreviewLesson(
                    lessonStuId: row.lessonStuId,
                    classCode: row.classCode ?? "—",
                    teacher: row.teacher,
                    lessonDate: row.lessonDate ?? "",
                    startTime: row.startTime,
                    endTime: row.endTime,
                    room: row.room,
                    price: row.price,
                    subjectCode: row.subjectCode,
                    onAnchorDate: row.onAnchorDate || row.lessonDate == anchorDate
                )
            }

            result.append(PreviewStudent(
                studentId: studentId,
                studentName: first.studentName,
                chiName: first.chiName,
                telS: first.telS,
                telP: first.telP,
                lessons: previewLessons,
                subjectCount: subjectCount,
                originalPrice: original,
                discount: des,
                discountRate: rate,
                finalPrice: final,
                net: final
            ))
        }
        return result
    }

    private func lookupDiscount(subjectCount: Int, tiers: [DiscountTier]) -> (String, Double) {
        guard subjectCount > 0, !tiers.isEmpty else { return ("—", 1.0) }
        if let exact = tiers.first(where: { $0.subjectCount == subjectCount }) {
            return (exact.des ?? "—", exact.discount)
        }
        let below = tiers.filter { $0.subjectCount <= subjectCount }.sorted { $0.subjectCount > $1.subjectCount }
        if let t = below.first {
            return (t.des ?? "—", t.discount)
        }
        let first = tiers[0]
        return (first.des ?? "—", first.discount)
    }

    /// One query validates all lesson_stu_ids for the batch (avoids per-student round trips).
    private func validateAllLessonStuIds(
        items: [ConfirmStudentItem],
        db: SQLDatabase
    ) async throws -> [Int: [Int]] {
        let requested = Dictionary(uniqueKeysWithValues: items.map { ($0.studentId, Set($0.lessonStuIds)) })
        let allIds = items.flatMap(\.lessonStuIds)
        guard !allIds.isEmpty else { return [:] }

        let idList = allIds.map(String.init).joined(separator: ",")
        let sql = """
            SELECT ls.id AS lesson_stu_id, ls.student_id
            FROM lesson_students ls
            LEFT JOIN transaction_lesson tl ON tl.lesson_stu_id = ls.id
            WHERE ls.id IN (\(idList))
              AND tl.lesson_stu_id IS NULL
            """
        struct Row: Decodable {
            var lessonStuId: Int
            var studentId: Int
            enum CodingKeys: String, CodingKey {
                case lessonStuId = "lesson_stu_id"
                case studentId = "student_id"
            }
        }
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: Row.self)
        var byStudent: [Int: [Int]] = [:]
        for row in rows {
            guard let allowed = requested[row.studentId], allowed.contains(row.lessonStuId) else { continue }
            byStudent[row.studentId, default: []].append(row.lessonStuId)
        }
        return byStudent
    }

    private func createInvoice(
        db: SQLDatabase,
        studentId: Int,
        createdAt: String,
        lessonStuIds: [Int]
    ) async throws -> Int {
        let insertTx = """
            INSERT INTO transactions (created_at, student_id, invoice_sent_at)
            VALUES ('\(createdAt)', \(studentId), NULL)
            """
        try await db.raw(SQLQueryString(insertTx)).run()

        let idRows = try await db.raw(SQLQueryString("SELECT LAST_INSERT_ID() AS id")).all(decoding: InsertIdRow.self)
        guard let txId = idRows.first?.id else {
            throw Abort(.internalServerError, reason: "Failed to obtain new transaction id")
        }

        guard !lessonStuIds.isEmpty else {
            throw Abort(.badRequest, reason: "No valid unbilled lessons for student \(studentId)")
        }

        let values = lessonStuIds.map { "(\(txId),\($0))" }.joined(separator: ",")
        let insertLinks = """
            INSERT INTO transaction_lesson (transaction_id, lesson_stu_id)
            VALUES \(values)
            ON DUPLICATE KEY UPDATE transaction_id = VALUES(transaction_id)
            """
        try await db.raw(SQLQueryString(insertLinks)).run()
        return txId
    }

    private struct TotalMapRow: Decodable {
        var transactionId: Int
        var originalPrice: Double?
        var discount: String?
        var finalPrice: Double?
        var net: Double?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case originalPrice = "original_price"
            case discount
            case finalPrice = "final_price"
            case net
        }
    }

    private func fetchTransactionTotalsMap(
        transactionIds: [Int],
        db: SQLDatabase
    ) async throws -> [Int: TotalMapRow] {
        guard !transactionIds.isEmpty else { return [:] }
        let idList = transactionIds.map(String.init).joined(separator: ",")
        let sql = """
            SELECT transaction_id, original_price, discount, final_price, net
            FROM view_transaction_total
            WHERE transaction_id IN (\(idList))
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: TotalMapRow.self)
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.transactionId, $0) })
    }

    /// Single JOIN update for all new invoices (was 2 queries × N students).
    private func batchApplyTotals(transactionIds: [Int], db: SQLDatabase) async throws {
        guard !transactionIds.isEmpty else { return }
        let idList = transactionIds.map(String.init).joined(separator: ",")
        let sql = """
            UPDATE transactions t
            INNER JOIN view_transaction_total v ON v.transaction_id = t.id
            SET t.original_price = v.original_price,
                t.discount = v.discount,
                t.final_price = CEIL(v.final_price),
                t.net = CEIL(v.net),
                t.updated_at = NOW()
            WHERE t.id IN (\(idList))
            """
        try await db.raw(SQLQueryString(sql)).run()
    }
}
