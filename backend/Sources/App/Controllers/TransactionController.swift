import Vapor
import Fluent
import Foundation
import SQLKit

struct TransactionController {
    struct TransactionQuery: Content {
        var accountID: Int?
        var fiscalYear: Int?

        enum CodingKeys: String, CodingKey {
            case accountID = "account_id"
            case fiscalYear = "fiscal_year"
        }
    }

    struct CreateTransactionRequest: Content {
        let date: Date?
        let effectDate: Date?
        let payMethodDes: String?
        let cheque: String?
        let typeDes: String?
        let drAmount: Double?
        let crAmount: Double?
        let amount: Double?
        let accName: String?
        let remarks: String?
        let refNo: String?
        let balance: Double?
        let bankRef: String?
        let accCode: Int?
        let payMethod: Int?
        let type: Int?
        let linkAcc: Int?
        let adjustType: Int?
        let adjustAmount: Double?
        let orderValue: Int?
        /// Optional invoice `transactions.id` to link via income_transactions after insert.
        let linkTransactionId: Int?
        /// Bank FPS / payee text from statement — taught into payer fingerprints when linking.
        let bankPayee: String?
        /// When false, skip fingerprint learn on link (default true).
        let teachPayee: Bool?

        enum CodingKeys: String, CodingKey {
            case date
            case effectDate = "effect_date"
            case payMethodDes = "pay_method_des"
            case cheque
            case typeDes = "type_des"
            case drAmount = "dr_amount"
            case crAmount = "cr_amount"
            case amount
            case accName = "acc_name"
            case remarks = "Remarks"
            case refNo = "ref_no"
            case balance
            case bankRef = "bank_ref"
            case accCode = "acc_code"
            case payMethod = "pay_method"
            case type
            case linkAcc = "link_acc"
            case adjustType = "adjust_type"
            case adjustAmount = "adjust_amount"
            case orderValue = "order"
            case linkTransactionId = "link_transaction_id"
            case bankPayee = "bank_payee"
            case teachPayee = "teach_payee"
        }
    }

    func listTransactions(req: Request) throws -> EventLoopFuture<[Transaction]> {
        let query = try req.query.decode(TransactionQuery.self)

        let buildQuery: (Date?, Date?) -> QueryBuilder<Transaction> = { beginDate, endDate in
            let txQuery = Transaction.query(on: req.db)

            if let accountID = query.accountID {
                // For a specific account, only cap by endDate so we can compute B/F in the frontend
                if let endDate {
                    txQuery.filter(\.$date <= endDate)
                }

                if accountID == 1600 {
                    txQuery.filter(\.$balance != nil).filter(\.$balance != 0)
                } else {
                    txQuery.filter(\.$accCode == accountID)
                }
            } else {
                if let beginDate {
                    txQuery.filter(\.$date >= beginDate)
                }
                if let endDate {
                    txQuery.filter(\.$date <= endDate)
                }
            }

            return txQuery.sort(\.$date, .descending)
        }

        if let fiscalYear = query.fiscalYear {
            return FiscalYear.query(on: req.db)
                .filter(\.$year == fiscalYear)
                .first()
                .flatMap { fiscal in
                    guard let fiscal,
                          let beginDate = fiscal.beginDate,
                          let endDate = fiscal.endDate else {
                        return req.eventLoop.makeFailedFuture(Abort(.badRequest, reason: "Invalid fiscal year"))
                    }
                    return buildQuery(beginDate, endDate).all()
                }
        }

        return buildQuery(nil, nil).all()
    }

    func createTransaction(req: Request) throws -> EventLoopFuture<Transaction> {
        let input = try req.content.decode(CreateTransactionRequest.self)
        let transaction = Transaction(
            date: input.date,
            effectDate: input.effectDate,
            payMethodDes: input.payMethodDes,
            cheque: input.cheque,
            typeDes: input.typeDes,
            drAmount: input.drAmount,
            crAmount: input.crAmount,
            amount: input.amount,
            accName: input.accName,
            remarks: input.remarks,
            refNo: input.refNo,
            balance: input.balance,
            bankRef: input.bankRef,
            accCode: input.accCode,
            payMethod: input.payMethod,
            type: input.type,
            linkAcc: input.linkAcc,
            adjustType: input.adjustType,
            adjustAmount: input.adjustAmount,
            orderValue: input.orderValue
        )
        try transaction.save(on: req.db)
        return req.eventLoop.makeSucceededFuture(transaction)
    }

    struct UpdateTransactionRequest: Content {
        let remarks: String?
        let balance: Double?
        let orderValue: Int?
        let date: String?
        let effectDate: String?
    }

    func bulkCreateTransactions(req: Request) async throws -> [Transaction] {
        let inputs = try req.content.decode([CreateTransactionRequest].self)
        guard let sql = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "Database does not support SQL")
        }

        let refByOffset = try await allocateReceiptRefs(for: inputs, db: sql)

        var created: [Transaction] = []
        for (idx, input) in inputs.enumerated() {
            let ref = refByOffset[idx] ?? input.refNo
            let tx = Transaction(
                date: input.date,
                effectDate: input.effectDate,
                payMethodDes: input.payMethodDes,
                cheque: input.cheque,
                typeDes: input.typeDes,
                drAmount: input.drAmount,
                crAmount: input.crAmount,
                amount: input.amount,
                accName: input.accName,
                remarks: input.remarks,
                refNo: ref,
                balance: input.balance,
                bankRef: input.bankRef,
                accCode: input.accCode,
                payMethod: input.payMethod,
                type: input.type,
                linkAcc: input.linkAcc,
                adjustType: input.adjustType,
                adjustAmount: input.adjustAmount,
                orderValue: input.orderValue
            )
            try await tx.create(on: req.db)
            if let invoiceId = input.linkTransactionId, let accId = tx.id {
                // Fail if invoice already linked elsewhere
                struct Exists: Decodable { var n: Int }
                let checkSQL = """
                    SELECT COUNT(*) AS n FROM income_transactions WHERE transaction_id = \(invoiceId)
                    """
                let check = try await sql.raw(SQLQueryString(checkSQL)).all(decoding: Exists.self).first?.n ?? 0
                if check > 0 {
                    throw Abort(.badRequest, reason: "Invoice #\(invoiceId) is already linked to a bank entry")
                }
                let linkSQL = """
                    INSERT INTO income_transactions (acc_detail_id, transaction_id)
                    VALUES (\(accId), \(invoiceId))
                    """
                try await sql.raw(SQLQueryString(linkSQL)).run()

                // Teach bank-statement payee → student fingerprint (new FPS names from Excel match)
                if input.teachPayee ?? true {
                    do {
                        try await Self.teachPayeeFingerprint(sql: sql, invoiceId: invoiceId, input: input)
                    } catch {
                        // Non-fatal — link already saved
                    }
                }
            }
            created.append(tx)
        }
        return created
    }

    /// Persist FPS / payee text from bank Excel against the linked invoice's student.
    private static func teachPayeeFingerprint(
        sql: SQLDatabase,
        invoiceId: Int,
        input: CreateTransactionRequest
    ) async throws {
        struct Meta: Decodable {
            var studentId: Int?
            var studentName: String?
            enum CodingKeys: String, CodingKey {
                case studentId = "student_id"
                case studentName = "student_name"
            }
        }
        let payeeHint = [input.bankPayee, input.accName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let bankRef = input.bankRef?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard payeeHint != nil || (bankRef?.isEmpty == false) else { return }

        // Skip obvious non-person labels
        if let p = payeeHint?.uppercased(),
           ["SERVICE INCOME", "MPF EE", "MPF ER", "MANULIFE / MPF"].contains(p) {
            return
        }

        let metaSQL = """
            SELECT t.student_id, us.student_name
            FROM transactions t
            JOIN user_students us ON us.id = t.student_id
            WHERE t.id = \(invoiceId) LIMIT 1
            """
        guard let meta = try await sql.raw(SQLQueryString(metaSQL)).all(decoding: Meta.self).first,
              let sid = meta.studentId else { return }
        _ = try PayerFingerprintStore.learn(
            studentId: sid,
            studentName: meta.studentName,
            transactionId: invoiceId,
            payeeName: payeeHint,
            extraHintText: bankRef
        )
    }

    struct PreviewReceiptRefItem: Content {
        var index: Int
        var date: Date?
        var effectDate: Date?
        var drAmount: Double?
        var crAmount: Double?
        var type: Int?
        var typeDes: String?
        var accCode: Int?
        var refNo: String?
        enum CodingKeys: String, CodingKey {
            case index
            case date
            case effectDate = "effect_date"
            case drAmount = "dr_amount"
            case crAmount = "cr_amount"
            case type
            case typeDes = "type_des"
            case accCode = "acc_code"
            case refNo = "ref_no"
        }
    }

    struct PreviewReceiptRefResult: Content {
        var index: Int
        var refNo: String
        enum CodingKeys: String, CodingKey {
            case index
            case refNo = "ref_no"
        }
    }

    /// Pre-allocate `Ryymmxx` for bank-statement parse preview (does not insert rows).
    func previewReceiptRefs(req: Request) async throws -> [PreviewReceiptRefResult] {
        let items = try req.content.decode([PreviewReceiptRefItem].self)
        guard let sql = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "Database does not support SQL")
        }
        let asCreate = items.map { item in
            CreateTransactionRequest(
                date: item.date,
                effectDate: item.effectDate,
                payMethodDes: nil,
                cheque: nil,
                typeDes: item.typeDes,
                drAmount: item.drAmount,
                crAmount: item.crAmount,
                amount: item.drAmount ?? item.crAmount,
                accName: nil,
                remarks: nil,
                refNo: item.refNo,
                balance: nil,
                bankRef: nil,
                accCode: item.accCode,
                payMethod: nil,
                type: item.type,
                linkAcc: nil,
                adjustType: nil,
                adjustAmount: nil,
                orderValue: nil,
                linkTransactionId: nil,
                bankPayee: nil,
                teachPayee: false
            )
        }
        // Map preview index → position in asCreate (same order as items)
        let refByPos = try await allocateReceiptRefs(for: asCreate, db: sql)
        var results: [PreviewReceiptRefResult] = []
        for (pos, item) in items.enumerated() {
            if let ref = refByPos[pos] {
                results.append(PreviewReceiptRefResult(index: item.index, refNo: ref))
            }
        }
        return results
    }

    /// Shared R + expense-ref allocation for bulk import + parse preview. Keys are offsets into `inputs`.
    private func allocateReceiptRefs(
        for inputs: [CreateTransactionRequest],
        db: SQLDatabase
    ) async throws -> [Int: String] {
        let indexed = inputs.enumerated().sorted { a, b in
            let da = a.element.effectDate ?? a.element.date ?? .distantPast
            let db_ = b.element.effectDate ?? b.element.date ?? .distantPast
            if da != db_ { return da < db_ }
            return a.offset < b.offset
        }

        var refByOffset: [Int: String] = [:]
        var reservedIncome = Set<String>()
        var reservedExpense = Set<String>()
        for (offset, input) in indexed {
            let dateForRef = input.effectDate ?? input.date
            if ReceiptRefAllocator.shouldAllocate(
                date: dateForRef,
                refNo: input.refNo,
                drAmount: input.drAmount,
                type: input.type,
                typeDes: input.typeDes,
                accCode: input.accCode
            ) {
                let dateStr = ReceiptRefAllocator.dateString(dateForRef!)
                refByOffset[offset] = try await ReceiptRefAllocator.allocate(
                    dateYYYYMMDD: dateStr,
                    db: db,
                    reserved: &reservedIncome
                )
                continue
            }
            if ExpenseRefAllocator.shouldAllocate(
                date: dateForRef,
                refNo: input.refNo,
                crAmount: input.crAmount,
                type: input.type,
                typeDes: input.typeDes
            ) {
                let dateStr = ReceiptRefAllocator.dateString(dateForRef!)
                refByOffset[offset] = try await ExpenseRefAllocator.allocate(
                    dateYYYYMMDD: dateStr,
                    db: db,
                    reserved: &reservedExpense
                )
            }
        }
        return refByOffset
    }

    /// One-time / repair: assign Ryymmxx to company income deposits from 2026-04-01 with empty ref_no.
    func backfillReceiptRefs(req: Request) async throws -> [String: Int] {
        guard let sql = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "Database does not support SQL")
        }
        struct Row: Decodable {
            var id: Int
            var dateStr: String
            enum CodingKeys: String, CodingKey {
                case id
                case dateStr = "date_str"
            }
        }
        let listSQL = """
          SELECT id, DATE_FORMAT(COALESCE(effect_date, date), '%Y-%m-%d') AS date_str
          FROM tbl_accDetails
          WHERE DATE(COALESCE(effect_date, date)) >= '\(ReceiptRefAllocator.cutoffDate)'
            AND (ref_no IS NULL OR TRIM(ref_no) = '')
            AND (
              COALESCE(dr_amount, 0) > 0
              OR type = 1
              OR TRIM(COALESCE(type_des, '')) = '入賬'
            )
            AND (acc_code IS NULL OR acc_code = 4100)
          ORDER BY COALESCE(effect_date, date) ASC, id ASC
          """
        let rows = try await sql.raw(SQLQueryString(listSQL)).all(decoding: Row.self)
        var assigned = 0
        var reserved = Set<String>()
        for row in rows {
            let ref = try await ReceiptRefAllocator.allocate(
              dateYYYYMMDD: row.dateStr,
              db: sql,
              reserved: &reserved
            )
            let escaped = ref.replacingOccurrences(of: "'", with: "''")
            let updateSQL = "UPDATE tbl_accDetails SET ref_no = '\(escaped)' WHERE id = \(row.id) AND (ref_no IS NULL OR TRIM(ref_no) = '')"
            try await sql.raw(SQLQueryString(updateSQL)).run()
            assigned += 1
        }
        return ["scanned": rows.count, "assigned": assigned]
    }


    func updateTransaction(req: Request) throws -> EventLoopFuture<Transaction> {
        guard let txID = req.parameters.get("id", as: Int.self) else {
            return req.eventLoop.makeFailedFuture(Abort(.badRequest, reason: "Invalid transaction ID"))
        }
        let input = try req.content.decode(UpdateTransactionRequest.self)

        return Transaction.find(txID, on: req.db)
            .unwrap(or: Abort(.notFound, reason: "Transaction not found"))
            .flatMap { transaction in
                if input.remarks != nil || input.balance != nil {
                   if let remarks = input.remarks {
                       transaction.remarks = remarks
                   }
                   if let balance = input.balance {
                       transaction.balance = balance
                   }
                }
                
                if let newOrder = input.orderValue {
                    transaction.orderValue = newOrder
                }
                
                let formatter = ISO8601DateFormatter()
                // In case frontend sends fractional seconds or different format, standard ISO8601 might fail.
                // Let's configure the formatter to handle full ISO 8601.
                formatter.formatOptions = [.withInternetDateTime]
                
                if let newDateStr = input.date, let parsedDate = formatter.date(from: newDateStr) {
                    transaction.date = parsedDate
                } else if let newDateStr = input.date {
                    // Fallback to simple yyyy-MM-dd just in case
                    let simpleFormatter = DateFormatter()
                    simpleFormatter.dateFormat = "yyyy-MM-dd"
                    if let parsedDate = simpleFormatter.date(from: newDateStr) {
                        transaction.date = parsedDate
                    }
                }

                if let newEffectDateStr = input.effectDate, let parsedEffectDate = formatter.date(from: newEffectDateStr) {
                    transaction.effectDate = parsedEffectDate
                } else if let newEffectDateStr = input.effectDate {
                    let simpleFormatter = DateFormatter()
                    simpleFormatter.dateFormat = "yyyy-MM-dd"
                    if let parsedEffectDate = simpleFormatter.date(from: newEffectDateStr) {
                        transaction.effectDate = parsedEffectDate
                    }
                }
                
                return transaction.save(on: req.db).map { transaction }
            }
    }

    func deleteTransaction(req: Request) throws -> EventLoopFuture<HTTPStatus> {
        guard let txID = req.parameters.get("id", as: Int.self) else {
            return req.eventLoop.makeFailedFuture(Abort(.badRequest, reason: "Invalid transaction ID"))
        }
        return Transaction.find(txID, on: req.db)
            .unwrap(or: Abort(.notFound, reason: "Transaction not found"))
            .flatMap { $0.delete(on: req.db).map { .noContent } }
    }
}
