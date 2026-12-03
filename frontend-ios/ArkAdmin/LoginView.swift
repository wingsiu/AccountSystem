import SwiftUI

struct LoginView: View {
  @EnvironmentObject var session: SessionStore
  @State private var username = SharedSettings.username
  @State private var password = ""
  @State private var useRemote = SharedSettings.useRemote
  @State private var baseURL = SharedSettings.baseURL
  @State private var signingIn = false
  @State private var testing = false

  var body: some View {
    NavigationStack {
      Form {
        Section("Server") {
          Picker("Endpoint", selection: $useRemote) {
            Text("Remote DDNS").tag(true)
            Text("LAN NAS").tag(false)
          }
          .onChange(of: useRemote) { remote in
            SharedSettings.useRemote = remote
            SharedSettings.baseURL = remote
              ? AppConstants.defaultRemoteBase
              : AppConstants.defaultLocalBase
            baseURL = SharedSettings.baseURL
          }
          TextField("Base URL", text: $baseURL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.caption)
            .keyboardType(.URL)
          Button {
            applyRemote()
          } label: {
            Text("Use Remote · ans4u.myds.me:8090")
          }
          .font(.caption)
#if targetEnvironment(simulator)
          Button {
            useRemote = false
            SharedSettings.useRemote = false
            baseURL = AppConstants.defaultMacLocalBase
            SharedSettings.baseURL = baseURL
          } label: {
            Text("Use Simulator localhost:8080")
          }
          .font(.caption)
#endif
          Button {
            Task { await testConnection() }
          } label: {
            HStack {
              Text(testing ? "Testing…" : "Test connection")
              if testing { Spacer(); ProgressView() }
            }
          }
          .disabled(testing || signingIn)
          Text("Use Remote unless you are on home Wi‑Fi with the NAS up. 127.0.0.1 never works on a real iPhone.")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        Section("Account") {
          TextField("Username", text: $username)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
          SecureField("Password", text: $password)
        }
        Section {
          Button {
            SharedSettings.baseURL = normalizedBaseURL
            SharedSettings.useRemote = useRemote
            signingIn = true
            Task {
              await session.login(username: username, password: password)
              signingIn = false
            }
          } label: {
            HStack {
              Text(signingIn ? "Signing in…" : "Sign in")
              if signingIn { Spacer(); ProgressView() }
            }
          }
          .disabled(username.isEmpty || password.isEmpty || signingIn || testing)
        }
        if !session.statusMessage.isEmpty {
          Section {
            Text(session.statusMessage)
              .foregroundStyle(session.statusMessage.hasPrefix("Signing") || session.statusMessage.hasPrefix("Reachable")
                               ? Color.secondary
                               : Color.red)
              .font(.footnote)
          }
        }
      }
      .navigationTitle("Ark Admin")
      .onAppear {
        // Older builds defaulted to LAN NAS; that hangs off home Wi‑Fi.
        // On a real device, 127.0.0.1 is the phone itself — force Remote.
        let url = SharedSettings.baseURL
        if url.contains("192.168.0.109") {
          applyRemote()
        }
#if !targetEnvironment(simulator)
        if url.contains("127.0.0.1") || url.contains("localhost") {
          applyRemote()
        }
#endif
        useRemote = SharedSettings.useRemote
        baseURL = SharedSettings.baseURL
      }
    }
  }

  private var normalizedBaseURL: String {
    baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func applyRemote() {
    useRemote = true
    SharedSettings.useRemote = true
    baseURL = AppConstants.defaultRemoteBase
    SharedSettings.baseURL = baseURL
  }

  private func testConnection() async {
    SharedSettings.baseURL = normalizedBaseURL
    SharedSettings.useRemote = useRemote
    testing = true
    session.statusMessage = "Testing \(SharedSettings.baseURL)…"
    do {
      session.statusMessage = try await session.api.ping()
    } catch {
      session.statusMessage = error.localizedDescription
    }
    testing = false
  }
}
