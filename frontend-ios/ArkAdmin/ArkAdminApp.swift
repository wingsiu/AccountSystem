import SwiftUI

@main
struct ArkAdminApp: App {
  @StateObject private var session = SessionStore()

  var body: some Scene {
    WindowGroup {
      RootView()
        .environmentObject(session)
        .onOpenURL { url in
          guard url.scheme == "arkadmin" else { return }
          SharedSettings.flush()
          let host = (url.host ?? url.path.replacingOccurrences(of: "/", with: "")).lowercased()
          if host == "match" {
            NotificationCenter.default.post(name: .arkAdminOpenMatch, object: nil)
          } else {
            NotificationCenter.default.post(name: .arkAdminOpenTrain, object: nil)
          }
        }
    }
  }
}

extension Notification.Name {
  static let arkAdminOpenTrain = Notification.Name("arkAdminOpenTrain")
  static let arkAdminOpenMatch = Notification.Name("arkAdminOpenMatch")
}
