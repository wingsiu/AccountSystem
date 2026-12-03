import SwiftUI

struct RootView: View {
  @EnvironmentObject var session: SessionStore

  var body: some View {
    Group {
      if session.isLoggedIn {
        MainTabView()
      } else {
        LoginView()
      }
    }
  }
}

struct MainTabView: View {
  @State private var tab = 0

  var body: some View {
    TabView(selection: $tab) {
      TrainView()
        .tabItem { Label("Train", systemImage: "person.badge.key") }
        .tag(0)
      MatchView()
        .tabItem { Label("Payments", systemImage: "dollarsign.circle") }
        .tag(1)
      SettingsView()
        .tabItem { Label("Settings", systemImage: "gear") }
        .tag(2)
    }
    .onReceive(NotificationCenter.default.publisher(for: .arkAdminOpenTrain)) { _ in
      tab = 0
    }
    .onReceive(NotificationCenter.default.publisher(for: .arkAdminOpenMatch)) { _ in
      tab = 1
    }
  }
}
