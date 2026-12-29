import Foundation
import Vapor

/// Proxy print jobs to synology-print-portal (IPP → Epson). Credentials stay server-side.
struct PrintPortalController {
  struct PrintForm: Content {
    var file: File
    var preset: String?
    var colorMode: String?
    var copies: Int?

    enum CodingKeys: String, CodingKey {
      case file
      case preset
      case colorMode = "color_mode"
      case copies
    }
  }

  struct PrintResult: Content {
    var ok: Bool
    var message: String?
    var error: String?
    var jobId: Int?
    enum CodingKeys: String, CodingKey {
      case ok
      case message
      case error
      case jobId = "job_id"
    }
  }

  func print(req: Request) async throws -> PrintResult {
    let form = try req.content.decode(PrintForm.self)
    let base = (Environment.get("PRINT_PORTAL_URL") ?? "http://ans4u.myds.me:8088")
      .trimmingCharacters(in: .whitespacesAndNewlines)
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let user = Environment.get("PRINT_PORTAL_USERNAME") ?? "print"
    let pass = Environment.get("PRINT_PORTAL_PASSWORD") ?? Environment.get("PRINT_PASSWORD") ?? ""
    guard !pass.isEmpty else {
      throw Abort(
        .serviceUnavailable,
        reason: "PRINT_PORTAL_PASSWORD not configured on server"
      )
    }

    let preset = form.preset ?? "plain_a5l"
    let colorMode = form.colorMode ?? "monochrome"
    let copies = form.copies ?? 1
    let filename = form.file.filename.isEmpty ? "print.pdf" : form.file.filename
    let fileData = Data(buffer: form.file.data)
    guard !fileData.isEmpty else {
      throw Abort(.badRequest, reason: "Empty file")
    }

    let boundary = "Boundary-\(UUID().uuidString)"
    var body = Data()
    func append(_ s: String) {
      body.append(Data(s.utf8))
    }
    append("--\(boundary)\r\n")
    append("Content-Disposition: form-data; name=\"preset\"\r\n\r\n")
    append("\(preset)\r\n")
    append("--\(boundary)\r\n")
    append("Content-Disposition: form-data; name=\"color_mode\"\r\n\r\n")
    append("\(colorMode)\r\n")
    append("--\(boundary)\r\n")
    append("Content-Disposition: form-data; name=\"copies\"\r\n\r\n")
    append("\(copies)\r\n")
    append("--\(boundary)\r\n")
    append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n")
    append("Content-Type: application/octet-stream\r\n\r\n")
    body.append(fileData)
    append("\r\n--\(boundary)--\r\n")

    let creds = Data("\(user):\(pass)".utf8).base64EncodedString()
    let uri = URI(string: "\(base)/api/print")
    let maxAttempts = 4

    for attempt in 1...maxAttempts {
      let response = try await req.client.post(uri) { outbound in
        outbound.headers.add(name: .authorization, value: "Basic \(creds)")
        outbound.headers.add(
          name: .contentType,
          value: "multipart/form-data; boundary=\(boundary)"
        )
        outbound.body = ByteBuffer(data: body)
      }

      let status = response.status
      let payload = response.body.flatMap { buffer in
        buffer.getData(at: 0, length: buffer.readableBytes)
      } ?? Data()

      if let decoded = try? JSONDecoder().decode(PrintResult.self, from: payload) {
        if decoded.ok {
          return decoded
        }
        let err = decoded.error ?? "Print portal rejected job"
        if attempt < maxAttempts, Self.isPrinterBusy(err) {
          try await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
          continue
        }
        throw Abort(.badRequest, reason: err)
      }

      let text = String(data: payload, encoding: .utf8) ?? ""
      if status.code >= 400 {
        if attempt < maxAttempts, Self.isPrinterBusy(text) {
          try await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
          continue
        }
        throw Abort(.badRequest, reason: text.isEmpty ? "Print portal error \(status.code)" : text)
      }
      return PrintResult(ok: true, message: "Sent to printer", error: nil, jobId: nil)
    }

    throw Abort(.badRequest, reason: "Print portal busy after retries")
  }

  private static func isPrinterBusy(_ message: String) -> Bool {
    let lower = message.lowercased()
    return lower.contains("busy") || lower.contains("server-error-busy")
  }
}
