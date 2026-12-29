import Foundation

enum WhatsAppLinkBuilder {
    struct Links {
        var app: String
        var web: String
    }

    /// Desktop/mobile app deep link + wa.me fallback (browser / phone).
    static func build(phone: String?, message: String) -> Links? {
        guard let digits = StudentsController.normalizeHKPhone(phone) else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
        let encoded = message.addingPercentEncoding(withAllowedCharacters: allowed) ?? message
        return Links(
            app: "whatsapp://send?phone=\(digits)&text=\(encoded)",
            web: "https://wa.me/\(digits)?text=\(encoded)"
        )
    }
}
