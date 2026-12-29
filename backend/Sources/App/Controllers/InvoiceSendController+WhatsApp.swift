import Fluent
import SQLKit
import Vapor

extension InvoiceSendController {
    // MARK: - Phase 4: WhatsApp Cloud API

    struct WhatsAppStatusResponse: Content {
        var configured: Bool
        var templateName: String?
        var allowSessionText: Bool
        var testMode: Bool
        var sendDelayMs: Int
        var notes: [String]
        enum CodingKeys: String, CodingKey {
            case configured
            case templateName = "template_name"
            case allowSessionText = "allow_session_text"
            case testMode = "test_mode"
            case sendDelayMs = "send_delay_ms"
            case notes
        }
    }

    struct SendInvoiceRequest: Content {
        var attachPdf: Bool?
        enum CodingKeys: String, CodingKey {
            case attachPdf = "attach_pdf"
        }
    }

    struct SendInvoiceResponse: Content {
        var transactionId: Int
        var success: Bool
        var waMessageId: String?
        var mode: String?
        var invoiceSentAt: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case success
            case waMessageId = "wa_message_id"
            case mode
            case invoiceSentAt = "invoice_sent_at"
        }
    }

    struct BatchSendRequest: Content {
        var transactionIds: [Int]
        var attachPdf: Bool?
        enum CodingKeys: String, CodingKey {
            case transactionIds = "transaction_ids"
            case attachPdf = "attach_pdf"
        }
    }

    struct BatchSendFailure: Content {
        var transactionId: Int
        var reason: String
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case reason
        }
    }

    struct BatchSendResponse: Content {
        var sent: Int
        var failed: [BatchSendFailure]
        var results: [SendInvoiceResponse]
    }

    private struct InvoiceSendRow: Decodable {
        var transactionId: Int
        var studentId: Int
        var studentName: String
        var chiName: String?
        var whatsapp: String?
        var createdAt: String?
        var dueDate: String?
        var discount: String?
        var finalPrice: Double?
        var minus: Double?
        var remarks: String?
        var net: Double?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case studentId = "student_id"
            case studentName = "student_name"
            case chiName = "chi_name"
            case whatsapp
            case createdAt = "created_at"
            case dueDate = "due_date"
            case discount
            case finalPrice = "final_price"
            case minus
            case remarks
            case net
        }
    }

    func whatsappStatus(req: Request) async throws -> WhatsAppStatusResponse {
        let cfg = WhatsAppConfig.load()
        var notes: [String] = []
        if !cfg.isConfigured {
            notes.append("Add WHATSAPP_ACCESS_TOKEN and WHATSAPP_PHONE_NUMBER_ID to .env")
        }
        if cfg.templateName == nil {
            notes.append("For production outbound: create an approved template and set WHATSAPP_TEMPLATE_NAME")
        }
        if cfg.allowSessionText {
            notes.append("Session text mode: only works within 24h of the parent's last message")
        }
        if cfg.testMode {
            notes.append("WHATSAPP_TEST_MODE is on — only WHATSAPP_TEST_NUMBERS can receive messages")
        }
        return WhatsAppStatusResponse(
            configured: cfg.isConfigured,
            templateName: cfg.templateName,
            allowSessionText: cfg.allowSessionText,
            testMode: cfg.testMode,
            sendDelayMs: cfg.sendDelayMs,
            notes: notes
        )
    }

    func downloadInvoicePDF(req: Request) async throws -> Response {
        let db = try sqlDB(for: req)
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid transaction id")
        }
        let issuedBy = try await issuedByLabel(req: req)
        let pdf = try await buildInvoicePDF(transactionId: id, db: db, issuedBy: issuedBy)
        var headers = HTTPHeaders()
        headers.add(name: .contentType, value: "application/pdf")
        headers.add(name: .contentDisposition, value: "attachment; filename=\"invoice-\(id).pdf\"")
        headers.add(name: "X-Invoice-Pdf-Source", value: LegacyInvoicePDFService.pdfSourceLabel())
        return Response(status: .ok, headers: headers, body: .init(data: pdf))
    }

    func sendInvoiceWhatsApp(req: Request) async throws -> SendInvoiceResponse {
        let db = try sqlDB(for: req)
        guard let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid transaction id")
        }
        let body = (try? req.content.decode(SendInvoiceRequest.self)) ?? SendInvoiceRequest(attachPdf: true)
        return try await performWhatsAppSend(
            req: req,
            db: db,
            transactionId: id,
            attachPdf: body.attachPdf ?? true
        )
    }

    func batchSendInvoiceWhatsApp(req: Request) async throws -> BatchSendResponse {
        let db = try sqlDB(for: req)
        let body = try req.content.decode(BatchSendRequest.self)
        guard !body.transactionIds.isEmpty else {
            throw Abort(.badRequest, reason: "transaction_ids must not be empty")
        }
        guard body.transactionIds.count <= 50 else {
            throw Abort(.badRequest, reason: "Maximum 50 invoices per API batch (rate limits)")
        }

        let cfg = WhatsAppConfig.load()
        var results: [SendInvoiceResponse] = []
        var failed: [BatchSendFailure] = []
        let attachPdf = body.attachPdf ?? true

        for (index, txId) in body.transactionIds.enumerated() {
            if index > 0, cfg.sendDelayMs > 0 {
                try await Task.sleep(nanoseconds: UInt64(cfg.sendDelayMs) * 1_000_000)
            }
            do {
                let result = try await performWhatsAppSend(
                    req: req,
                    db: db,
                    transactionId: txId,
                    attachPdf: attachPdf
                )
                results.append(result)
            } catch let error as Abort {
                failed.append(BatchSendFailure(transactionId: txId, reason: error.reason))
            } catch {
                failed.append(BatchSendFailure(transactionId: txId, reason: error.localizedDescription))
            }
        }

        return BatchSendResponse(sent: results.filter(\.success).count, failed: failed, results: results)
    }

    private func performWhatsAppSend(
        req: Request,
        db: SQLDatabase,
        transactionId: Int,
        attachPdf: Bool
    ) async throws -> SendInvoiceResponse {
        let row = try await fetchInvoiceSendRow(transactionId: transactionId, db: db)
        let lines = try await fetchLessonLines(transactionId: transactionId, db: db)
        let netInt = row.net.map { Int(ceil($0)) }
        let billingMonth = Self.resolveBillingMonth(req: req)
        let message = Self.buildInvoiceMessage(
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
            billingMonth: billingMonth
        )

        let templateParams = [
            row.studentName,
            netInt.map { "HK$\($0)" } ?? "—",
            "\(row.transactionId)",
        ]

        var pdfData: Data?
        if attachPdf {
            let issuedBy = try await issuedByLabel(req: req)
            pdfData = try await buildInvoicePDF(transactionId: transactionId, db: db, issuedBy: issuedBy)
        }

        let cfg = WhatsAppConfig.load()
        let wa = WhatsAppCloudClient(config: cfg, client: req.client)
        let sendResult = try await wa.sendInvoice(
            to: row.whatsapp,
            body: message,
            templateParams: templateParams,
            attachPdf: attachPdf,
            pdfData: pdfData,
            pdfFilename: "invoice-\(transactionId).pdf"
        )

        try await recordWhatsAppSent(
            transactionId: transactionId,
            waMessageId: sendResult.messageId,
            db: db
        )
        let sentAt = try await fetchInvoiceSentAt(id: transactionId, db: db)

        return SendInvoiceResponse(
            transactionId: transactionId,
            success: true,
            waMessageId: sendResult.messageId,
            mode: sendResult.mode,
            invoiceSentAt: sentAt
        )
    }

    private func fetchInvoiceSendRow(transactionId: Int, db: SQLDatabase) async throws -> InvoiceSendRow {
        let sql = """
            SELECT
              t.id AS transaction_id,
              t.student_id,
              us.student_name,
              us.chi_name,
              us.whatsapp,
              DATE_FORMAT(t.created_at, '%Y-%m-%d') AS created_at,
              DATE_FORMAT(t.due_date, '%Y-%m-%d') AS due_date,
              COALESCE(vtt.discount, t.discount) AS discount,
              COALESCE(vtt.final_price, t.final_price) AS final_price,
              COALESCE(vtt.minus, t.minus) AS minus,
              t.remarks AS remarks,
              COALESCE(vtt.net, t.net) AS net
            FROM transactions t
            JOIN user_students us ON us.id = t.student_id
            LEFT JOIN view_transaction_total vtt ON vtt.transaction_id = t.id
            WHERE t.id = \(transactionId) AND t.pay_status = 0
            LIMIT 1
            """
        guard let row = try await db.raw(SQLQueryString(sql)).all(decoding: InvoiceSendRow.self).first else {
            throw Abort(.notFound, reason: "Unpaid invoice \(transactionId) not found")
        }
        return row
    }

    private func recordWhatsAppSent(transactionId: Int, waMessageId: String?, db: SQLDatabase) async throws {
        let escapedId = (waMessageId ?? "").replacingOccurrences(of: "'", with: "''")
        let waSql: String
        if let waMessageId, !waMessageId.isEmpty {
            waSql = "'\(escapedId)'"
        } else {
            waSql = "NULL"
        }
        let sqlWithWa = """
            UPDATE transactions
            SET invoice_sent_at = NOW(),
                wa_message_id = \(waSql),
                updated_at = NOW()
            WHERE id = \(transactionId)
            """
        do {
            try await db.raw(SQLQueryString(sqlWithWa)).run()
        } catch {
            let sql = """
                UPDATE transactions
                SET invoice_sent_at = NOW(), updated_at = NOW()
                WHERE id = \(transactionId)
                """
            try await db.raw(SQLQueryString(sql)).run()
        }
    }
}
