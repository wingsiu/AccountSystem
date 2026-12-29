import Fluent
import SQLKit
import Vapor

struct ClassesController {
    private static var promotionLinkColumnsCache: Bool?
    private static let promotionLinkCacheLock = NSLock()

    // MARK: - Response types

    struct ClassRow: Content {
        var id: Int
        var classCode: String?
        var teacher: String?
        var subject: String?
        var form: String?
        var day: String?
        var startTime: String?
        var endTime: String?
        var unitPrice: Double?
        var price: Double?
        var status: Int?
        var noOfLesson: Int?
        var subjectCode: Int?
        var type: Int?
        var startDate: String?
        var endDate: String?
        var promotedToId: Int?
        var promotedToCode: String?
        var promotedFromId: Int?
        var promotedFromCode: String?
        enum CodingKeys: String, CodingKey {
            case id
            case classCode = "class_code"
            case teacher
            case subject
            case form
            case day
            case startTime = "start_time"
            case endTime = "end_time"
            case unitPrice = "unit_price"
            case price
            case status
            case noOfLesson = "no_of_lesson"
            case subjectCode = "subject_code"
            case type
            case startDate = "start_date"
            case endDate = "end_date"
            case promotedToId = "promoted_to_id"
            case promotedToCode = "promoted_to_code"
            case promotedFromId = "promoted_from_id"
            case promotedFromCode = "promoted_from_code"
        }
    }

    struct ClassListResponse: Content {
        var classes: [ClassRow]
    }

    struct CreateClassRequest: Content {
        var classCode: String?
        var teacherId: String
        var subjectCode: Int
        var form: String?
        var day: Int?
        var startTime: String
        var endTime: String
        var startDate: String
        var endDate: String
        var status: Int?
        var price: Int?
        var noOfLesson: Int?
        enum CodingKeys: String, CodingKey {
            case classCode = "class_code"
            case teacherId = "teacher_id"
            case subjectCode = "subject_code"
            case form
            case day
            case startTime = "start_time"
            case endTime = "end_time"
            case startDate = "start_date"
            case endDate = "end_date"
            case status
            case price
            case noOfLesson = "no_of_lesson"
        }
    }

    typealias UpdateClassRequest = CreateClassRequest

    struct PromoteClassResponse: Content {
        var newClass: ClassRow
        var sourceClassId: Int
        var sourceDeactivated: Bool
        var studentsCopied: Int
        enum CodingKeys: String, CodingKey {
            case newClass = "new_class"
            case sourceClassId = "source_class_id"
            case sourceDeactivated = "source_deactivated"
            case studentsCopied = "students_copied"
        }
    }

    struct ClassDetail: Content {
        var id: Int
        var classCode: String?
        var teacherId: String
        var teacher: String?
        var subjectCode: Int
        var subject: String?
        var form: String?
        var day: Int?
        var startTime: String?
        var endTime: String?
        var startDate: String?
        var endDate: String?
        var status: Int?
        var price: Int?
        var noOfLesson: Int?
        var unitPrice: Double?
        enum CodingKeys: String, CodingKey {
            case id
            case classCode = "class_code"
            case teacherId = "teacher_id"
            case teacher
            case subjectCode = "subject_code"
            case subject
            case form
            case day
            case startTime = "start_time"
            case endTime = "end_time"
            case startDate = "start_date"
            case endDate = "end_date"
            case status
            case price
            case noOfLesson = "no_of_lesson"
            case unitPrice = "unit_price"
        }
    }

    struct TeacherItem: Content {
        var teacherId: String
        var name: String
        enum CodingKeys: String, CodingKey {
            case teacherId = "teacher_id"
            case name
        }
    }

    struct TeacherListResponse: Content {
        var teachers: [TeacherItem]
    }

    struct SubjectItem: Content {
        var subjectCode: Int
        var shortName: String
        enum CodingKeys: String, CodingKey {
            case subjectCode = "subject_code"
            case shortName = "short_name"
        }
    }

    struct SubjectListResponse: Content {
        var subjects: [SubjectItem]
    }

    struct ClassStudentRow: Content {
        var studentId: Int
        var studentName: String
        var sex: String?
        var schoolCode: String?
        var schoolName: String?
        var form: String?
        var enrollDate: String?
        var status: Int?
        enum CodingKeys: String, CodingKey {
            case studentId = "student_id"
            case studentName = "student_name"
            case sex
            case schoolCode = "school_code"
            case schoolName = "school_name"
            case form
            case enrollDate = "enroll_date"
            case status
        }
    }

    struct ClassStudentListResponse: Content {
        var students: [ClassStudentRow]
        var activeCount: Int?
        enum CodingKeys: String, CodingKey {
            case students
            case activeCount = "active_count"
        }
    }

    struct UpdateClassStudentStatusRequest: Content {
        var status: Int
    }

    struct AddClassStudentsRequest: Content {
        var studentIds: [Int]
        var enrollDate: String?
        enum CodingKeys: String, CodingKey {
            case studentIds = "student_ids"
            case enrollDate = "enroll_date"
        }
    }

    struct AddClassStudentsResponse: Content {
        var added: Int
        var students: [ClassStudentRow]
    }

    struct LessonRow: Content {
        var id: Int
        var date: String
        var startTime: String?
        var endTime: String?
        var teacherId: String?
        var teacher: String?
        var roomId: String?
        var unitPrice: Int?
        var studentCount: Int?
        enum CodingKeys: String, CodingKey {
            case id
            case date
            case startTime = "start_time"
            case endTime = "end_time"
            case teacherId = "teacher_id"
            case teacher
            case roomId = "room_id"
            case unitPrice = "unit_price"
            case studentCount = "student_count"
        }
    }

    struct LessonListResponse: Content {
        var lessons: [LessonRow]
        var activeStudentCount: Int
        enum CodingKeys: String, CodingKey {
            case lessons
            case activeStudentCount = "active_student_count"
        }
    }

    struct LessonCreateItem: Content {
        var date: String
        var startTime: String
        var endTime: String
        var teacherId: String?
        var roomId: String?
        var enrolStudents: Bool?
        enum CodingKeys: String, CodingKey {
            case date
            case startTime = "start_time"
            case endTime = "end_time"
            case teacherId = "teacher_id"
            case roomId = "room_id"
            case enrolStudents = "enrol_students"
        }

        var shouldEnrolStudents: Bool {
            enrolStudents ?? true
        }
    }

    struct CreateLessonsRequest: Content {
        var lessons: [LessonCreateItem]
        var enrolActiveStudents: Bool?
        var studentIds: [Int]?
        enum CodingKeys: String, CodingKey {
            case lessons
            case enrolActiveStudents = "enrol_active_students"
            case studentIds = "student_ids"
        }

        var shouldEnrolActiveStudents: Bool {
            enrolActiveStudents ?? true
        }
    }

    struct EnrolLessonStudentsRequest: Content {
        var lessonIds: [Int]
        var studentIds: [Int]
        enum CodingKeys: String, CodingKey {
            case lessonIds = "lesson_ids"
            case studentIds = "student_ids"
        }
    }

    struct EnrolLessonStudentsResponse: Content {
        var enrolled: Int
        var lessonCount: Int
        var studentCount: Int
        enum CodingKeys: String, CodingKey {
            case enrolled
            case lessonCount = "lesson_count"
            case studentCount = "student_count"
        }
    }

    struct CreateLessonsResponse: Content {
        var created: Int
        var lessons: [LessonRow]
        var lessonEnrolments: Int
        enum CodingKeys: String, CodingKey {
            case created
            case lessons
            case lessonEnrolments = "lesson_enrolments"
        }
    }

    // MARK: - Handlers

    func list(req: Request) async throws -> ClassListResponse {
        try await DatabaseConnectionRetry.run {
            try await self.listClasses(req: req)
        }
    }

    func create(req: Request) async throws -> ClassRow {
        try await DatabaseConnectionRetry.run {
            try await self.createClass(req: req)
        }
    }

    func get(req: Request) async throws -> ClassDetail {
        try await DatabaseConnectionRetry.run {
            try await self.getClass(req: req)
        }
    }

    func update(req: Request) async throws -> ClassRow {
        try await DatabaseConnectionRetry.run {
            try await self.updateClass(req: req)
        }
    }

    func promote(req: Request) async throws -> PromoteClassResponse {
        try await DatabaseConnectionRetry.run {
            try await self.promoteClass(req: req)
        }
    }

    func listStudents(req: Request) async throws -> ClassStudentListResponse {
        try await DatabaseConnectionRetry.run {
            try await self.listClassStudents(req: req)
        }
    }

    func studentCandidates(req: Request) async throws -> ClassStudentListResponse {
        try await DatabaseConnectionRetry.run {
            try await self.listStudentCandidates(req: req)
        }
    }

    func addStudents(req: Request) async throws -> AddClassStudentsResponse {
        try await DatabaseConnectionRetry.run {
            try await self.addClassStudents(req: req)
        }
    }

    func updateStudentStatus(req: Request) async throws -> ClassStudentRow {
        try await DatabaseConnectionRetry.run {
            try await self.updateClassStudentStatus(req: req)
        }
    }

    func listLessons(req: Request) async throws -> LessonListResponse {
        try await DatabaseConnectionRetry.run {
            try await self.listClassLessons(req: req)
        }
    }

    func createLessons(req: Request) async throws -> CreateLessonsResponse {
        try await DatabaseConnectionRetry.run {
            try await self.createClassLessons(req: req)
        }
    }

    func enrolLessonStudents(req: Request) async throws -> EnrolLessonStudentsResponse {
        try await DatabaseConnectionRetry.run {
            try await self.enrolStudentsInClassLessons(req: req)
        }
    }

    func teachers(req: Request) async throws -> TeacherListResponse {
        let db = try sqlDB(for: req)
        let sql = """
            SELECT teacher_id, name
            FROM user_teachers
            ORDER BY teacher_id
            """
        struct TeacherRaw: Decodable {
            var teacherId: String
            var name: String
            enum CodingKeys: String, CodingKey {
                case teacherId = "teacher_id"
                case name
            }
        }
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: TeacherRaw.self)
        let items = rows.map { TeacherItem(teacherId: $0.teacherId, name: $0.name) }
        return TeacherListResponse(teachers: items)
    }

    func subjects(req: Request) async throws -> SubjectListResponse {
        let db = try sqlDB(for: req)
        let sql = """
            SELECT subject_code, short_name
            FROM subjects
            ORDER BY subject_code
            """
        struct SubjectRaw: Decodable {
            var subjectCode: Int
            var shortName: String
            enum CodingKeys: String, CodingKey {
                case subjectCode = "subject_code"
                case shortName = "short_name"
            }
        }
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: SubjectRaw.self)
        let items = rows.map { SubjectItem(subjectCode: $0.subjectCode, shortName: $0.shortName) }
        return SubjectListResponse(subjects: items)
    }

    // MARK: - Private

    private func listClasses(req: Request) async throws -> ClassListResponse {
        let db = try sqlDB(for: req)
        let statusFilter = req.query[String.self, at: "status"]?.lowercased() ?? "active"
        let promotionLinks = await hasPromotionLinkColumns(db: db)

        let whereSQL: String
        switch statusFilter {
        case "inactive":
            whereSQL = "WHERE vc.status = 0"
        case "all", "both":
            whereSQL = ""
        default:
            whereSQL = "WHERE vc.status = 1"
        }

        let promotionSelect = promotionLinks
            ? """
              c.promoted_to_id, c.promoted_from_id,
              pt.class_code AS promoted_to_code,
              pf.class_code AS promoted_from_code
              """
            : """
              NULL AS promoted_to_id, NULL AS promoted_from_id,
              NULL AS promoted_to_code, NULL AS promoted_from_code
              """
        let promotionJoin = promotionLinks
            ? """
            LEFT JOIN classes pt ON pt.id = c.promoted_to_id
            LEFT JOIN classes pf ON pf.id = c.promoted_from_id
            """
            : ""

        let sql = """
            SELECT
              vc.id, vc.class_code, vc.teacher, vc.subject, vc.form, vc.day,
              TRIM(vc.start_time) AS start_time, TRIM(vc.end_time) AS end_time,
              vc.unit_price, vc.price, vc.status, vc.no_of_lesson, vc.subject_code, vc.type,
              DATE_FORMAT(c.start_date, '%Y-%m-%d') AS start_date,
              DATE_FORMAT(c.end_date, '%Y-%m-%d') AS end_date,
              \(promotionSelect)
            FROM view_cls vc
            JOIN classes c ON c.id = vc.id
            \(promotionJoin)
            \(whereSQL)
            ORDER BY vc.day, vc.start_time, vc.class_code
            LIMIT 500
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: ClassRaw.self)
        let classes = rows.map(mapClassRow)
        return ClassListResponse(classes: classes)
    }

    private func createClass(req: Request) async throws -> ClassRow {
        let db = try sqlDB(for: req)
        let body = try req.content.decode(CreateClassRequest.self)
        let fields = try parseClassFields(body)

        let insertSQL = """
            INSERT INTO classes (
              class_code, teacher_id, subject_code, form, day,
              start_time, end_time, start_date, end_date,
              status, price, no_of_lesson, unit_price
            ) VALUES (
              \(Self.sqlValue(fields.classCode)),
              \(Self.sqlValue(fields.teacherId)),
              \(fields.subjectCode),
              \(Self.sqlValue(fields.form)),
              \(fields.day),
              '\(fields.startTime)',
              '\(fields.endTime)',
              '\(fields.startDate)',
              '\(fields.endDate)',
              \(fields.status),
              \(fields.price),
              \(fields.noOfLesson),
              \(fields.unitPrice)
            )
            """
        try await db.raw(SQLQueryString(insertSQL)).run()

        struct InsertIdRow: Decodable { var id: Int }
        let idRows = try await db.raw(SQLQueryString("SELECT LAST_INSERT_ID() AS id")).all(decoding: InsertIdRow.self)
        guard let newId = idRows.first?.id else {
            throw Abort(.internalServerError, reason: "Failed to obtain new class id")
        }

        return try await fetchClass(db: db, id: newId)
    }

    private func getClass(req: Request) async throws -> ClassDetail {
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        return try await fetchClassDetail(db: db, id: id)
    }

    private func updateClass(req: Request) async throws -> ClassRow {
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        let body = try req.content.decode(UpdateClassRequest.self)
        let fields = try parseClassFields(body)

        let updateSQL = """
            UPDATE classes SET
              class_code = \(Self.sqlValue(fields.classCode)),
              teacher_id = \(Self.sqlValue(fields.teacherId)),
              subject_code = \(fields.subjectCode),
              form = \(Self.sqlValue(fields.form)),
              day = \(fields.day),
              start_time = '\(fields.startTime)',
              end_time = '\(fields.endTime)',
              start_date = '\(fields.startDate)',
              end_date = '\(fields.endDate)',
              status = \(fields.status),
              price = \(fields.price),
              no_of_lesson = \(fields.noOfLesson),
              unit_price = \(fields.unitPrice)
            WHERE id = \(id)
            """
        try await db.raw(SQLQueryString(updateSQL)).run()
        return try await fetchClass(db: db, id: id)
    }

    private func promoteClass(req: Request) async throws -> PromoteClassResponse {
        guard let sourceId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)

        struct SourceRow: Decodable {
            var id: Int
            var status: Int?
            var endDate: String?
            enum CodingKeys: String, CodingKey {
                case id
                case status
                case endDate = "end_date"
            }
        }
        let sourceSQL = """
            SELECT id, status, DATE_FORMAT(end_date, '%Y-%m-%d') AS end_date
            FROM classes WHERE id = \(sourceId) LIMIT 1
            """
        guard let source = try await db.raw(SQLQueryString(sourceSQL)).all(decoding: SourceRow.self).first else {
            throw Abort(.notFound, reason: "Source class not found")
        }
        if source.status != 1 {
            throw Abort(.badRequest, reason: "Only active classes can be promoted")
        }
        guard let endDate = source.endDate?.trimmingCharacters(in: .whitespacesAndNewlines), !endDate.isEmpty else {
            throw Abort(.badRequest, reason: "Class has no end date")
        }
        let today = Self.hkTodayISO()
        if today <= endDate {
            throw Abort(.badRequest, reason: "Class term has not ended yet (end date \(endDate)). Promote only after the end date.")
        }

        let body = try req.content.decode(CreateClassRequest.self)
        var fields = try parseClassFields(body)
        fields.status = 1
        let promotionLinks = await hasPromotionLinkColumns(db: db)

        let insertSQL: String
        if promotionLinks {
            insertSQL = """
                INSERT INTO classes (
                  class_code, teacher_id, subject_code, form, day,
                  start_time, end_time, start_date, end_date,
                  status, price, no_of_lesson, unit_price, promoted_from_id
                ) VALUES (
                  \(Self.sqlValue(fields.classCode)),
                  \(Self.sqlValue(fields.teacherId)),
                  \(fields.subjectCode),
                  \(Self.sqlValue(fields.form)),
                  \(fields.day),
                  '\(fields.startTime)',
                  '\(fields.endTime)',
                  '\(fields.startDate)',
                  '\(fields.endDate)',
                  \(fields.status),
                  \(fields.price),
                  \(fields.noOfLesson),
                  \(fields.unitPrice),
                  \(sourceId)
                )
                """
        } else {
            insertSQL = """
                INSERT INTO classes (
                  class_code, teacher_id, subject_code, form, day,
                  start_time, end_time, start_date, end_date,
                  status, price, no_of_lesson, unit_price
                ) VALUES (
                  \(Self.sqlValue(fields.classCode)),
                  \(Self.sqlValue(fields.teacherId)),
                  \(fields.subjectCode),
                  \(Self.sqlValue(fields.form)),
                  \(fields.day),
                  '\(fields.startTime)',
                  '\(fields.endTime)',
                  '\(fields.startDate)',
                  '\(fields.endDate)',
                  \(fields.status),
                  \(fields.price),
                  \(fields.noOfLesson),
                  \(fields.unitPrice)
                )
                """
        }
        try await db.raw(SQLQueryString(insertSQL)).run()

        struct InsertIdRow: Decodable { var id: Int }
        let idRows = try await db.raw(SQLQueryString("SELECT LAST_INSERT_ID() AS id")).all(decoding: InsertIdRow.self)
        guard let newId = idRows.first?.id else {
            throw Abort(.internalServerError, reason: "Failed to obtain new class id")
        }

        let deactivateSQL: String
        if promotionLinks {
            deactivateSQL = """
                UPDATE classes SET status = 0, promoted_to_id = \(newId) WHERE id = \(sourceId)
                """
        } else {
            deactivateSQL = """
                UPDATE classes SET status = 0 WHERE id = \(sourceId)
                """
        }
        try await db.raw(SQLQueryString(deactivateSQL)).run()

        let enrollDate = fields.startDate
        let copyStudentsSQL = """
            INSERT INTO class_students (class_id, student_id, enroll_date, status)
            SELECT \(newId), cs.student_id, '\(enrollDate) 00:00:00', 1
            FROM class_students cs
            WHERE cs.class_id = \(sourceId) AND cs.status = 1
            """
        try await db.raw(SQLQueryString(copyStudentsSQL)).run()

        struct CountRow: Decodable { var cnt: Int }
        let countSQL = """
            SELECT COUNT(*) AS cnt FROM class_students
            WHERE class_id = \(newId) AND status = 1
            """
        let copied = try await db.raw(SQLQueryString(countSQL)).all(decoding: CountRow.self).first?.cnt ?? 0

        return PromoteClassResponse(
            newClass: try await fetchClass(db: db, id: newId),
            sourceClassId: sourceId,
            sourceDeactivated: true,
            studentsCopied: copied
        )
    }

    private struct ParsedClassFields {
        var classCode: String?
        var teacherId: String
        var subjectCode: Int
        var form: String?
        var day: Int
        var startTime: String
        var endTime: String
        var startDate: String
        var endDate: String
        var status: Int
        var price: Int
        var noOfLesson: Int
        var unitPrice: Double
    }

    private func parseClassFields(_ body: CreateClassRequest) throws -> ParsedClassFields {
        let teacherId = body.teacherId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !teacherId.isEmpty else {
            throw Abort(.badRequest, reason: "teacher_id is required")
        }

        let startTime = try validateTimeString(body.startTime)
        let endTime = try validateTimeString(body.endTime)
        let startDate = try validateDateString(body.startDate)
        let endDate = try validateDateString(body.endDate)

        let classCode = body.classCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        let form = body.form?.trimmingCharacters(in: .whitespacesAndNewlines)
        let status = body.status ?? 1
        let price = body.price ?? 0
        let noOfLesson = body.noOfLesson ?? 0
        let day = body.day ?? 0

        let unitPrice = Self.computeUnitPrice(
            startTime: startTime,
            endTime: endTime,
            price: price,
            noOfLesson: noOfLesson
        )

        return ParsedClassFields(
            classCode: classCode,
            teacherId: teacherId,
            subjectCode: body.subjectCode,
            form: form,
            day: day,
            startTime: startTime,
            endTime: endTime,
            startDate: startDate,
            endDate: endDate,
            status: status,
            price: price,
            noOfLesson: noOfLesson,
            unitPrice: unitPrice
        )
    }

    private func fetchClassDetail(db: SQLDatabase, id: Int) async throws -> ClassDetail {
        let sql = """
            SELECT
              c.id, c.class_code, c.teacher_id, ut.name AS teacher,
              c.subject_code, s.short_name AS subject,
              c.form, c.day,
              TIME_FORMAT(c.start_time, '%H:%i') AS start_time,
              TIME_FORMAT(c.end_time, '%H:%i') AS end_time,
              DATE_FORMAT(c.start_date, '%Y-%m-%d') AS start_date,
              DATE_FORMAT(c.end_date, '%Y-%m-%d') AS end_date,
              c.status, c.price, c.no_of_lesson, c.unit_price
            FROM classes c
            LEFT JOIN user_teachers ut ON c.teacher_id = ut.teacher_id
            LEFT JOIN subjects s ON c.subject_code = s.subject_code
            WHERE c.id = \(id)
            LIMIT 1
            """
        struct DetailRaw: Decodable {
            var id: Int
            var classCode: String?
            var teacherId: String
            var teacher: String?
            var subjectCode: Int
            var subject: String?
            var form: String?
            var day: Int?
            var startTime: String?
            var endTime: String?
            var startDate: String?
            var endDate: String?
            var status: Int?
            var price: Int?
            var noOfLesson: Int?
            var unitPrice: Double?
            enum CodingKeys: String, CodingKey {
                case id
                case classCode = "class_code"
                case teacherId = "teacher_id"
                case teacher
                case subjectCode = "subject_code"
                case subject
                case form
                case day
                case startTime = "start_time"
                case endTime = "end_time"
                case startDate = "start_date"
                case endDate = "end_date"
                case status
                case price
                case noOfLesson = "no_of_lesson"
                case unitPrice = "unit_price"
            }
        }
        guard let raw = try await db.raw(SQLQueryString(sql)).all(decoding: DetailRaw.self).first else {
            throw Abort(.notFound, reason: "Class not found")
        }
        return ClassDetail(
            id: raw.id,
            classCode: raw.classCode,
            teacherId: raw.teacherId,
            teacher: raw.teacher,
            subjectCode: raw.subjectCode,
            subject: raw.subject,
            form: raw.form,
            day: raw.day,
            startTime: raw.startTime,
            endTime: raw.endTime,
            startDate: raw.startDate,
            endDate: raw.endDate,
            status: raw.status,
            price: raw.price,
            noOfLesson: raw.noOfLesson,
            unitPrice: raw.unitPrice
        )
    }

    private func fetchClass(db: SQLDatabase, id: Int) async throws -> ClassRow {
        let sql = """
            SELECT
              vc.id, vc.class_code, vc.teacher, vc.subject, vc.form, vc.day,
              TRIM(vc.start_time) AS start_time, TRIM(vc.end_time) AS end_time,
              vc.unit_price, vc.price, vc.status, vc.no_of_lesson, vc.subject_code, vc.type
            FROM view_cls vc
            WHERE vc.id = \(id)
            LIMIT 1
            """
        guard let raw = try await db.raw(SQLQueryString(sql)).all(decoding: ClassRaw.self).first else {
            throw Abort(.notFound, reason: "Class not found")
        }
        return mapClassRow(raw)
    }

    private func listClassStudents(req: Request) async throws -> ClassStudentListResponse {
        guard let classId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        let sql = """
            SELECT
              us.id AS student_id,
              us.student_name,
              us.sex,
              us.school_code,
              sch.school_name,
              us.form,
              DATE_FORMAT(cs.enroll_date, '%Y-%m-%d') AS enroll_date,
              cs.status
            FROM class_students cs
            JOIN user_students us ON cs.student_id = us.id
            LEFT JOIN schools sch ON us.school_code = sch.school_code
            WHERE cs.class_id = \(classId)
            ORDER BY us.student_name
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: ClassStudentRaw.self)
        let students = rows.map(mapClassStudentRow)
        let activeCount = students.filter { $0.status == 1 }.count
        return ClassStudentListResponse(students: students, activeCount: activeCount)
    }

    private func listStudentCandidates(req: Request) async throws -> ClassStudentListResponse {
        guard let classId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        let search = req.query[String.self, at: "search"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var whereParts = [
            "us.status = 1",
            "us.id NOT IN (SELECT student_id FROM class_students WHERE class_id = \(classId))",
        ]
        if !search.isEmpty {
            let escaped = search.replacingOccurrences(of: "'", with: "''")
            whereParts.append("""
                (us.student_name LIKE '%\(escaped)%'
                 OR us.school_code LIKE '%\(escaped)%'
                 OR us.chi_name LIKE '%\(escaped)%')
                """)
        }
        let whereSQL = whereParts.joined(separator: " AND ")

        let sql = """
            SELECT
              us.id AS student_id,
              us.student_name,
              us.sex,
              us.school_code,
              sch.school_name,
              us.form,
              NULL AS enroll_date
            FROM user_students us
            LEFT JOIN schools sch ON us.school_code = sch.school_code
            WHERE \(whereSQL)
            ORDER BY us.student_name
            LIMIT 100
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: ClassStudentRaw.self)
        return ClassStudentListResponse(students: rows.map(mapClassStudentRow), activeCount: nil)
    }

    private func updateClassStudentStatus(req: Request) async throws -> ClassStudentRow {
        guard let classId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        guard let studentId = req.parameters.get("studentId", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid student id")
        }
        let db = try sqlDB(for: req)
        let body = try req.content.decode(UpdateClassStudentStatusRequest.self)
        guard body.status == 0 || body.status == 1 else {
            throw Abort(.badRequest, reason: "status must be 0 or 1")
        }

        let updateSQL = """
            UPDATE class_students
            SET status = \(body.status)
            WHERE class_id = \(classId) AND student_id = \(studentId)
            """
        try await db.raw(SQLQueryString(updateSQL)).run()

        let fetchSQL = """
            SELECT
              us.id AS student_id,
              us.student_name,
              us.sex,
              us.school_code,
              sch.school_name,
              us.form,
              DATE_FORMAT(cs.enroll_date, '%Y-%m-%d') AS enroll_date,
              cs.status
            FROM class_students cs
            JOIN user_students us ON cs.student_id = us.id
            LEFT JOIN schools sch ON us.school_code = sch.school_code
            WHERE cs.class_id = \(classId) AND us.id = \(studentId)
            LIMIT 1
            """
        guard let raw = try await db.raw(SQLQueryString(fetchSQL)).all(decoding: ClassStudentRaw.self).first else {
            throw Abort(.notFound, reason: "Student not enrolled in this class")
        }
        return mapClassStudentRow(raw)
    }

    private func addClassStudents(req: Request) async throws -> AddClassStudentsResponse {
        guard let classId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        let body = try req.content.decode(AddClassStudentsRequest.self)

        let ids = Array(Set(body.studentIds.filter { $0 > 0 }))
        guard !ids.isEmpty else {
            throw Abort(.badRequest, reason: "student_ids is required")
        }

        let enrollDate: String
        if let raw = body.enrollDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            enrollDate = try validateDateString(raw)
        } else {
            enrollDate = Self.hkTodayISO()
        }

        let values = ids.map { "(\(classId), \($0), '\(enrollDate) 00:00:00', 1)" }.joined(separator: ", ")
        let insertSQL = """
            INSERT INTO class_students (class_id, student_id, enroll_date, status)
            VALUES \(values)
            ON DUPLICATE KEY UPDATE student_id = student_id
            """
        try await db.raw(SQLQueryString(insertSQL)).run()

        let idList = ids.map(String.init).joined(separator: ",")
        let fetchSQL = """
            SELECT
              us.id AS student_id,
              us.student_name,
              us.sex,
              us.school_code,
              sch.school_name,
              us.form,
              DATE_FORMAT(cs.enroll_date, '%Y-%m-%d') AS enroll_date,
              cs.status
            FROM class_students cs
            JOIN user_students us ON cs.student_id = us.id
            LEFT JOIN schools sch ON us.school_code = sch.school_code
            WHERE cs.class_id = \(classId) AND us.id IN (\(idList))
            ORDER BY us.student_name
            """
        let rows = try await db.raw(SQLQueryString(fetchSQL)).all(decoding: ClassStudentRaw.self)
        let students = rows.map(mapClassStudentRow)
        return AddClassStudentsResponse(added: students.count, students: students)
    }

    private func listClassLessons(req: Request) async throws -> LessonListResponse {
        guard let classId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        _ = try await fetchClassDetail(db: db, id: classId)

        let sql = """
            SELECT
              l.id,
              DATE_FORMAT(l.date, '%Y-%m-%d') AS date,
              TIME_FORMAT(l.start_time, '%H:%i') AS start_time,
              TIME_FORMAT(l.end_time, '%H:%i') AS end_time,
              l.teacher_id,
              ut.name AS teacher,
              TRIM(l.room_id) AS room_id,
              l.unit_price,
              COALESCE(ls.student_count, 0) AS student_count
            FROM lessons l
            LEFT JOIN user_teachers ut ON l.teacher_id = ut.teacher_id
            LEFT JOIN (
              SELECT lesson_id, COUNT(*) AS student_count
              FROM lesson_students
              GROUP BY lesson_id
            ) ls ON ls.lesson_id = l.id
            WHERE l.class_id = \(classId)
            ORDER BY l.date DESC, l.start_time DESC
            LIMIT 200
            """
        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: LessonRaw.self)

        let activeSQL = """
            SELECT COUNT(*) AS active_count
            FROM class_students
            WHERE class_id = \(classId) AND status = 1
            """
        struct ActiveCountRaw: Decodable {
            var activeCount: Int
            enum CodingKeys: String, CodingKey {
                case activeCount = "active_count"
            }
        }
        let activeCount = try await db.raw(SQLQueryString(activeSQL)).all(decoding: ActiveCountRaw.self).first?.activeCount ?? 0

        return LessonListResponse(lessons: rows.map(mapLessonRow), activeStudentCount: activeCount)
    }

    private func createClassLessons(req: Request) async throws -> CreateLessonsResponse {
        guard let classId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        let detail = try await fetchClassDetail(db: db, id: classId)
        let classUnitPrice = detail.unitPrice ?? 0
        let body = try req.content.decode(CreateLessonsRequest.self)

        guard !body.lessons.isEmpty else {
            throw Abort(.badRequest, reason: "lessons is required")
        }
        guard body.lessons.count <= 24 else {
            throw Abort(.badRequest, reason: "Too many lessons (max 24)")
        }

        var values: [String] = []
        var dates: [String] = []
        for item in body.lessons {
            let date = try validateDateString(item.date)
            let startTime = try validateTimeString(item.startTime)
            let endTime = try validateTimeString(item.endTime)
            try validateTimeRange(start: startTime, end: endTime)

            let storedPrice = Self.computeLessonStoredUnitPrice(
                classUnitPrice: classUnitPrice,
                startTime: startTime,
                endTime: endTime
            )

            let teacherId: String
            if let raw = item.teacherId?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
                teacherId = raw
            } else {
                teacherId = detail.teacherId
            }

            var roomId = item.roomId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if roomId.isEmpty {
                roomId = " "
            }

            dates.append(date)
            values.append("""
                ('\(date) 00:00:00', '\(startTime)', '\(endTime)', \(classId), \
                \(Self.sqlValue(teacherId)), \(Self.sqlValue(roomId)), \(storedPrice))
                """)
        }

        let insertSQL = """
            INSERT INTO lessons (date, start_time, end_time, class_id, teacher_id, room_id, unit_price)
            VALUES \(values.joined(separator: ", "))
            """
        try await db.raw(SQLQueryString(insertSQL)).run()

        let dateList = dates.map { "'\($0)'" }.joined(separator: ", ")
        let fetchSQL = """
            SELECT
              l.id,
              DATE_FORMAT(l.date, '%Y-%m-%d') AS date,
              TIME_FORMAT(l.start_time, '%H:%i') AS start_time,
              TIME_FORMAT(l.end_time, '%H:%i') AS end_time,
              l.teacher_id,
              ut.name AS teacher,
              TRIM(l.room_id) AS room_id,
              l.unit_price
            FROM lessons l
            LEFT JOIN user_teachers ut ON l.teacher_id = ut.teacher_id
            WHERE l.class_id = \(classId) AND DATE(l.date) IN (\(dateList))
            ORDER BY l.date, l.start_time
            """
        let rows = try await db.raw(SQLQueryString(fetchSQL)).all(decoding: LessonRaw.self)
        let lessons = rows.map(mapLessonRow)

        var lessonEnrolments = 0
        let explicitStudentIds = body.studentIds.map { Array(Set($0.filter { $0 > 0 })) } ?? []
        if !explicitStudentIds.isEmpty {
            let enrolLessonIds = body.lessons.compactMap { item -> Int? in
                guard item.shouldEnrolStudents else { return nil }
                return Self.matchCreatedLesson(for: item, in: lessons)?.id
            }
            lessonEnrolments = try await enrolStudentsInLessons(
                db: db,
                classId: classId,
                lessonIds: enrolLessonIds,
                studentIds: explicitStudentIds
            )
        } else if body.shouldEnrolActiveStudents {
            let enrolLessonIds = body.lessons.compactMap { item -> Int? in
                guard item.shouldEnrolStudents else { return nil }
                return Self.matchCreatedLesson(for: item, in: lessons)?.id
            }
            lessonEnrolments = try await enrolActiveClassStudentsInLessons(
                db: db,
                classId: classId,
                lessonIds: enrolLessonIds
            )
        }

        return CreateLessonsResponse(
            created: lessons.count,
            lessons: lessons,
            lessonEnrolments: lessonEnrolments
        )
    }

    private func enrolStudentsInClassLessons(req: Request) async throws -> EnrolLessonStudentsResponse {
        guard let classId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid class id")
        }
        let db = try sqlDB(for: req)
        _ = try await fetchClassDetail(db: db, id: classId)
        let body = try req.content.decode(EnrolLessonStudentsRequest.self)

        let lessonIds = Array(Set(body.lessonIds.filter { $0 > 0 }))
        let studentIds = Array(Set(body.studentIds.filter { $0 > 0 }))
        guard !lessonIds.isEmpty else {
            throw Abort(.badRequest, reason: "lesson_ids is required")
        }
        guard !studentIds.isEmpty else {
            throw Abort(.badRequest, reason: "student_ids is required")
        }
        guard lessonIds.count <= 200, studentIds.count <= 500 else {
            throw Abort(.badRequest, reason: "Too many lessons or students selected")
        }

        let enrolled = try await enrolStudentsInLessons(
            db: db,
            classId: classId,
            lessonIds: lessonIds,
            studentIds: studentIds
        )
        return EnrolLessonStudentsResponse(
            enrolled: enrolled,
            lessonCount: lessonIds.count,
            studentCount: studentIds.count
        )
    }

    private func enrolActiveClassStudentsInLessons(
        db: SQLDatabase,
        classId: Int,
        lessonIds: [Int]
    ) async throws -> Int {
        guard !lessonIds.isEmpty else { return 0 }

        struct StudentIdRaw: Decodable {
            var studentId: Int
            enum CodingKeys: String, CodingKey {
                case studentId = "student_id"
            }
        }

        let studentSQL = """
            SELECT student_id
            FROM class_students
            WHERE class_id = \(classId) AND status = 1
            """
        let students = try await db.raw(SQLQueryString(studentSQL)).all(decoding: StudentIdRaw.self)
        let studentIds = students.map(\.studentId)
        return try await enrolStudentsInLessons(
            db: db,
            classId: classId,
            lessonIds: lessonIds,
            studentIds: studentIds
        )
    }

    private func enrolStudentsInLessons(
        db: SQLDatabase,
        classId: Int,
        lessonIds: [Int],
        studentIds: [Int]
    ) async throws -> Int {
        guard !lessonIds.isEmpty, !studentIds.isEmpty else { return 0 }

        let lessonList = lessonIds.map(String.init).joined(separator: ",")
        struct CountRow: Decodable { var cnt: Int }
        let lessonCountSQL = """
            SELECT COUNT(*) AS cnt FROM lessons
            WHERE class_id = \(classId) AND id IN (\(lessonList))
            """
        guard try await db.raw(SQLQueryString(lessonCountSQL)).all(decoding: CountRow.self).first?.cnt == lessonIds.count else {
            throw Abort(.badRequest, reason: "One or more lessons do not belong to this class")
        }

        let studentList = studentIds.map(String.init).joined(separator: ",")
        let studentCountSQL = """
            SELECT COUNT(*) AS cnt FROM class_students
            WHERE class_id = \(classId) AND student_id IN (\(studentList))
            """
        guard try await db.raw(SQLQueryString(studentCountSQL)).all(decoding: CountRow.self).first?.cnt == studentIds.count else {
            throw Abort(.badRequest, reason: "One or more students are not enrolled in this class")
        }

        var values: [String] = []
        for lessonId in lessonIds {
            for studentId in studentIds {
                values.append("(\(lessonId), \(studentId), 0)")
            }
        }

        let insertSQL = """
            INSERT INTO lesson_students (lesson_id, student_id, lesson_status)
            VALUES \(values.joined(separator: ", "))
            ON DUPLICATE KEY UPDATE lesson_status = VALUES(lesson_status)
            """
        try await db.raw(SQLQueryString(insertSQL)).run()
        return values.count
    }

    private struct LessonRaw: Decodable {
        var id: Int
        var date: String
        var startTime: String?
        var endTime: String?
        var teacherId: String?
        var teacher: String?
        var roomId: String?
        var unitPrice: Int?
        var studentCount: Int?
        enum CodingKeys: String, CodingKey {
            case id
            case date
            case startTime = "start_time"
            case endTime = "end_time"
            case teacherId = "teacher_id"
            case teacher
            case roomId = "room_id"
            case unitPrice = "unit_price"
            case studentCount = "student_count"
        }
    }

    private static func matchCreatedLesson(for item: LessonCreateItem, in lessons: [LessonRow]) -> LessonRow? {
        let start = item.startTime.trimmingCharacters(in: .whitespacesAndNewlines)
        let end = item.endTime.trimmingCharacters(in: .whitespacesAndNewlines)
        return lessons.first { lesson in
            lesson.date == item.date
                && (lesson.startTime ?? "") == start
                && (lesson.endTime ?? "") == end
        }
    }

    private func mapLessonRow(_ raw: LessonRaw) -> LessonRow {
        LessonRow(
            id: raw.id,
            date: raw.date,
            startTime: raw.startTime,
            endTime: raw.endTime,
            teacherId: raw.teacherId,
            teacher: raw.teacher,
            roomId: raw.roomId,
            unitPrice: raw.unitPrice,
            studentCount: raw.studentCount
        )
    }

    private struct ClassStudentRaw: Decodable {
        var studentId: Int
        var studentName: String
        var sex: String?
        var schoolCode: String?
        var schoolName: String?
        var form: String?
        var enrollDate: String?
        var status: Int?
        enum CodingKeys: String, CodingKey {
            case studentId = "student_id"
            case studentName = "student_name"
            case sex
            case schoolCode = "school_code"
            case schoolName = "school_name"
            case form
            case enrollDate = "enroll_date"
            case status
        }
    }

    private func mapClassStudentRow(_ raw: ClassStudentRaw) -> ClassStudentRow {
        ClassStudentRow(
            studentId: raw.studentId,
            studentName: raw.studentName,
            sex: raw.sex,
            schoolCode: raw.schoolCode,
            schoolName: raw.schoolName,
            form: raw.form,
            enrollDate: raw.enrollDate,
            status: raw.status
        )
    }

    private func hasPromotionLinkColumns(db: SQLDatabase) async -> Bool {
        Self.promotionLinkCacheLock.lock()
        if let cached = Self.promotionLinkColumnsCache {
            Self.promotionLinkCacheLock.unlock()
            return cached
        }
        Self.promotionLinkCacheLock.unlock()

        struct ColRow: Decodable { var cnt: Int }
        let sql = """
            SELECT COUNT(*) AS cnt
            FROM information_schema.COLUMNS
            WHERE TABLE_SCHEMA = DATABASE()
              AND TABLE_NAME = 'classes'
              AND COLUMN_NAME = 'promoted_to_id'
            """
        let exists: Bool
        if let row = try? await db.raw(SQLQueryString(sql)).all(decoding: ColRow.self).first {
            exists = row.cnt > 0
        } else {
            exists = false
        }

        Self.promotionLinkCacheLock.lock()
        Self.promotionLinkColumnsCache = exists
        Self.promotionLinkCacheLock.unlock()
        return exists
    }

    private static let hkTimeZone = TimeZone(identifier: "Asia/Hong_Kong")!

    static func hkTodayISO() -> String {
        let formatter = DateFormatter()
        formatter.timeZone = hkTimeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private struct ClassRaw: Decodable {
        var id: Int
        var classCode: String?
        var teacher: String?
        var subject: String?
        var form: String?
        var day: String?
        var startTime: String?
        var endTime: String?
        var unitPrice: Double?
        var price: Double?
        var status: Int?
        var noOfLesson: Int?
        var subjectCode: Int?
        var type: Int?
        var startDate: String?
        var endDate: String?
        var promotedToId: Int?
        var promotedToCode: String?
        var promotedFromId: Int?
        var promotedFromCode: String?
        enum CodingKeys: String, CodingKey {
            case id
            case classCode = "class_code"
            case teacher
            case subject
            case form
            case day
            case startTime = "start_time"
            case endTime = "end_time"
            case unitPrice = "unit_price"
            case price
            case status
            case noOfLesson = "no_of_lesson"
            case subjectCode = "subject_code"
            case type
            case startDate = "start_date"
            case endDate = "end_date"
            case promotedToId = "promoted_to_id"
            case promotedToCode = "promoted_to_code"
            case promotedFromId = "promoted_from_id"
            case promotedFromCode = "promoted_from_code"
        }
    }

    private func mapClassRow(_ raw: ClassRaw) -> ClassRow {
        ClassRow(
            id: raw.id,
            classCode: raw.classCode,
            teacher: raw.teacher,
            subject: raw.subject,
            form: raw.form,
            day: raw.day,
            startTime: raw.startTime,
            endTime: raw.endTime,
            unitPrice: raw.unitPrice,
            price: raw.price,
            status: raw.status,
            noOfLesson: raw.noOfLesson,
            subjectCode: raw.subjectCode,
            type: raw.type,
            startDate: raw.startDate,
            endDate: raw.endDate,
            promotedToId: raw.promotedToId,
            promotedToCode: raw.promotedToCode,
            promotedFromId: raw.promotedFromId,
            promotedFromCode: raw.promotedFromCode
        )
    }

    /// Legacy ark formula: price / no_of_lesson / duration, where duration = lesson minutes / 5.
    static func computeUnitPrice(startTime: String, endTime: String, price: Int, noOfLesson: Int) -> Double {
        guard noOfLesson > 0 else { return 0 }
        let duration = computeDurationBlocks(startTime: startTime, endTime: endTime)
        guard duration > 0 else { return 0 }
        return Double(price) / Double(noOfLesson) / duration
    }

    /// Duration in 5-minute blocks (legacy ark uses milliseconds / 300000).
    static func computeDurationBlocks(startTime: String, endTime: String) -> Double {
        let startParts = startTime.split(separator: ":")
        let endParts = endTime.split(separator: ":")
        guard startParts.count >= 2, endParts.count >= 2,
              let startH = Int(startParts[0]), let startM = Int(startParts[1]),
              let endH = Int(endParts[0]), let endM = Int(endParts[1]) else {
            return 0
        }

        let startMinutes = startH * 60 + startM
        let endMinutes = endH * 60 + endM
        let diffMinutes = endMinutes - startMinutes
        guard diffMinutes > 0 else { return 0 }

        return Double(diffMinutes) / 5.0
    }

    /// Stored lesson unit_price = class unit_price × duration blocks.
    static func computeLessonStoredUnitPrice(classUnitPrice: Double, startTime: String, endTime: String) -> Int {
        let duration = computeDurationBlocks(startTime: startTime, endTime: endTime)
        guard duration > 0 else { return 0 }
        return Int((classUnitPrice * duration).rounded())
    }

    private func validateTimeString(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^\d{1,2}:\d{2}$"#
        guard trimmed.range(of: pattern, options: .regularExpression) != nil else {
            throw Abort(.badRequest, reason: "time must be HH:mm")
        }
        let parts = trimmed.split(separator: ":")
        guard parts.count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]),
              h >= 0, h <= 23, m >= 0, m <= 59 else {
            throw Abort(.badRequest, reason: "time must be HH:mm")
        }
        return String(format: "%02d:%02d", h, m)
    }

    private func validateDateString(_ value: String) throws -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^\d{4}-\d{2}-\d{2}$"#
        guard trimmed.range(of: pattern, options: .regularExpression) != nil else {
            throw Abort(.badRequest, reason: "date must be YYYY-MM-DD")
        }
        return trimmed
    }

    private func validateTimeRange(start: String, end: String) throws {
        let startParts = start.split(separator: ":")
        let endParts = end.split(separator: ":")
        guard startParts.count == 2, endParts.count == 2,
              let startH = Int(startParts[0]), let startM = Int(startParts[1]),
              let endH = Int(endParts[0]), let endM = Int(endParts[1]) else {
            throw Abort(.badRequest, reason: "Invalid time range")
        }
        let startMinutes = startH * 60 + startM
        let endMinutes = endH * 60 + endM
        guard endMinutes > startMinutes else {
            throw Abort(.badRequest, reason: "end_time must be after start_time")
        }
    }

    private static func sqlValue(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "NULL" }
        let escaped = s.replacingOccurrences(of: "'", with: "''")
        return "'\(escaped)'"
    }

    private func sqlDB(for req: Request) throws -> SQLDatabase {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "Database does not support SQL")
        }
        return db
    }
}
