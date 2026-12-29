import Foundation
import Vapor

/// Legacy ark invoice PDF via `scripts/ark-invoice-pdf.js` (fluentreports — same as old ark).
enum LegacyInvoicePDFService {
    static func isAvailable() -> Bool {
        guard let script = scriptPath() else { return false }
        let scriptsDir = (script as NSString).deletingLastPathComponent
        let pdfkit = "\(scriptsDir)/node_modules/pdfkit/package.json"
        if FileManager.default.fileExists(atPath: pdfkit) { return true }
        let fluent = "\(scriptsDir)/node_modules/fluentreports/lib/fluentReports.js"
        return FileManager.default.fileExists(atPath: fluent)
    }

    static func generate(transactionId: Int, issuedBy: String = "Ark Education") throws -> Data {
        guard let script = scriptPath() else {
            throw Abort(.internalServerError, reason: "Missing scripts/ark-invoice-pdf.js")
        }
        guard isAvailable() else {
            throw Abort(.internalServerError, reason: "Missing fluentreports — run: cd scripts && npm install")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["node", script, String(transactionId)]
        process.environment = buildEnv(issuedBy: issuedBy)

        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        process.waitUntilExit()

        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""

        guard process.terminationStatus == 0, !data.isEmpty else {
            let msg = errText.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = msg.isEmpty ? "exit \(process.terminationStatus)" : msg
            throw Abort(.internalServerError, reason: "Legacy PDF failed: \(detail)")
        }

        guard data.starts(with: [0x25, 0x50, 0x44, 0x46]) else {
            throw Abort(.internalServerError, reason: "Legacy PDF generator returned invalid data")
        }
        return data
    }

    private static func buildEnv(issuedBy: String) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["INVOICE_ISSUED_BY"] = issuedBy
        env["ARK_HOME"] = arkHomePath()
        if let scriptsDir = scriptPath().map({ ($0 as NSString).deletingLastPathComponent }) {
            env["ARK_SCRIPTS_DIR"] = scriptsDir
        }
        for key in ["DB_HOST", "DB_PORT", "DB_USER", "DB_PASSWORD", "DB_NAME", "DB_TLS"] {
            if let v = Environment.get(key) {
                env[key] = v
            }
        }
        if let enhanced = Environment.get("INVOICE_PDF_ENHANCED"), !enhanced.isEmpty {
            env["INVOICE_PDF_ENHANCED"] = enhanced
        }
        return env
    }

    static func pdfSourceLabel() -> String {
        let on = Environment.get("INVOICE_PDF_ENHANCED")?.lowercased() == "true"
        return on ? "ark-enhanced-pdf" : "ark-legacy-pdf"
    }

    private static func arkHomePath() -> String {
        if let h = Environment.get("ARK_HOME"), !h.isEmpty { return h }
        return "\(NSHomeDirectory())/Dropbox/Ark Education/ark"
    }

    private static func bundledFluentPath() -> String {
        let scripts = scriptPath().map { ($0 as NSString).deletingLastPathComponent } ?? "scripts"
        return "\(scripts)/node_modules/fluentreports"
    }

    static func scriptPath() -> String? {
        if let configured = Environment.get("ARK_INVOICE_PDF_SCRIPT"),
           !configured.isEmpty,
           FileManager.default.fileExists(atPath: configured) {
            return configured
        }
        let cwd = FileManager.default.currentDirectoryPath
        let candidates = [
            "\(cwd)/scripts/ark-invoice-pdf.js",
            "\(cwd)/../scripts/ark-invoice-pdf.js",
            "\(cwd)/../../scripts/ark-invoice-pdf.js",
        ]
        if let hit = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            return hit
        }
        // Xcode / swift run from backend/
        let repoRoot = (cwd as NSString).deletingLastPathComponent
        let fromRepo = "\(repoRoot)/scripts/ark-invoice-pdf.js"
        if FileManager.default.fileExists(atPath: fromRepo) {
            return fromRepo
        }
        return nil
    }
}
