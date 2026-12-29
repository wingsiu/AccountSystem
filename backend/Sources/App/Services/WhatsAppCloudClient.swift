import Vapor

struct WhatsAppCloudClient {
    let config: WhatsAppConfig
    let client: Client

    struct SendResult {
        var messageId: String?
        var mode: String
    }

    // MARK: - Graph payloads

    private struct GraphMessageResponse: Decodable {
        var messages: [GraphSentMessage]?
    }

    private struct GraphSentMessage: Decodable {
        var id: String?
    }

    private struct GraphMediaResponse: Decodable {
        var id: String?
    }

    private struct GraphErrorResponse: Decodable {
        var error: GraphErrorBody?
    }

    private struct GraphErrorBody: Decodable {
        var message: String?
        var type: String?
        var code: Int?
    }

    // MARK: - Public API

    func sendInvoice(
        to rawPhone: String?,
        body: String,
        templateParams: [String],
        attachPdf: Bool,
        pdfData: Data?,
        pdfFilename: String
    ) async throws -> SendResult {
        let to = try config.assertCanSend(to: rawPhone)

        if let templateName = config.templateName, !templateName.isEmpty {
            let result = try await sendTemplate(
                to: to,
                templateName: templateName,
                language: config.templateLanguage,
                bodyParameters: templateParams
            )
            if attachPdf, let pdfData, !pdfData.isEmpty {
                let mediaId = try await uploadMedia(data: pdfData, filename: pdfFilename, mimeType: "application/pdf")
                _ = try await sendDocument(to: to, mediaId: mediaId, caption: "Invoice \(pdfFilename)")
            }
            return result
        }

        guard config.allowSessionText else {
            throw Abort(
                .failedDependency,
                reason: "Set WHATSAPP_TEMPLATE_NAME (approved Meta template) or WHATSAPP_ALLOW_SESSION_TEXT=true for session messages within 24h."
            )
        }

        if attachPdf, let pdfData, !pdfData.isEmpty {
            let mediaId = try await uploadMedia(data: pdfData, filename: pdfFilename, mimeType: "application/pdf")
            let doc = try await sendDocument(to: to, mediaId: mediaId, caption: body)
            return doc
        }

        return try await sendText(to: to, body: body)
    }

    func sendText(to: String, body: String) async throws -> SendResult {
        let url = URI(string: "\(config.graphBaseURL)/\(config.phoneNumberId)/messages")
        let payload: [String: Any] = [
            "messaging_product": "whatsapp",
            "recipient_type": "individual",
            "to": to,
            "type": "text",
            "text": ["preview_url": false, "body": body],
        ]
        let response = try await postJSON(url: url, payload: payload)
        return SendResult(messageId: response.messages?.first?.id, mode: "session_text")
    }

    func sendTemplate(
        to: String,
        templateName: String,
        language: String,
        bodyParameters: [String]
    ) async throws -> SendResult {
        let parameters = bodyParameters.map { ["type": "text", "text": $0] }
        let components: [[String: Any]] = [
            ["type": "body", "parameters": parameters],
        ]
        let template: [String: Any] = [
            "name": templateName,
            "language": ["code": language],
            "components": components,
        ]
        let url = URI(string: "\(config.graphBaseURL)/\(config.phoneNumberId)/messages")
        let payload: [String: Any] = [
            "messaging_product": "whatsapp",
            "to": to,
            "type": "template",
            "template": template,
        ]
        let response = try await postJSON(url: url, payload: payload)
        return SendResult(messageId: response.messages?.first?.id, mode: "template")
    }

    func uploadMedia(data: Data, filename: String, mimeType: String) async throws -> String {
        let url = URI(string: "\(config.graphBaseURL)/\(config.phoneNumberId)/media")
        let boundary = "----VaporWhatsApp\(UUID().uuidString)"
        var body = Data()
        func append(_ s: String) { body.append(Data(s.utf8)) }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"messaging_product\"\r\n\r\n")
        append("whatsapp\r\n")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"type\"\r\n\r\n")
        append("\(mimeType)\r\n")
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        append("\r\n--\(boundary)--\r\n")

        var headers = HTTPHeaders()
        headers.add(name: .authorization, value: "Bearer \(config.accessToken)")
        headers.add(name: .contentType, value: "multipart/form-data; boundary=\(boundary)")

        let response = try await client.post(url) { req in
            req.headers = headers
            req.body = .init(data: body)
        }
        if response.status.code >= 400 {
            try throwGraphError(response: response)
        }
        let decoded = try response.content.decode(GraphMediaResponse.self)
        guard let id = decoded.id else {
            throw Abort(.badGateway, reason: "WhatsApp media upload returned no id")
        }
        return id
    }

    func sendDocument(to: String, mediaId: String, caption: String) async throws -> SendResult {
        let url = URI(string: "\(config.graphBaseURL)/\(config.phoneNumberId)/messages")
        let payload: [String: Any] = [
            "messaging_product": "whatsapp",
            "to": to,
            "type": "document",
            "document": [
                "id": mediaId,
                "caption": String(caption.prefix(1024)),
            ],
        ]
        let response = try await postJSON(url: url, payload: payload)
        return SendResult(messageId: response.messages?.first?.id, mode: "document")
    }

    // MARK: - HTTP helpers

    private func postJSON(url: URI, payload: [String: Any]) async throws -> GraphMessageResponse {
        let data = try JSONSerialization.data(withJSONObject: payload)
        var headers = HTTPHeaders()
        headers.add(name: .contentType, value: "application/json")
        headers.add(name: .authorization, value: "Bearer \(config.accessToken)")

        let response = try await client.post(url) { req in
            req.headers = headers
            req.body = .init(data: data)
        }
        if response.status.code >= 400 {
            try throwGraphError(response: response)
        }
        return try response.content.decode(GraphMessageResponse.self)
    }

    private func throwGraphError(response: ClientResponse) throws -> Never {
        if let err = try? response.content.decode(GraphErrorResponse.self),
           let msg = err.error?.message {
            throw Abort(.badGateway, reason: "WhatsApp API: \(msg)")
        }
        throw Abort(.badGateway, reason: "WhatsApp API error (HTTP \(response.status.code))")
    }
}
