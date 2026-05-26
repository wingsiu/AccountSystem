import Fluent
import SQLKit
import Vapor

struct StudentsController {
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
        let db = try sqlDB(for: req)
        let filter = req.query[String.self, at: "filter"] ?? "all" // all | missing | has | billing_queue
        let search = req.query[String.self, at: "search"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let anchorDate = req.query[String.self, at: "anchor_date"]

        var whereClause = "WHERE us.status = 1"
        switch filter {
        case "missing":
            whereClause += " AND (us.whatsapp IS NULL OR TRIM(us.whatsapp) = '')"
        case "has":
            whereClause += " AND us.whatsapp IS NOT NULL AND TRIM(us.whatsapp) <> ''"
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
        let db = try sqlDB(for: req)
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid student id")
        }
        let body = try req.content.decode(UpdateStudentRequest.self)
        try await applyUpdate(db: db, id: id, whatsapp: body.whatsapp, whatsappName: body.whatsappName)
        return try await fetchStudent(db: db, id: id)
    }

    func batchUpdate(req: Request) async throws -> BatchUpdateResponse {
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
