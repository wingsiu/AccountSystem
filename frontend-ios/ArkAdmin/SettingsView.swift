import SwiftUI

struct SettingsView: View {
  @EnvironmentObject var session: SessionStore
  @State private var useRemote = SharedSettings.useRemote
  @State private var customURL = SharedSettings.baseURL

  var body: some View {
    NavigationStack {
      Form {
        Section("API endpoint") {
          Toggle("Use remote (DDNS)", isOn: $useRemote)
            .onChange(of: useRemote) { newValue in
              SharedSettings.useRemote = newValue
              customURL = newValue
                ? AppConstants.defaultRemoteBase
                : AppConstants.defaultLocalBase
              SharedSettings.baseURL = customURL
            }
          TextField("Base URL", text: $customURL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .onSubmit { SharedSettings.baseURL = customURL }
          Button("Save URL") { SharedSettings.baseURL = customURL }
          Text("LAN (\(AppConstants.defaultLocalBase)) only works on home Wi‑Fi. Off-site: use Remote.")
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        Section("Session") {
          Text("User: \(session.username)")
          Button("Sign out", role: .destructive) { session.logout() }
        }
        Section("WhatsApp share") {
          Text("Share a payment screenshot → Ark Admin → Payments (usual). Or Train fingerprints when teaching a new payee.")
            .font(.footnote)
            .foregroundStyle(.secondary)
          if !SharedSettings.dismissedTrainStudentIds.isEmpty {
            Button("Restore disabled Train students") {
              SharedSettings.clearDismissedTrainStudents()
            }
          }
        }
      }
      .navigationTitle("Settings")
    }
  }
}
