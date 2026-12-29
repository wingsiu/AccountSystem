import Fluent
import SQLKit
import Vapor

struct StudentsController {
    private static let hkTimeZone = TimeZone(identifier: "Asia/Hong_Kong")!

    // MARK: - Response types

    struct StudentRow: Content {
        var id: Int
        var studentName: String
        var chiName: String?
        var schoolCode: String?
        var form: String?
        var telS: String?
        var telP: String?
        var whatsapp: String?
        var whatsappName: String?
        var whatsappUpdatedAt: String?
        var status: Int?
        enum CodingKeys: String, CodingKey {
            case id
            case studentName = "student_name"
            case chiName = "chi_name"
            case schoolCode = "school_code"
            case form
            case telS = "tel_s"
            case telP = "tel_p"
            case whatsapp
            case whatsappName = "whatsapp_name"
            case whatsappUpdatedAt = "whatsapp_updated_at"
            case status
        }
    }

    struct StudentListResponse: Content {
        var students: [StudentRow]
        var summary: ListSummary
        enum CodingKeys: String, CodingKey {
            case students
            case summary
        }
    }

    struct ListSummary: Content {
        var total: Int
        var missingWhatsapp: Int
        var withWhatsapp: Int
        enum CodingKeys: String, CodingKey {
            case total
            case missingWhatsapp = "missing_whatsapp"
            case withWhatsapp = "with_whatsapp"
        }
    }

    struct UpdateStudentRequest: Content {
        var whatsapp: String?
        var whatsappName: String?
        enum CodingKeys: String, CodingKey {
            case whatsapp
            case whatsappName = "whatsapp_name"
        }
    }

    struct BatchStudentUpdate: Content {
        var id: Int
        var whatsapp: String?
        var whatsappName: String?
        enum CodingKeys: String, CodingKey {
            case id
            case whatsapp
            case whatsappName = "whatsapp_name"
        }
    }

    struct BatchUpdateRequest: Content {
        var students: [BatchStudentUpdate]
    }

    struct BatchUpdateResponse: Content {
        var updated: Int
        var students: [StudentRow]
    }

    struct CreateStudentRequest: Content {
        var studentName: String
        var chiName: String?
        var schoolCode: String?
        var form: String?
        var telS: String?
        var telP: String?
        var sex: String
        var dob: String?
        var whatsapp: String?
        var whatsappName: String?
        enum CodingKeys: String, CodingKey {
            case studentName = "student_name"
            case chiName = "chi_name"
            case schoolCode = "school_code"
            case form
            case telS = "tel_s"
            case telP = "tel_p"
            case sex
            case dob
            case whatsapp
            case whatsappName = "whatsapp_name"
        }
    }

    struct PhonePreviewRequest: Content {
        var source: String // "tel_p" | "tel_s"
        enum CodingKeys: String, CodingKey {
            case source
        }
    }

    struct PhonePreviewResponse: Content {
        var source: String
        var raw: String?
        var normalized: String?
        var waLink: String?
        enum CodingKeys: String, CodingKey {
            case source
            case raw
            case normalized
            case waLink = "wa_link"
        }
    }

    struct SchoolItem: Content {
        var schoolCode: String
        var schoolName: String?
        enum CodingKeys: String, CodingKey {
            case schoolCode = "school_code"
            case schoolName = "school_name"
        }
    }

    struct SchoolListResponse: Content {
        var schools: [SchoolItem]
    }

    private struct StudentRaw: Decodable {
        var id: Int
        var studentName: String
        var chiName: String?
        var schoolCode: String?
        var form: String?
        var telS: String?
        var telP: String?
        var whatsapp: String?
        var whatsappName: String?
        var whatsappUpdatedAt: String?
        var status: Int?
        enum CodingKeys: String, CodingKey {
            case id
            case studentName = "student_name"
            case chiName = "chi_name"
            case schoolCode = "school_code"
            case form
            case telS = "tel_s"
            case telP = "tel_p"
            case whatsapp
            case whatsappName = "whatsapp_name"
            case whatsappUpdatedAt = "whatsapp_updated_at"
            case status
        }
    }

    // MARK: - Routes

    func list(req: Request) async throws -> StudentListResponse {
        try await DatabaseConnectionRetry.run {
            try await self.listStudents(req: req)
        }
    }

    private func listStudents(req: Request) async throws -> StudentListResponse {
        let db = try sqlDB(for: req)
        let filter = req.query[String.self, at: "filter"] ?? "all" // all | missing | has | billing_queue | unpaid_invoice
        let search = req.query[String.self, at: "search"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let anchorDate = req.query[String.self, at: "anchor_date"]

        var whereClause = "WHERE us.status = 1"
        switch filter {
        case "missing":
            whereClause += " AND (us.whatsapp IS NULL OR TRIM(us.whatsapp) = '')"
        case "has":
            whereClause += " AND us.whatsapp IS NOT NULL AND TRIM(us.whatsapp) <> ''"
        case "unpaid_invoice":
            let invoiceYear = Self.resolveInvoiceYear(req: req)
            whereClause += """
                 AND (us.whatsapp IS NULL OR TRIM(us.whatsapp) = '')
                 AND us.id IN (
                  SELECT DISTINCT t.student_id
                  FROM transactions t
                  WHERE t.pay_status = 0
                    AND DATE(t.created_at) >= '\(invoiceYear)-01-01'
                    AND DATE(t.created_at) < '\(invoiceYear + 1)-01-01'
                )
                """
        case "billing_queue":
            if let anchorDate, !anchorDate.isEmpty {
                _ = try validateDateString(anchorDate)
                whereClause += """
                     AND us.id IN (
                      SELECT DISTINCT ls.student_id
                      FROM lesson_students ls
                      JOIN lessons l ON ls.lesson_id = l.id
                      WHERE DATE(l.date) = '\(anchorDate)'
                        AND ls.id NOT IN (SELECT lesson_stu_id FROM transaction_lesson)
                    )
                    """
            } else {
                whereClause += """
                     AND us.id IN (
                      SELECT DISTINCT ls.student_id
                      FROM lesson_students ls
                      WHERE ls.id NOT IN (SELECT lesson_stu_id FROM transaction_lesson)
                    )
                    """
            }
        default:
            break
        }

        if !search.isEmpty {
            let escaped = search.replacingOccurrences(of: "'", with: "''")
            whereClause += """
                 AND (
                  us.student_name LIKE '%\(escaped)%'
                  OR us.chi_name LIKE '%\(escaped)%'
                  OR CAST(us.id AS CHAR) LIKE '%\(escaped)%'
                  OR us.tel_p LIKE '%\(escaped)%'
                  OR us.tel_s LIKE '%\(escaped)%'
                  OR us.school_code LIKE '%\(escaped)%'
                )
                """
        }

        let sql = """
            SELECT
              us.id,
              us.student_name,
              us.chi_name,
              us.school_code,
              us.form,
              us.tel_s,
              us.tel_p,
              us.whatsapp,
              us.whatsapp_name,
              DATE_FORMAT(us.whatsapp_updated_at, '%Y-%m-%d %H:%i') AS whatsapp_updated_at,
              us.status
            FROM user_students us
            \(whereClause)
            ORDER BY us.student_name
            LIMIT 2000
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: StudentRaw.self)
        let students = rows.map { raw in
            StudentRow(
                id: raw.id,
                studentName: raw.studentName,
                chiName: raw.chiName,
                schoolCode: raw.schoolCode,
                form: raw.form,
                telS: raw.telS,
                telP: raw.telP,
                whatsapp: raw.whatsapp,
                whatsappName: raw.whatsappName,
                whatsappUpdatedAt: raw.whatsappUpdatedAt,
                status: raw.status
            )
        }

        let missing = students.filter { ($0.whatsapp ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        return StudentListResponse(
            students: students,
            summary: ListSummary(
                total: students.count,
                missingWhatsapp: missing,
                withWhatsapp: students.count - missing
            )
        )
    }

    func update(req: Request) async throws -> StudentRow {
        try await DatabaseConnectionRetry.run {
            try await self.updateStudent(req: req)
        }
    }

    private func updateStudent(req: Request) async throws -> StudentRow {
        let db = try sqlDB(for: req)
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid student id")
        }
        let body = try req.content.decode(UpdateStudentRequest.self)
        try await applyUpdate(db: db, id: id, whatsapp: body.whatsapp, whatsappName: body.whatsappName)
        return try await fetchStudent(db: db, id: id)
    }

    func batchUpdate(req: Request) async throws -> BatchUpdateResponse {
        try await DatabaseConnectionRetry.run {
            try await self.batchUpdateStudents(req: req)
        }
    }

    private func batchUpdateStudents(req: Request) async throws -> BatchUpdateResponse {
        let db = try sqlDB(for: req)
        let body = try req.content.decode(BatchUpdateRequest.self)
        guard !body.students.isEmpty else {
            throw Abort(.badRequest, reason: "students array is required")
        }
        guard body.students.count <= 500 else {
            throw Abort(.badRequest, reason: "Maximum 500 students per batch save")
        }

        var updatedIds: [Int] = []
        for item in body.students {
            try await applyUpdate(db: db, id: item.id, whatsapp: item.whatsapp, whatsappName: item.whatsappName)
            updatedIds.append(item.id)
        }

        let idList = updatedIds.map(String.init).joined(separator: ",")
        let fetch = """
            SELECT
              us.id, us.student_name, us.chi_name, us.school_code, us.form,
              us.tel_s, us.tel_p, us.whatsapp, us.whatsapp_name,
              DATE_FORMAT(us.whatsapp_updated_at, '%Y-%m-%d %H:%i') AS whatsapp_updated_at,
              us.status
            FROM user_students us
            WHERE us.id IN (\(idList))
            ORDER BY us.student_name
            """
        let rows = try await db.raw(SQLQueryString(fetch)).all(decoding: StudentRaw.self)
        let students = rows.map { raw in
            StudentRow(
                id: raw.id,
                studentName: raw.studentName,
                chiName: raw.chiName,
                schoolCode: raw.schoolCode,
                form: raw.form,
                telS: raw.telS,
                telP: raw.telP,
                whatsapp: raw.whatsapp,
                whatsappName: raw.whatsappName,
                whatsappUpdatedAt: raw.whatsappUpdatedAt,
                status: raw.status
            )
        }
        return BatchUpdateResponse(updated: students.count, students: students)
    }

    func create(req: Request) async throws -> StudentRow {
        try await DatabaseConnectionRetry.run {
            try await self.createStudent(req: req)
        }
    }

    private func createStudent(req: Request) async throws -> StudentRow {
        let db = try sqlDB(for: req)
        let body = try req.content.decode(CreateStudentRequest.self)

        let name = body.studentName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw Abort(.badRequest, reason: "student_name is required")
        }

        let sex = body.sex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard sex == "M" || sex == "F" else {
            throw Abort(.badRequest, reason: "sex must be 'M' or 'F'")
        }

        let chiName = body.chiName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let schoolCode = body.schoolCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let form = body.form?.trimmingCharacters(in: .whitespacesAndNewlines)
        let telS = body.telS?.trimmingCharacters(in: .whitespacesAndNewlines)
        let telP = body.telP?.trimmingCharacters(in: .whitespacesAndNewlines)
        let dob = body.dob?.trimmingCharacters(in: .whitespacesAndNewlines)
        var wa = body.whatsapp?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let normalized = Self.normalizeHKPhone(wa) {
            wa = normalized
        }
        let waNameBody = body.whatsappName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let waName: String?
        if let waNameBody, !waNameBody.isEmpty {
            waName = waNameBody
        } else if let wa, !wa.isEmpty {
            waName = name
        } else {
            waName = nil
        }

        let escName = name.replacingOccurrences(of: "'", with: "''")
        let escNameParts: [(String, String)] = [
            ("student_name", "'\(escName)'"),
            ("sex", "'\(sex)'"),
            ("status", "1"),
            ("chi_name", Self.sqlValue(chiName)),
            ("school_code", Self.sqlValue(schoolCode)),
            ("form", Self.sqlValue(form)),
            ("tel_s", Self.sqlValue(telS)),
            ("tel_p", Self.sqlValue(telP)),
            ("dob", Self.sqlValue(dob)),
            ("whatsapp", Self.sqlValue(wa)),
            ("whatsapp_name", Self.sqlValue(waName)),
        ]

        let columns = escNameParts.map(\.0).joined(separator: ", ")
        let values = escNameParts.map(\.1).joined(separator: ", ")

        let insertSQL = """
            INSERT INTO user_students (\(columns))
            VALUES (\(values))
            """
        try await db.raw(SQLQueryString(insertSQL)).run()

        struct InsertIdRow: Decodable { var id: Int }
        let idRows = try await db.raw(SQLQueryString("SELECT LAST_INSERT_ID() AS id")).all(decoding: InsertIdRow.self)
        guard let newId = idRows.first?.id else {
            throw Abort(.internalServerError, reason: "Failed to obtain new student id")
        }

        return try await fetchStudent(db: db, id: newId)
    }

    private static func sqlValue(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "NULL" }
        let escaped = s.replacingOccurrences(of: "'", with: "''")
        return "'\(escaped)'"
    }

    func schools(req: Request) async throws -> SchoolListResponse {
        let db = try sqlDB(for: req)
        let search = req.query[String.self, at: "search"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let searchSQL: String
        if !search.isEmpty {
            let escaped = search.replacingOccurrences(of: "'", with: "''")
            searchSQL = "WHERE src.school_code LIKE '%\(escaped)%' OR src.school_name LIKE '%\(escaped)%'"
        } else {
            searchSQL = ""
        }

        // Merge canonical schools table with codes seen on students.
        let sql = """
            SELECT src.school_code, src.school_name
            FROM (
              SELECT sl.school_code, sl.school_name
              FROM schools sl
              WHERE sl.school_code IS NOT NULL AND sl.school_code <> ''
              UNION
              SELECT us.school_code, sch.school_name
              FROM user_students us
              LEFT JOIN schools sch ON us.school_code = sch.school_code
              WHERE us.school_code IS NOT NULL AND us.school_code <> ''
            ) src
            \(searchSQL)
            ORDER BY src.school_code
            LIMIT 200
            """

        struct SchoolRaw: Decodable {
            var schoolCode: String
            var schoolName: String?
            enum CodingKeys: String, CodingKey {
                case schoolCode = "school_code"
                case schoolName = "school_name"
            }
        }

        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: SchoolRaw.self)
        let items = rows.map { SchoolItem(schoolCode: $0.schoolCode, schoolName: $0.schoolName) }
        return SchoolListResponse(schools: items)
    }

    func previewPhone(req: Request) async throws -> PhonePreviewResponse {
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid student id")
        }
        let db = try sqlDB(for: req)
        let body = try req.content.decode(PhonePreviewRequest.self)
        let source = body.source.lowercased()
        guard source == "tel_p" || source == "tel_s" else {
            throw Abort(.badRequest, reason: "source must be tel_p or tel_s")
        }

        let col = source == "tel_p" ? "tel_p" : "tel_s"
        let sql = "SELECT \(col) AS phone FROM user_students WHERE id = \(id) LIMIT 1"
        struct PhoneOnly: Decodable { var phone: String? }
        guard let row = try await db.raw(SQLQueryString(sql)).all(decoding: PhoneOnly.self).first else {
            throw Abort(.notFound, reason: "Student not found")
        }

        let raw = row.phone?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = Self.normalizeHKPhone(raw)
        let waLink = normalized.map { "https://wa.me/\($0)" }

        return PhonePreviewResponse(
            source: source,
            raw: raw,
            normalized: normalized,
            waLink: waLink
        )
    }

    private func applyUpdate(db: SQLDatabase, id: Int, whatsapp: String?, whatsappName: String?) async throws {
        let wa = whatsapp?.trimmingCharacters(in: .whitespacesAndNewlines)
        let waName = whatsappName?.trimmingCharacters(in: .whitespacesAndNewlines)

        let waSql: String
        if let wa, !wa.isEmpty {
            let escaped = wa.replacingOccurrences(of: "'", with: "''")
            waSql = "'\(escaped)'"
        } else {
            waSql = "NULL"
        }

        let waNameSql: String
        if let waName, !waName.isEmpty {
            let escaped = waName.replacingOccurrences(of: "'", with: "''")
            waNameSql = "'\(escaped)'"
        } else {
            waNameSql = "NULL"
        }

        let sql = """
            UPDATE user_students
            SET whatsapp = \(waSql),
                whatsapp_name = \(waNameSql),
                whatsapp_updated_at = NOW()
            WHERE id = \(id)
            """
        try await db.raw(SQLQueryString(sql)).run()
    }

    private func fetchStudent(db: SQLDatabase, id: Int) async throws -> StudentRow {
        let fetch = """
            SELECT
              us.id, us.student_name, us.chi_name, us.school_code, us.form,
              us.tel_s, us.tel_p, us.whatsapp, us.whatsapp_name,
              DATE_FORMAT(us.whatsapp_updated_at, '%Y-%m-%d %H:%i') AS whatsapp_updated_at,
              us.status
            FROM user_students us WHERE us.id = \(id) LIMIT 1
            """
        guard let raw = try await db.raw(SQLQueryString(fetch)).all(decoding: StudentRaw.self).first else {
            throw Abort(.notFound, reason: "Student not found")
        }
        return StudentRow(
            id: raw.id,
            studentName: raw.studentName,
            chiName: raw.chiName,
            schoolCode: raw.schoolCode,
            form: raw.form,
            telS: raw.telS,
            telP: raw.telP,
            whatsapp: raw.whatsapp,
            whatsappName: raw.whatsappName,
            whatsappUpdatedAt: raw.whatsappUpdatedAt,
            status: raw.status
        )
    }

    private static func hkCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = hkTimeZone
        return cal
    }

    static func currentHKYear() -> Int {
        hkCalendar().component(.year, from: Date())
    }

    static func resolveInvoiceYear(req: Request) -> Int {
        if let year = req.query[Int.self, at: "invoice_year"], year >= 2000, year <= 2100 {
            return year
        }
        return currentHKYear()
    }

    private func validateDateString(_ value: String) throws -> String {
        let pattern = #"^\d{4}-\d{2}-\d{2}$"#
        guard value.range(of: pattern, options: .regularExpression) != nil else {
            throw Abort(.badRequest, reason: "anchor_date must be YYYY-MM-DD")
        }
        return value
    }

    // MARK: - Helpers

    private func sqlDB(for req: Request) throws -> SQLDatabase {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "Database does not support SQL")
        }
        return db
    }

    /// HK-style: digits only; 8-digit mobile → prefix 852; already 852… kept.
    static func normalizeHKPhone(_ input: String?) -> String? {
        guard var s = input?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        s = s.replacingOccurrences(of: " ", with: "")
        s = s.replacingOccurrences(of: "-", with: "")
        if s.hasPrefix("+") { s = String(s.dropFirst()) }
        let digits = s.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        if digits.count == 8, digits.first == "5" || digits.first == "6" || digits.first == "9" {
            return "852" + digits
        }
        if digits.hasPrefix("852") { return digits }
        return digits
    }
}
