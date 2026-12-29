import Fluent
import Vapor
import SQLKit

struct IncomeController: RouteCollection {
    func boot(routes: RoutesBuilder) throws {
        let income = routes.grouped("income-entries")
        income.get(use: listIncomeEntries)
        income.get("all-candidates", use: getAllCandidates)  // must be before :id routes
        income.on(.POST, "match-deposit-preview", body: .collect(maxSize: "10mb"), use: matchDepositPreview)
        income.get(":id", "candidates", use: getCandidates)
        income.post(":id", "link", use: linkEntry)
        income.delete(":id", "link", ":transactionId", use: unlinkEntry)
    }

    // MARK: – Response types

    struct LinkedTx: Content {
        var transactionId: Int
        var studentName: String?
        var net: Double?
        var payDate: String?
        var cheque: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case studentName = "student_name"
            case net
            case payDate = "pay_date"
            case cheque
        }
    }

    struct IncomeEntryRow: Content {
        var id: Int
        var date: String
        var amount: Double
        var payMethod: Int
        var remarks: String?
        var refNo: String?
        var accName: String?
        var bankRef: String?
        var linkedTxs: [LinkedTx]
        enum CodingKeys: String, CodingKey {
            case id
            case date
            case amount
            case payMethod = "pay_method"
            case remarks = "Remarks"
            case refNo = "ref_no"
            case accName = "acc_name"
            case bankRef = "bank_ref"
            case linkedTxs = "linked_txs"
        }
    }

    struct CandidateTx: Content {
        var transactionId: Int
        var bankDate: String?
        var payDate: String?
        var net: Double?
        var studentName: String?
        var cheque: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case bankDate = "bank_date"
            case payDate = "pay_date"
            case net
            case studentName = "student_name"
            case cheque
        }
    }

    struct LinkRequest: Content {
        var transactionId: Int
        /// When true (default), save bank FPS / acc_name as payee fingerprint for this student.
        var teachPayee: Bool?
        var payeeName: String?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case teachPayee = "teach_payee"
            case payeeName = "payee_name"
        }
    }

    // MARK: – Raw row helpers (decodable from SQL)

    struct AccDetailRaw: Decodable {
        var id: Int
        var date: String
        var amount: Double
        var payMethod: Int
        var remarks: String?
        var refNo: String?
        var accName: String?
        var bankRef: String?
        enum CodingKeys: String, CodingKey {
            case id
            case date
            case amount
            case payMethod = "pay_method"
            case remarks = "Remarks"
            case refNo = "ref_no"
            case accName = "acc_name"
            case bankRef = "bank_ref"
        }
    }

    struct LinkedTxRaw: Decodable {
        var accDetailId: Int
        var transactionId: Int
        var studentName: String?
        var net: Double?
        var payDate: String?
        var cheque: String?
        enum CodingKeys: String, CodingKey {
            case accDetailId = "acc_detail_id"
            case transactionId = "transaction_id"
            case studentName = "student_name"
            case net
            case payDate = "pay_date"
            case cheque
        }
    }

    // MARK: – List income entries with linked transactions

    func listIncomeEntries(req: Request) async throws -> [IncomeEntryRow] {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "DB does not support SQL")
        }

        // Optional date filter
        let from = req.query[String.self, at: "from"]
        let to   = req.query[String.self, at: "to"]

        var dateWhere = ""
        if let from = from, let to = to {
            dateWhere = "AND a.date >= '\(from)' AND a.date <= '\(to)'"
        } else if let from = from {
            dateWhere = "AND a.date >= '\(from)'"
        } else if let to = to {
            dateWhere = "AND a.date <= '\(to)'"
        }

        // Fetch acc entries
        let entriesSQL = """
            SELECT a.id, DATE_FORMAT(a.date, '%Y-%m-%d') AS date,
                   a.amount, a.pay_method, a.Remarks, a.ref_no,
                   a.acc_name, a.bank_ref
            FROM tbl_accDetails a
            WHERE a.acc_code = 4100
            \(dateWhere)
            ORDER BY a.date DESC
        """
        let entries = try await db.raw(SQLQueryString(entriesSQL)).all(decoding: AccDetailRaw.self)
        if entries.isEmpty { return [] }

        // Fetch all linked transactions in one query
        let ids = entries.map { String($0.id) }.joined(separator: ",")
        let linksSQL = """
            SELECT it.acc_detail_id, it.transaction_id,
                   v.student_name,
                   CAST(v.net AS DECIMAL(10,2)) AS net,
                   v.pay_date, v.cheque
            FROM income_transactions it
            JOIN view_transaction_total v ON v.transaction_id = it.transaction_id
            WHERE it.acc_detail_id IN (\(ids))
        """
        let links = try await db.raw(SQLQueryString(linksSQL)).all(decoding: LinkedTxRaw.self)

        // Group links by acc_detail_id
        var linkMap: [Int: [LinkedTx]] = [:]
        for lnk in links {
            let tx = LinkedTx(
                transactionId: lnk.transactionId,
                studentName: lnk.studentName,
                net: lnk.net,
                payDate: lnk.payDate,
                cheque: lnk.cheque
            )
            linkMap[lnk.accDetailId, default: []].append(tx)
        }

        return entries.map { e in
            IncomeEntryRow(
                id: e.id,
                date: e.date,
                amount: e.amount,
                payMethod: e.payMethod,
                remarks: e.remarks,
                refNo: e.refNo,
                accName: e.accName,
                bankRef: e.bankRef,
                linkedTxs: linkMap[e.id] ?? []
            )
        }
    }

    // MARK: – Bulk: all candidates for all unlinked entries in one query

    struct BulkCandidateRow: Decodable {
        var accDetailId: Int
        var transactionId: Int
        var bankDate: String?
        var payDate: String?
        var net: Double?
        var studentName: String?
        var cheque: String?
        enum CodingKeys: String, CodingKey {
            case accDetailId = "acc_detail_id"
            case transactionId = "transaction_id"
            case bankDate = "bank_date"
            case payDate = "pay_date"
            case net
            case studentName = "student_name"
            case cheque
        }
    }

    // Returns { acc_detail_id: [CandidateTx] } — keyed by acc_detail_id as string
    func getAllCandidates(req: Request) async throws -> [String: [CandidateTx]] {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "DB does not support SQL")
        }

        let from = req.query[String.self, at: "from"]
        let to   = req.query[String.self, at: "to"]

        var dateWhere = ""
        if let from = from, let to = to {
            dateWhere = "AND a.date >= '\(from)' AND a.date <= '\(to)'"
        } else if let from = from {
            dateWhere = "AND a.date >= '\(from)'"
        } else if let to = to {
            dateWhere = "AND a.date <= '\(to)'"
        }

        let sql = """
            SELECT a.id AS acc_detail_id,
                   v.transaction_id, v.bank_date, v.pay_date,
                   CAST(v.net AS DECIMAL(10,2)) AS net,
                   v.student_name, v.cheque
            FROM tbl_accDetails a
            JOIN view_transaction_total v
              ON v.bank_date = DATE_FORMAT(a.date, '%y-%m-%d')
             AND v.pay_status = 2
             AND v.bank = 0
             AND CAST(v.net AS DECIMAL(10,2)) <= a.amount
             AND v.transaction_id NOT IN (SELECT transaction_id FROM income_transactions)
            WHERE a.acc_code = 4100
              AND a.id NOT IN (SELECT acc_detail_id FROM income_transactions)
              \(dateWhere)
            ORDER BY a.id, v.transaction_id
        """

        let rows = try await db.raw(SQLQueryString(sql)).all(decoding: BulkCandidateRow.self)

        // Group by acc_detail_id
        var result: [String: [CandidateTx]] = [:]
        for row in rows {
            let key = String(row.accDetailId)
            let tx = CandidateTx(
                transactionId: row.transactionId,
                bankDate: row.bankDate,
                payDate: row.payDate,
                net: row.net,
                studentName: row.studentName,
                cheque: row.cheque
            )
            result[key, default: []].append(tx)
        }
        return result
    }

    // MARK: – Get candidate transactions for an unlinked entry

    func getCandidates(req: Request) async throws -> [CandidateTx] {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "DB does not support SQL")
        }
        guard let entryId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest)
        }

        // Get the entry's date
        let entrySQL = """
            SELECT id, DATE_FORMAT(date, '%y-%m-%d') AS d, amount
            FROM tbl_accDetails WHERE id = \(entryId)
        """
        struct EntryInfo: Decodable { var id: Int; var d: String; var amount: Double }
        guard let entry = try await db.raw(SQLQueryString(entrySQL)).first(decoding: EntryInfo.self) else {
            throw Abort(.notFound)
        }

        // Get already-linked transaction IDs for this entry
        let linkedSQL = "SELECT transaction_id FROM income_transactions WHERE acc_detail_id = \(entryId)"
        struct TxIdRow: Decodable { var transactionId: Int; enum CodingKeys: String, CodingKey { case transactionId = "transaction_id" } }
        let linked = try await db.raw(SQLQueryString(linkedSQL)).all(decoding: TxIdRow.self)
        let linkedIds = linked.map { String($0.transactionId) }.joined(separator: ",")
        let excludeClause = linkedIds.isEmpty ? "" : "AND transaction_id NOT IN (\(linkedIds))"

        // Candidate: same bank_date, bank=0, not already linked to any acc entry
        let candidatesSQL = """
            SELECT v.transaction_id, v.bank_date, v.pay_date,
                   CAST(v.net AS DECIMAL(10,2)) AS net,
                   v.student_name, v.cheque
            FROM view_transaction_total v
            WHERE v.bank_date = '\(entry.d)'
              AND v.pay_status = 2
              AND v.bank = 0
              AND CAST(v.net AS DECIMAL(10,2)) <= \(entry.amount)
              \(excludeClause)
              AND v.transaction_id NOT IN (SELECT transaction_id FROM income_transactions)
            ORDER BY v.transaction_id
        """
        return try await db.raw(SQLQueryString(candidatesSQL)).all(decoding: CandidateTx.self)
    }

    // MARK: – Link entry to a transaction

    func linkEntry(req: Request) async throws -> HTTPStatus {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "DB does not support SQL")
        }
        guard let entryId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest)
        }
        let body = try req.content.decode(LinkRequest.self)
        let txId = body.transactionId

        let sql = "INSERT IGNORE INTO income_transactions (acc_detail_id, transaction_id) VALUES (\(entryId), \(txId))"
        try await db.raw(SQLQueryString(sql)).run()

        // Teach unknown bank payee → student fingerprint (default on)
        let teach = body.teachPayee ?? true
        if teach {
            struct EntryPayee: Decodable {
                var accName: String?
                var bankRef: String?
                enum CodingKeys: String, CodingKey {
                    case accName = "acc_name"
                    case bankRef = "bank_ref"
                }
            }
            struct TxMeta: Decodable {
                var studentId: Int?
                var studentName: String?
                enum CodingKeys: String, CodingKey {
                    case studentId = "student_id"
                    case studentName = "student_name"
                }
            }
            let entrySQL = """
                SELECT acc_name, bank_ref FROM tbl_accDetails WHERE id = \(entryId) LIMIT 1
                """
            let txSQL = """
                SELECT t.student_id, us.student_name
                FROM transactions t
                JOIN user_students us ON us.id = t.student_id
                WHERE t.id = \(txId) LIMIT 1
                """
            if let entry = try await db.raw(SQLQueryString(entrySQL)).all(decoding: EntryPayee.self).first,
               let meta = try await db.raw(SQLQueryString(txSQL)).all(decoding: TxMeta.self).first,
               let sid = meta.studentId {
                let payee = body.payeeName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let fromBank = entry.accName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let hint = [payee, fromBank, entry.bankRef]
                    .compactMap { $0 }
                    .first { !$0.isEmpty }
                if let hint {
                    _ = try? PayerFingerprintStore.learn(
                        studentId: sid,
                        studentName: meta.studentName,
                        transactionId: txId,
                        payeeName: hint,
                        extraHintText: entry.bankRef
                    )
                }
            }
        }

        return .ok
    }

    // MARK: – Unlink entry from a transaction

    func unlinkEntry(req: Request) async throws -> HTTPStatus {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "DB does not support SQL")
        }
        guard let entryId = req.parameters.get("id", as: Int.self),
              let txId    = req.parameters.get("transactionId", as: Int.self) else {
            throw Abort(.badRequest)
        }
        let sql = "DELETE FROM income_transactions WHERE acc_detail_id = \(entryId) AND transaction_id = \(txId)"
        try await db.raw(SQLQueryString(sql)).run()
        return .ok
    }

    // MARK: – Update income entry fields

    struct UpdateEntryRequest: Content {
        var date: String?
        var amount: Double?
        var payMethod: Int?
        var remarks: String?
        var refNo: String?
        enum CodingKeys: String, CodingKey {
            case date
            case amount
            case payMethod = "pay_method"
            case remarks = "Remarks"
            case refNo = "ref_no"
        }
    }

    func updateEntry(req: Request) async throws -> HTTPStatus {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "DB does not support SQL")
        }
        guard let entryId = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest, reason: "Invalid entry id")
        }
        let body = try req.content.decode(UpdateEntryRequest.self)

        var sets: [String] = []
        if let date = body.date {
            let pattern = #"^\d{4}-\d{2}-\d{2}$"#
            guard date.range(of: pattern, options: .regularExpression) != nil else {
                throw Abort(.badRequest, reason: "Invalid date format, use YYYY-MM-DD")
            }
            sets.append("date = '\(date)'")
        }
        if let amount = body.amount {
            guard amount >= 0 else { throw Abort(.badRequest, reason: "Amount must be non-negative") }
            sets.append("amount = \(amount)")
        }
        if let pm = body.payMethod {
            guard [0, 1, 2].contains(pm) else { throw Abort(.badRequest, reason: "Invalid pay_method") }
            sets.append("pay_method = \(pm)")
        }
        if let remarks = body.remarks {
            let safe = remarks.replacingOccurrences(of: "'", with: "''")
            sets.append("`Remarks` = '\(safe)'")
        }
        if let refNo = body.refNo {
            let safe = refNo.replacingOccurrences(of: "'", with: "''")
            sets.append("ref_no = '\(safe)'")
        }

        guard !sets.isEmpty else { return .noContent }

        let sql = "UPDATE tbl_accDetails SET \(sets.joined(separator: ", ")) WHERE id = \(entryId) AND acc_code = 4100"
        try await db.raw(SQLQueryString(sql)).run()
        return .noContent
    }

    // MARK: – Match deposit preview (bank Excel parse → invoice split)

    struct MatchDepositRequestItem: Content {
        var index: Int
        var date: String
        var amount: Double
        var accName: String?
        /// Full bank description / FPS text — used with student name + receipt photos.
        var bankRef: String?
        enum CodingKeys: String, CodingKey {
            case index
            case date
            case amount
            case accName = "acc_name"
            case bankRef = "bank_ref"
        }
    }

    struct MatchDepositInvoice: Content {
        var transactionId: Int
        var studentName: String?
        var net: Double
        var hasReceiptPhoto: Bool?
        enum CodingKeys: String, CodingKey {
            case transactionId = "transaction_id"
            case studentName = "student_name"
            case net
            case hasReceiptPhoto = "has_receipt_photo"
        }
    }

    struct MatchDepositResult: Content {
        var index: Int
        /// exact | multi | none | ambiguous
        var status: String
        var invoices: [MatchDepositInvoice]
        /// Same-day unlinked invoices (for manual payee pick when ambiguous/none).
        var candidates: [MatchDepositInvoice]?
        /// Ambiguous exact-sum combinations the user can choose (each is a set of invoices).
        var options: [[MatchDepositInvoice]]?
    }

    /// For each deposit: find a unique exact-sum set of same-day unpaid-link invoices.
    /// Processes in order and reserves matched invoice ids within the batch.
    /// Ambiguous cases are resolved with bank-statement name/FPS text + receipt photo presence.
    func matchDepositPreview(req: Request) async throws -> [MatchDepositResult] {
        guard let db = req.db as? SQLDatabase else {
            throw Abort(.internalServerError, reason: "DB does not support SQL")
        }
        let items = try req.content.decode([MatchDepositRequestItem].self)
        var reserved = Set<Int>()
        var results: [MatchDepositResult] = []

        for item in items {
            let dateYMD = item.date.trimmingCharacters(in: .whitespacesAndNewlines)
            guard dateYMD.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else {
                results.append(MatchDepositResult(index: item.index, status: "none", invoices: [], candidates: nil, options: nil))
                continue
            }
            let parts = dateYMD.split(separator: "-")
            let yy = String(parts[0]).suffix(2)
            let bankDateYY = "\(yy)-\(parts[1])-\(parts[2])"
            let amount = item.amount
            guard amount > 0 else {
                results.append(MatchDepositResult(index: item.index, status: "none", invoices: [], candidates: nil, options: nil))
                continue
            }

            let hintText = [item.accName, item.bankRef]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")

            let reservedList = reserved.map(String.init).joined(separator: ",")
            let excludeReserved = reserved.isEmpty ? "" : "AND v.transaction_id NOT IN (\(reservedList))"

            let candidatesSQL = """
                SELECT v.transaction_id, v.bank_date, v.pay_date,
                       CAST(v.net AS DECIMAL(10,2)) AS net,
                       v.student_name, v.cheque
                FROM view_transaction_total v
                WHERE v.bank_date = '\(bankDateYY)'
                  AND v.pay_status = 2
                  AND v.bank = 0
                  AND CAST(v.net AS DECIMAL(10,2)) <= \(amount) + 0.01
                  AND v.transaction_id NOT IN (SELECT transaction_id FROM income_transactions)
                  \(excludeReserved)
                ORDER BY v.transaction_id
                """
            let candidates = try await db.raw(SQLQueryString(candidatesSQL)).all(decoding: CandidateTx.self)
            // (transactionId, studentName, net)
            let usable = candidates.compactMap { c -> (Int, String, Double)? in
                guard let net = c.net, net > 0 else { return nil }
                return (c.transactionId, c.studentName ?? "", net)
            }

            func toInvoices(_ set: [(Int, String, Double)]) -> [MatchDepositInvoice] {
                set.map {
                    MatchDepositInvoice(
                        transactionId: $0.0,
                        studentName: $0.1,
                        net: $0.2,
                        hasReceiptPhoto: ReceiptPhotoStore.hasPhoto(transactionId: $0.0)
                    )
                }
            }

            func accept(_ set: [(Int, String, Double)], status: String) {
                for inv in set { reserved.insert(inv.0) }
                results.append(MatchDepositResult(
                    index: item.index,
                    status: status,
                    invoices: toInvoices(set),
                    candidates: nil,
                    options: nil
                ))
            }

            func needPick(
                status: String,
                candidates: [(Int, String, Double)],
                options: [[(Int, String, Double)]] = []
            ) {
                results.append(MatchDepositResult(
                    index: item.index,
                    status: status,
                    invoices: [],
                    candidates: toInvoices(candidates),
                    options: options.isEmpty ? nil : options.map { toInvoices($0) }
                ))
            }

            if usable.isEmpty {
                needPick(status: "none", candidates: [])
                continue
            }

            // Cap subset search; too many candidates → try photo/name resolve on singles only
            let exactSingles = usable.filter { abs($0.2 - amount) <= 0.01 }
            if exactSingles.count == 1 {
                accept(exactSingles, status: "exact")
                continue
            }
            if exactSingles.count > 1 {
                if let best = Self.uniqueBestOption(exactSingles.map { [$0] }, hintText: hintText)?.first {
                    accept([best], status: "exact")
                } else {
                    needPick(
                        status: "ambiguous",
                        candidates: exactSingles,
                        options: exactSingles.map { [$0] }
                    )
                }
                continue
            }

            if usable.count > 12 {
                needPick(status: "ambiguous", candidates: Array(usable.prefix(20)))
                continue
            }

            let subsets = Self.findExactSubsets(candidates: usable, target: amount, limit: 5)
            if subsets.isEmpty {
                needPick(status: "none", candidates: usable)
                continue
            }
            if subsets.count == 1 {
                let only = subsets[0]
                accept(only, status: only.count == 1 ? "exact" : "multi")
                continue
            }
            // Ambiguous subsets → resolve with bank statement text + receipt photos
            if let preferred = Self.uniqueBestOption(subsets, hintText: hintText) {
                accept(preferred, status: preferred.count == 1 ? "exact" : "multi")
            } else {
                let flat = Array(Set(subsets.flatMap { $0.map(\.0) })).compactMap { id in
                    usable.first { $0.0 == id }
                }
                needPick(status: "ambiguous", candidates: flat, options: subsets)
            }
        }
        return results
    }

    private static func nameScore(_ student: String, _ hintText: String?) -> Int {
        guard let raw = hintText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return 0 }
        let a = raw.uppercased()
        let b = student.uppercased()
        if b.isEmpty { return 0 }
        if a.contains(b) || b.contains(a) { return 4 }
        let aTokens = Set(a.split{ !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 })
        let bTokens = Set(b.split{ !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 2 })
        let overlap = aTokens.intersection(bTokens).count
        return overlap > 0 ? 1 + min(overlap, 3) : 0
    }

    private static func optionScore(_ set: [(Int, String, Double)], hintText: String?) -> Int {
        var score = 0
        for inv in set {
            score += nameScore(inv.1, hintText)
            // Payee fingerprints from receipt-photo OCR ↔ bank FPS text
            score += PayerFingerprintStore.bankHintScore(
                hintText: hintText,
                transactionId: inv.0,
                studentName: inv.1
            )
            if ReceiptPhotoStore.hasPhoto(transactionId: inv.0) {
                score += 3
            }
        }
        // Prefer fewer invoices when scores otherwise tie (more specific)
        score += max(0, 3 - set.count)
        return score
    }

    /// Pick unique best subset using bank-statement text + receipt photo presence.
    private static func uniqueBestOption(
        _ options: [[(Int, String, Double)]],
        hintText: String?
    ) -> [(Int, String, Double)]? {
        let scored = options.map { ($0, optionScore($0, hintText: hintText)) }
        guard let best = scored.map(\.1).max(), best > 0 else { return nil }
        let tops = scored.filter { $0.1 == best }
        return tops.count == 1 ? tops[0].0 : nil
    }

    /// Find up to `limit` subsets whose nets sum to target (±0.01).
    private static func findExactSubsets(
        candidates: [(Int, String, Double)],
        target: Double,
        limit: Int
    ) -> [[(Int, String, Double)]] {
        var found: [[(Int, String, Double)]] = []
        var current: [(Int, String, Double)] = []

        func dfs(_ start: Int, _ remaining: Double) {
            if found.count >= limit { return }
            if abs(remaining) <= 0.01 {
                if !current.isEmpty { found.append(current) }
                return
            }
            if remaining < -0.01 { return }
            guard start < candidates.count else { return }
            for i in start..<candidates.count {
                if found.count >= limit { return }
                let c = candidates[i]
                if c.2 > remaining + 0.01 { continue }
                current.append(c)
                dfs(i + 1, remaining - c.2)
                current.removeLast()
            }
        }
        dfs(0, target)
        return found
    }
}
