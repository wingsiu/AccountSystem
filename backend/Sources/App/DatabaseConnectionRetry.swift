import Foundation
import Vapor

/// Retries once when MySQL closes an idle pooled connection (errno 54 / connection reset).
enum DatabaseConnectionRetry {
    static func isStaleConnectionError(_ error: Error) -> Bool {
        let msg = String(describing: error).lowercased()
        if msg.contains("connection reset") { return true }
        if msg.contains("errno: 54") { return true }
        if msg.contains("errno: 57") { return true } // socket not connected
        if msg.contains("lost connection") { return true }
        if msg.contains("broken pipe") { return true }
        if msg.contains("server has gone away") { return true }
        return false
    }

    static func run<T>(
        maxAttempts: Int = 2,
        _ operation: () async throws -> T
    ) async throws -> T {
        var last: Error?
        for attempt in 1 ... maxAttempts {
            do {
                return try await operation()
            } catch {
                last = error
                guard attempt < maxAttempts, isStaleConnectionError(error) else {
                    throw error
                }
                try await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        throw last ?? Abort(.internalServerError, reason: "Database retry failed")
    }
}
