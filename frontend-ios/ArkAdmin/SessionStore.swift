import Foundation
import Combine

@MainActor
final class SessionStore: ObservableObject {
  @Published var isLoggedIn: Bool
  @Published var username: String
  @Published var statusMessage: String = ""

  let api = APIClient()
  private var sessionExpiredObserver: NSObjectProtocol?

  init() {
    username = SharedSettings.username
    isLoggedIn = !SharedSettings.token.isEmpty
    sessionExpiredObserver = NotificationCenter.default.addObserver(
      forName: .arkAdminSessionExpired,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.handleSessionExpired()
      }
    }
  }

  deinit {
    if let sessionExpiredObserver {
      NotificationCenter.default.removeObserver(sessionExpiredObserver)
    }
  }

  func login(username: String, password: String) async {
    statusMessage = "Signing in…"
    do {
      let res = try await api.login(username: username, password: password)
      SharedSettings.token = res.token
      SharedSettings.username = res.username
      SharedSettings.flush()
      self.username = res.username
      isLoggedIn = true
      statusMessage = ""
    } catch {
      statusMessage = error.localizedDescription
      isLoggedIn = false
    }
  }

  func logout() {
    SharedSettings.token = ""
    SharedSettings.flush()
    isLoggedIn = false
  }

  func handleSessionExpired() {
    guard isLoggedIn || !SharedSettings.token.isEmpty else { return }
    SharedSettings.token = ""
    SharedSettings.flush()
    isLoggedIn = false
    statusMessage = "Session expired — please log in again."
  }
}
