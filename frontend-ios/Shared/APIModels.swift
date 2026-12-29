import Foundation

struct APIModels {
  struct AuthResponse: Decodable {
    let id: Int
    let username: String
    let email: String?
    let role: String
    let token: String
  }

  struct SuggestItem: Decodable, Identifiable {
    var id: Int { studentId }
    let studentId: Int
    let studentName: String
    let reason: String
    let priority: Int
    let recentTransactionId: Int?
    let payeeNameCount: Int
    let tokenCount: Int
    let sampleCount: Int
    let enough: Bool
    let progressLabel: String
    enum CodingKeys: String, CodingKey {
      case studentId = "student_id"
      case studentName = "student_name"
      case reason, priority
      case recentTransactionId = "recent_transaction_id"
      case payeeNameCount = "payee_name_count"
      case tokenCount = "token_count"
      case sampleCount = "sample_count"
      case enough
      case progressLabel = "progress_label"
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      studentId = try c.decode(Int.self, forKey: .studentId)
      studentName = try c.decode(String.self, forKey: .studentName)
      reason = try c.decodeIfPresent(String.self, forKey: .reason) ?? ""
      priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 0
      recentTransactionId = try c.decodeIfPresent(Int.self, forKey: .recentTransactionId)
      payeeNameCount = try c.decodeIfPresent(Int.self, forKey: .payeeNameCount) ?? 0
      tokenCount = try c.decodeIfPresent(Int.self, forKey: .tokenCount) ?? 0
      sampleCount = try c.decodeIfPresent(Int.self, forKey: .sampleCount) ?? 0
      let decodedEnough = try c.decodeIfPresent(Bool.self, forKey: .enough) ?? false
      // Infer Enough when API omits fields (older NAS): ≥2 payees is enough to match.
      enough = decodedEnough || Self.inferredEnough(
        payeeNameCount: payeeNameCount,
        tokenCount: tokenCount,
        sampleCount: sampleCount
      )
      if let label = try c.decodeIfPresent(String.self, forKey: .progressLabel), !label.isEmpty {
        progressLabel = label
      } else if enough {
        progressLabel = "Enough (\(payeeNameCount) payees, \(sampleCount) photos)"
      } else {
        progressLabel = "Need more: \(payeeNameCount)/2 payees · \(sampleCount) photos"
      }
    }

    static func inferredEnough(payeeNameCount: Int, tokenCount: Int, sampleCount: Int) -> Bool {
      if payeeNameCount >= 2 && tokenCount >= 3 { return true }
      if sampleCount >= 3 && payeeNameCount >= 1 && tokenCount >= 3 { return true }
      // Older API often returns payee names without token/sample counts.
      if payeeNameCount >= 2 { return true }
      if sampleCount >= 3 && payeeNameCount >= 1 { return true }
      return false
    }

    init(
      studentId: Int,
      studentName: String,
      reason: String = "manual",
      priority: Int = 0,
      recentTransactionId: Int? = nil,
      payeeNameCount: Int = 0,
      tokenCount: Int = 0,
      sampleCount: Int = 0,
      enough: Bool = false,
      progressLabel: String = "Ready to train"
    ) {
      self.studentId = studentId
      self.studentName = studentName
      self.reason = reason
      self.priority = priority
      self.recentTransactionId = recentTransactionId
      self.payeeNameCount = payeeNameCount
      self.tokenCount = tokenCount
      self.sampleCount = sampleCount
      self.enough = enough
      self.progressLabel = progressLabel
    }
  }

  struct SuggestResponse: Decodable {
    let suggestions: [SuggestItem]
  }

  struct ParseResult: Codable {
    var payeeName: String?
    var bankRef: String?
    var amount: Double?
    var payDate: String?
    var bank: Int
    var receiverKind: String
    var tokens: [String]
    var ocrPreview: String
    enum CodingKeys: String, CodingKey {
      case payeeName = "payee_name"
      case bankRef = "bank_ref"
      case amount
      case payDate = "pay_date"
      case bank
      case receiverKind = "receiver_kind"
      case tokens
      case ocrPreview = "ocr_preview"
    }
  }

  struct LearnResult: Decodable {
    var ok: Bool
    var studentId: Int
    var payeeNames: [String]
    var payeeNameCount: Int
    var tokenCount: Int
    var sampleCount: Int
    var enough: Bool
    var progressLabel: String
    enum CodingKeys: String, CodingKey {
      case ok
      case studentId = "student_id"
      case payeeNames = "payee_names"
      case payeeNameCount = "payee_name_count"
      case tokenCount = "token_count"
      case sampleCount = "sample_count"
      case enough
      case progressLabel = "progress_label"
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
      studentId = try c.decode(Int.self, forKey: .studentId)
      payeeNames = try c.decodeIfPresent([String].self, forKey: .payeeNames) ?? []
      payeeNameCount = try c.decodeIfPresent(Int.self, forKey: .payeeNameCount) ?? payeeNames.count
      tokenCount = try c.decodeIfPresent(Int.self, forKey: .tokenCount) ?? 0
      sampleCount = try c.decodeIfPresent(Int.self, forKey: .sampleCount) ?? 0
      let decodedEnough = try c.decodeIfPresent(Bool.self, forKey: .enough) ?? false
      enough = decodedEnough || SuggestItem.inferredEnough(
        payeeNameCount: payeeNameCount,
        tokenCount: tokenCount,
        sampleCount: sampleCount
      )
      if let label = try c.decodeIfPresent(String.self, forKey: .progressLabel), !label.isEmpty {
        progressLabel = label
      } else if enough {
        progressLabel = "Enough (\(payeeNameCount) payees, \(sampleCount) photos)"
      } else {
        progressLabel = "Need more: \(payeeNameCount)/2 payees · \(sampleCount) photos"
      }
    }
  }

  struct MatchCandidate: Decodable, Identifiable {
    var id: Int { transactionId }
    let transactionId: Int
    let studentId: Int
    let studentName: String
    let classList: String?
    let net: Int?
    let payStatus: Int
    let bank: Int?
    let payDate: String?
    let month: String?
    let score: Int
    let reasons: [String]
    let hasReceiptPhoto: Bool
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case studentId = "student_id"
      case studentName = "student_name"
      case classList = "class"
      case net
      case payStatus = "pay_status"
      case bank
      case payDate = "pay_date"
      case month
      case score, reasons
      case hasReceiptPhoto = "has_receipt_photo"
    }
  }

  struct MatchPhotoResponse: Decodable {
    let parse: ParseResult
    let candidates: [MatchCandidate]
    let suggestedTransactionIds: [Int]
    enum CodingKeys: String, CodingKey {
      case parse, candidates
      case suggestedTransactionIds = "suggested_transaction_ids"
    }

    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      parse = try c.decode(ParseResult.self, forKey: .parse)
      candidates = try c.decode([MatchCandidate].self, forKey: .candidates)
      suggestedTransactionIds = try c.decodeIfPresent([Int].self, forKey: .suggestedTransactionIds) ?? []
    }
  }

  struct BatchPaymentItem: Encodable {
    let transactionId: Int
    let payDate: String
    let payType: Int
    let cheque: String?
    let bank: Int?
    let bankDate: String?
    let remarks: String?
    let minus: Double?
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case payDate = "pay_date"
      case payType = "pay_type"
      case cheque, bank
      case bankDate = "bank_date"
      case remarks, minus
    }
  }

  struct BatchPaymentRequest: Encodable {
    let bank: Int?
    /// true = mark paid (cash→2, cheque→1); false = save fields only, keep pay_status.
    let markPaid: Bool?
    let items: [BatchPaymentItem]
    enum CodingKeys: String, CodingKey {
      case bank
      case markPaid = "mark_paid"
      case items
    }
  }

  struct BatchPaymentResult: Decodable {
    let updated: Int
  }

  struct PrintPortalResult: Decodable {
    let ok: Bool
    let message: String?
    let error: String?
    let jobId: Int?
    enum CodingKeys: String, CodingKey {
      case ok, message, error
      case jobId = "job_id"
    }
  }

  /// GET /invoices/:id/send-info — WhatsApp message + links (web Send Invoices).
  struct InvoiceSendInfo: Decodable {
    let transactionId: Int
    let studentName: String
    let whatsapp: String?
    let message: String
    let waAppLink: String?
    let waWebLink: String?
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case studentName = "student_name"
      case whatsapp, message
      case waAppLink = "wa_app_link"
      case waWebLink = "wa_web_link"
    }
  }

  /// Row from GET /api/v1/payments (web Payments page).
  struct PaymentRow: Decodable, Identifiable {
    var id: Int { transactionId }
    let transactionId: Int
    let studentId: Int
    let studentName: String
    let classList: String?
    let net: Int?
    let minus: Double?
    let payStatus: Int
    let payType: Int
    let payDate: String?
    let bank: Int?
    let remarks: String?
    let month: String?
    let hasReceiptPhoto: Bool
    enum CodingKeys: String, CodingKey {
      case transactionId = "transaction_id"
      case studentId = "student_id"
      case studentName = "student_name"
      case classList = "class"
      case net, minus
      case payStatus = "pay_status"
      case payType = "pay_type"
      case payDate = "pay_date"
      case bank, remarks, month
      case hasReceiptPhoto = "has_receipt_photo"
    }
  }

  struct PaymentListResponse: Decodable {
    let payments: [PaymentRow]
    let defaultPayDate: String?
    enum CodingKeys: String, CodingKey {
      case payments
      case defaultPayDate = "default_pay_date"
    }
  }

  struct StudentHit: Decodable, Identifiable {
    let id: Int
    let studentName: String
    let chiName: String?
    enum CodingKeys: String, CodingKey {
      case id
      case studentName = "student_name"
      case chiName = "chi_name"
    }
  }

  struct StudentListResponse: Decodable {
    let students: [StudentHit]
  }
}
