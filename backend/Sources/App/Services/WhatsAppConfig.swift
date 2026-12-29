import Vapor

/// Meta WhatsApp Cloud API credentials (from Meta Business / Developer Console).
struct WhatsAppConfig {
    var accessToken: String
    var phoneNumberId: String
    var apiVersion: String
    var templateName: String?
    var templateLanguage: String
    var allowSessionText: Bool
    var sendDelayMs: Int
    var testMode: Bool
    var testNumbers: Set<String>

    var isConfigured: Bool {
        !accessToken.isEmpty && !phoneNumberId.isEmpty
    }

    var graphBaseURL: String {
        "https://graph.facebook.com/\(apiVersion)"
    }

    static func load() -> WhatsAppConfig {
        let testRaw = Environment.get("WHATSAPP_TEST_NUMBERS") ?? ""
        let testNumbers = Set(
            testRaw
                .split(separator: ",")
                .compactMap { Self.normalizeRecipient(String($0)) }
        )
        return WhatsAppConfig(
            accessToken: Environment.get("WHATSAPP_ACCESS_TOKEN") ?? "",
            phoneNumberId: Environment.get("WHATSAPP_PHONE_NUMBER_ID") ?? "",
            apiVersion: Environment.get("WHATSAPP_API_VERSION") ?? "v21.0",
            templateName: Environment.get("WHATSAPP_TEMPLATE_NAME"),
            templateLanguage: Environment.get("WHATSAPP_TEMPLATE_LANGUAGE") ?? "zh_HK",
            allowSessionText: Environment.get("WHATSAPP_ALLOW_SESSION_TEXT")?.lowercased() == "true",
            sendDelayMs: Int(Environment.get("WHATSAPP_SEND_DELAY_MS") ?? "350") ?? 350,
            testMode: Environment.get("WHATSAPP_TEST_MODE")?.lowercased() == "true",
            testNumbers: testNumbers
        )
    }

    func assertCanSend(to rawPhone: String?) throws -> String {
        guard isConfigured else {
            throw Abort(.failedDependency, reason: "WhatsApp API not configured. Set WHATSAPP_ACCESS_TOKEN and WHATSAPP_PHONE_NUMBER_ID in .env")
        }
        guard let to = Self.normalizeRecipient(rawPhone), !to.isEmpty else {
            throw Abort(.badRequest, reason: "Student has no valid WhatsApp number")
        }
        if testMode, !testNumbers.isEmpty, !testNumbers.contains(to) {
            throw Abort(.badRequest, reason: "WHATSAPP_TEST_MODE: \(to) is not in WHATSAPP_TEST_NUMBERS")
        }
        return to
    }

    static func normalizeRecipient(_ input: String?) -> String? {
        guard var s = input?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        s = s.filter(\.isNumber)
        guard !s.isEmpty else { return nil }
        if s.count == 8, s.first == "5" || s.first == "6" || s.first == "9" {
            return "852" + s
        }
        return s
    }
}
