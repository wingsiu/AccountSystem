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
        enum CodingKeys: String, CodingKey {
            case studentId = "student_id"
            case transactionId = "transaction_id"
            case lessonCount = "lesson_count"
            case net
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

    private struct LessonRow: Decodable {
        var lessonStuId: Int
        var studentId: Int
        var studentName: String
        var chiName: String?
        var telS: String?
        var telP: String?
        var classCode: String
        var teacher: String?
        var lessonDate: String
        var startTime: String?
        var endTime: String?
        var room: String?
        var price: Double
        var subjectCode: String?
        var onAnchorDate: Bool?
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
    }

    private struct DiscountRow: Decodable {
        var subjectCount: Int?
        var des: String?
        var discount: Double?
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
        let students = try await buildPreviewStudents(from: rows, anchorDate: anchorDate, db: db)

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
        var created: [ConfirmCreatedInvoice] = []

        for item in body.items {
            guard !item.lessonStuIds.isEmpty else { continue }

            let txId = try await createInvoice(
                db: db,
                studentId: item.studentId,
                createdAt: createdAt,
                lessonStuIds: item.lessonStuIds
            )

            let totals = try await fetchTransactionTotals(transactionId: txId, db: db)
            let net = totals.net.map { Int(ceil($0)) }

            created.append(ConfirmCreatedInvoice(
                studentId: item.studentId,
                transactionId: txId,
                lessonCount: item.lessonStuIds.count,
                net: net
            ))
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
            WHERE DATE(l.date) = '\(anchorDate)'
              AND ls.id NOT IN (SELECT lesson_stu_id FROM transaction_lesson)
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
        let idList = studentIds.map(String.init).joined(separator: ",")
        let sql = """
            SELECT
              ls.id AS lesson_stu_id,
              ls.student_id,
              us.student_name,
              us.chi_name,
              us.tel_s,
              us.tel_p,
              c.class_code,
              ut.name AS teacher,
              DATE_FORMAT(l.date, '%Y-%m-%d') AS lesson_date,
              TIME_FORMAT(l.start_time, '%H:%i') AS start_time,
              TIME_FORMAT(l.end_time, '%H:%i') AS end_time,
              CAST(l.room_id AS CHAR) AS room,
              CAST(l.unit_price AS DECIMAL(10,2)) AS price,
              CAST(c.subject_code AS CHAR) AS subject_code,
              (DATE(l.date) = '\(anchorDate)') AS on_anchor_date
            FROM lesson_students ls
            JOIN lessons l ON ls.lesson_id = l.id
            JOIN classes c ON l.class_id = c.id
            LEFT JOIN user_teachers ut ON l.teacher_id = ut.id
            JOIN user_students us ON ls.student_id = us.id
            WHERE ls.student_id IN (\(idList))
              AND ls.id NOT IN (SELECT lesson_stu_id FROM transaction_lesson)
            ORDER BY us.student_name, l.date, l.start_time, c.class_code
            """
        return try await db.raw(SQLQueryString(sql)).all(decoding: LessonRow.self)
    }

    private func fetchDiscountTiers(db: SQLDatabase) async throws -> [DiscountTier] {
        let sql = """
            SELECT subject_count, des, CAST(discount AS DECIMAL(4,2)) AS discount
            FROM discounts
            ORDER BY subject_count
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: DiscountRow.self)
        return rows.compactMap { row in
            guard let count = row.subjectCount, let rate = row.discount else { return nil }
            return DiscountTier(subjectCount: count, des: row.des, discount: rate)
        }
    }

    private func buildPreviewStudents(
        from rows: [LessonRow],
        anchorDate: String,
        db: SQLDatabase
    ) async throws -> [PreviewStudent] {
        let grouped = Dictionary(grouping: rows, by: \.studentId)
        var result: [PreviewStudent] = []

        for studentId in grouped.keys.sorted() {
            guard let lessons = grouped[studentId], let first = lessons.first else { continue }

            let subjectCodes = Set(lessons.compactMap(\.subjectCode).filter { !$0.isEmpty })
            let subjectCount = subjectCodes.count
            let original = lessons.reduce(0.0) { $0 + $1.price }
            let discountInfo = try await discountForSubjectCount(subjectCount, db: db)
            let rate = discountInfo?.discount ?? 1.0
            let des = discountInfo?.des ?? "—"
            let final = Int(ceil(original * rate))

            let previewLessons = lessons.map { row in
                PreviewLesson(
                    lessonStuId: row.lessonStuId,
                    classCode: row.classCode,
                    teacher: row.teacher,
                    lessonDate: row.lessonDate,
                    startTime: row.startTime,
                    endTime: row.endTime,
                    room: row.room,
                    price: row.price,
                    subjectCode: row.subjectCode,
                    onAnchorDate: row.onAnchorDate ?? (row.lessonDate == anchorDate)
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

    private func discountForSubjectCount(_ subjectCount: Int, db: SQLDatabase) async throws -> DiscountRow? {
        guard subjectCount > 0 else { return nil }
        let sql = """
            SELECT des, CAST(discount AS DECIMAL(4,2)) AS discount
            FROM discounts
            WHERE subject_count = \(subjectCount)
            LIMIT 1
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: DiscountRow.self)
        return rows.first
    }

    private func createInvoice(
        db: SQLDatabase,
        studentId: Int,
        createdAt: String,
        lessonStuIds: [Int]
    ) async throws -> Int {
        let insertTx = """
            INSERT INTO transactions (created_at, student_id)
            VALUES ('\(createdAt)', \(studentId))
            """
        try await db.raw(SQLQueryString(insertTx)).run()

        let idRows = try await db.raw(SQLQueryString("SELECT LAST_INSERT_ID() AS id")).all(decoding: InsertIdRow.self)
        guard let txId = idRows.first?.id else {
            throw Abort(.internalServerError, reason: "Failed to obtain new transaction id")
        }

        let validated = try await validateLessonStuIds(
            lessonStuIds: lessonStuIds,
            studentId: studentId,
            db: db
        )
        guard !validated.isEmpty else {
            throw Abort(.badRequest, reason: "No valid unbilled lessons for student \(studentId)")
        }

        let values = validated.map { "(\(txId),\($0))" }.joined(separator: ",")
        let insertLinks = """
            INSERT INTO transaction_lesson (transaction_id, lesson_stu_id)
            VALUES \(values)
            ON DUPLICATE KEY UPDATE transaction_id = VALUES(transaction_id)
            """
        try await db.raw(SQLQueryString(insertLinks)).run()

        try await applyTotals(transactionId: txId, db: db)
        return txId
    }

    private func validateLessonStuIds(
        lessonStuIds: [Int],
        studentId: Int,
        db: SQLDatabase
    ) async throws -> [Int] {
        guard !lessonStuIds.isEmpty else { return [] }
        let idList = lessonStuIds.map(String.init).joined(separator: ",")
        let sql = """
            SELECT ls.id AS lesson_stu_id
            FROM lesson_students ls
            WHERE ls.id IN (\(idList))
              AND ls.student_id = \(studentId)
              AND ls.id NOT IN (SELECT lesson_stu_id FROM transaction_lesson)
            """
        struct IdOnly: Decodable {
            var lessonStuId: Int
            enum CodingKeys: String, CodingKey {
                case lessonStuId = "lesson_stu_id"
            }
        }
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: IdOnly.self)
        return rows.map(\.lessonStuId)
    }

    private func fetchTransactionTotals(transactionId: Int, db: SQLDatabase) async throws -> TotalRow {
        let sql = "SELECT * FROM view_transaction_total WHERE transaction_id = \(transactionId) LIMIT 1"
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: TotalRow.self)
        return rows.first ?? TotalRow(originalPrice: 0, discount: "0%", finalPrice: 0, net: 0)
    }

    private func applyTotals(transactionId: Int, db: SQLDatabase) async throws {
        let row = try await fetchTransactionTotals(transactionId: transactionId, db: db)
        let original = row.originalPrice ?? 0
        let discount = row.discount ?? "0%"
        let final = Int(ceil(row.finalPrice ?? 0))
        let net = Int(ceil(row.net ?? 0))
        let escapedDiscount = discount.replacingOccurrences(of: "'", with: "''")
        let sql = """
            UPDATE transactions
            SET original_price = \(original),
                discount = '\(escapedDiscount)',
                final_price = \(final),
                net = \(net)
            WHERE id = \(transactionId)
            """
        try await db.raw(SQLQueryString(sql)).run()
    }
}
