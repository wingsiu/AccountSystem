import Vapor

func routes(_ app: Application) throws {
    // Health check
    struct HealthResponse: Content {
        var status: String
        var receiptPhotosDir: String
        var receiptPhotosCount: Int
        enum CodingKeys: String, CodingKey {
            case status
            case receiptPhotosDir = "receipt_photos_dir"
            case receiptPhotosCount = "receipt_photos_count"
        }
    }
    app.get("health") { _ in
        HealthResponse(
            status: "ok",
            receiptPhotosDir: ReceiptPhotoStore.directory().path,
            receiptPhotosCount: ReceiptPhotoStore.indexedPhotoCount()
        )
    }

    // API v1 routes
    let v1 = app.grouped("api", "v1")
    let readProtected = v1.grouped(RequireReadRoleMiddleware())
    let writeProtected = v1.grouped(RequireWriteRoleMiddleware())
    
    // Auth routes
    let authController = AuthController()
    v1.post("auth", "register", use: authController.register)
    v1.post("auth", "login", use: authController.login)
    
    // User routes
    let userController = UserController()
    readProtected.get("users", ":id", use: userController.getUser)
    writeProtected.put("users", ":id", use: userController.updateUser)

    // Fiscal year routes
    let fiscalYearController = FiscalYearController()
    readProtected.get("fiscal-years", use: fiscalYearController.listFiscalYears)
    
    // Account routes
    let accountController = AccountController()
    readProtected.get("accounts", use: accountController.listAccounts)
    writeProtected.post("accounts", use: accountController.createAccount)
    writeProtected.put("accounts", ":id", use: accountController.updateAccount)
    readProtected.get("accounts", ":id", use: accountController.getAccount)
    
    // Transaction routes
    let transactionController = TransactionController()
    readProtected.get("transactions", use: transactionController.listTransactions)
    writeProtected.post("transactions", use: transactionController.createTransaction)
    writeProtected.on(.POST, "transactions", "bulk", body: .collect(maxSize: "25mb"), use: transactionController.bulkCreateTransactions)
    writeProtected.on(.POST, "transactions", "preview-receipt-refs", body: .collect(maxSize: "10mb"), use: transactionController.previewReceiptRefs)
    writeProtected.post("transactions", "backfill-receipt-refs", use: transactionController.backfillReceiptRefs)
    writeProtected.put("transactions", ":id", use: transactionController.updateTransaction)
    writeProtected.delete("transactions", ":id", use: transactionController.deleteTransaction)

    // Income entry routes
    let incomeController = IncomeController()
    writeProtected.put("income-entries", ":id", use: incomeController.updateEntry)
    try readProtected.register(collection: incomeController)

    let fingerprintController = PayerFingerprintController()
    writeProtected.post("payer-fingerprints", "learn", use: fingerprintController.learn)
    writeProtected.post("payer-fingerprints", "reset", use: fingerprintController.reset)
    readProtected.get("payer-fingerprints", "progress", use: fingerprintController.progress)
    readProtected.get("payer-fingerprints", "suggest", use: fingerprintController.suggest)
    writeProtected.on(
      .POST,
      "payer-fingerprints",
      "parse-photo",
      body: .collect(maxSize: "20mb"),
      use: fingerprintController.parsePhoto
    )

    // Report routes
    try readProtected.register(collection: ReportController())

    // Student billing (ark invoices)
    let billingController = BillingController()
    readProtected.get("billing", "preview", use: billingController.preview)
    writeProtected.post("billing", "confirm", use: billingController.confirm)

    // Send invoices (manual WA + PDF). Phase 4 Meta API routes commented out — see docs/WHATSAPP_PHASE4.md
    let invoiceSendController = InvoiceSendController()
    readProtected.get("invoices", "send-queue", use: invoiceSendController.sendQueue)
    readProtected.get("invoices", ":id", "send-info", use: invoiceSendController.invoiceSendInfo)
    readProtected.get("invoices", ":id", "pdf", use: invoiceSendController.downloadInvoicePDF)
    writeProtected.post("invoices", "batch-mark-sent", use: invoiceSendController.batchMarkSent)
    writeProtected.post("invoices", "apply-early-bird", use: invoiceSendController.applyEarlyBird)
    writeProtected.post("invoices", ":id", "mark-sent", use: invoiceSendController.markSent)
    // Phase 4 (on hold):
    // readProtected.get("invoices", "whatsapp-status", use: invoiceSendController.whatsappStatus)
    // writeProtected.post("invoices", "batch-send-whatsapp", use: invoiceSendController.batchSendInvoiceWhatsApp)
    // writeProtected.post("invoices", ":id", "send-whatsapp", use: invoiceSendController.sendInvoiceWhatsApp)

    // Students / WhatsApp directory (Phase 3)
    let studentsController = StudentsController()
    readProtected.get("students", "schools", use: studentsController.schools)
    readProtected.get("students", use: studentsController.list)
    writeProtected.post("students", use: studentsController.create)
    writeProtected.post("students", "batch", use: studentsController.batchUpdate)
    readProtected.post("students", ":id", "preview-phone", use: studentsController.previewPhone)
    writeProtected.put("students", ":id", use: studentsController.update)

    // Classes (ark legacy)
    let classesController = ClassesController()
    readProtected.get("classes", "teachers", use: classesController.teachers)
    readProtected.get("classes", "subjects", use: classesController.subjects)
    readProtected.get("classes", use: classesController.list)
    readProtected.get("classes", ":id", "students", "candidates", use: classesController.studentCandidates)
    readProtected.get("classes", ":id", "students", use: classesController.listStudents)
    readProtected.get("classes", ":id", "lessons", use: classesController.listLessons)
    readProtected.get("classes", ":id", use: classesController.get)
    writeProtected.post("classes", use: classesController.create)
    writeProtected.put("classes", ":id", use: classesController.update)
    writeProtected.post("classes", ":id", "promote", use: classesController.promote)
    writeProtected.post("classes", ":id", "students", use: classesController.addStudents)
    writeProtected.put("classes", ":id", "students", ":studentId", use: classesController.updateStudentStatus)
    writeProtected.post("classes", ":id", "lessons", "enrol-students", use: classesController.enrolLessonStudents)
    writeProtected.post("classes", ":id", "lessons", use: classesController.createLessons)

    // Payments (ark Payments)
    let paymentController = PaymentController()
    readProtected.get("payments", use: paymentController.list)
    readProtected.get("payments", "default-pay-types", use: paymentController.defaultPayTypes)
    writeProtected.on(
      .POST,
      "payments",
      "match-photo",
      body: .collect(maxSize: "20mb"),
      use: paymentController.matchPhoto
    )
    writeProtected.post("payments", "batch-update", use: paymentController.batchUpdate)
    writeProtected.on(.POST, "payments", ":id", "receipt-photo", body: .collect(maxSize: "20mb"), use: paymentController.uploadReceiptPhoto)
    writeProtected.delete("payments", ":id", "receipt-photo", use: paymentController.deleteReceiptPhoto)
    readProtected.get("payments", ":id", "receipt-photo", use: paymentController.downloadReceiptPhoto)

    // Receipt backfill (local Mac folder + OCR manifest)
    let backfillController = ReceiptBackfillController()
    readProtected.get("receipt-backfill", "status", use: backfillController.status)
    readProtected.get("receipt-backfill", "manifest", use: backfillController.getManifest)
    readProtected.get("receipt-backfill", "image", use: backfillController.getImage)
    writeProtected.post("receipt-backfill", "confirm", use: backfillController.confirm)

    // Print portal proxy (synology-print-portal → Epson IPP)
    let printPortalController = PrintPortalController()
    writeProtected.on(
      .POST,
      "print-portal",
      "print",
      body: .collect(maxSize: "25mb"),
      use: printPortalController.print
    )
}
