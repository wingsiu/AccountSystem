import Vapor
import Fluent
import FluentMySQLDriver
import JWT
import NIOCore
import NIOSSL
import SQLKit

// configures your application
public func configure(_ app: Application) throws {
    // Serve React build from Public/ (NAS Docker + local)
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory, defaultFile: "index.html"))

    // Bank Excel bulk import + match preview can exceed Vapor's default (~16KB)
    app.routes.defaultMaxBodySize = "25mb"

    // Enable CORS for frontend communication
    app.middleware.use(SimpleCORSMiddleware())

    if tlsSkipVerifyEnabled() {
        configureInsecureOutboundTLS(on: app)
    }

    // Configure MySQL database
    let dbHost = Environment.get("DB_HOST") ?? "localhost"
    let dbPort = Int(Environment.get("DB_PORT") ?? "3306") ?? 3306
    let dbUser = Environment.get("DB_USER") ?? "root"
    let dbPassword = Environment.get("DB_PASSWORD") ?? ""
    let dbName = Environment.get("DB_NAME") ?? "accountsystem"

    app.databases.use(DatabaseConfigurationFactory.mysql(
        hostname: dbHost,
        port: dbPort,
        username: dbUser,
        password: dbPassword,
        database: dbName,
        tlsConfiguration: mysqlTLSConfiguration(),
        maxConnectionsPerEventLoop: 8,
        connectionPoolTimeout: .seconds(60),
        pruneInterval: .seconds(60),
        maxIdleTimeBeforePruning: .seconds(45),
        sqlLogLevel: nil
    ), as: .mysql)

    // Keep-alive: ping DB every 30 s so remote MySQL doesn't hand us dead sockets.
    app.lifecycle.use(DatabaseKeepalive())

    try? ReceiptPhotoStore.ensureDirectory()

    let jwtSecret = Environment.get("JWT_SECRET") ?? "dev_only_change_me"
    app.jwt.signers.use(.hs256(key: jwtSecret))

    // This project now runs against existing external tables
    // (`mst_account`, `tbl_accDetails`) and should not auto-create legacy schema.

    // register routes
    try routes(app)
}

// MARK: - TLS (macOS / remote DB often fails CERTIFICATE_VERIFY_FAILED)

/// Set `TLS_SKIP_VERIFY=true` in `.env` for local dev when MySQL or HTTPS APIs fail SSL verify.
private func tlsSkipVerifyEnabled() -> Bool {
    let v = Environment.get("TLS_SKIP_VERIFY")?.lowercased() ?? ""
    return v == "true" || v == "1" || v == "yes"
}

private func mysqlTLSConfiguration() -> TLSConfiguration? {
    if Environment.get("DB_TLS")?.lowercased() == "off" {
        return nil
    }
    var tls = TLSConfiguration.makeClientConfiguration()
    if tlsSkipVerifyEnabled() {
        tls.certificateVerification = .none
    }
    return tls
}

private func configureInsecureOutboundTLS(on app: Application) {
    var tls = TLSConfiguration.makeClientConfiguration()
    tls.certificateVerification = .none
    app.http.client.configuration = .init(tlsConfiguration: tls)
}

// MARK: – DB keep-alive
// Pings the database every 60 s to prevent MySQL from closing idle connections
// (default wait_timeout is 8 h but remote servers often use a shorter value).
private final class DatabaseKeepalive: LifecycleHandler {
    func didBoot(_ app: Application) throws {
        let el = app.eventLoopGroup.next()
        el.scheduleRepeatedAsyncTask(initialDelay: .seconds(30), delay: .seconds(30)) { _ in
            guard let sql = app.db as? any SQLDatabase else {
                return el.makeSucceededFuture(())
            }
            struct PingRow: Decodable { let ok: Int }
            return sql.raw(SQLQueryString("SELECT 1 AS ok"))
                .all(decoding: PingRow.self)
                .map { _ in () }
                .recover { _ in () }
        }
    }
}
