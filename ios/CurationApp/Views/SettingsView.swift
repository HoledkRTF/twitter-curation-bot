import SwiftUI
import CurationCore

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var draftURL: String = ""
    @State private var draftToken: String = ""
    @State private var draftForceProxy: Bool = false
    @State private var testStatus: String?
    @State private var isTesting = false
    @State private var cacheBytes: Int = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("Backend Connection") {
                    TextField("https://your-app.vercel.app", text: $draftURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    SecureField("API Secret (optional, stored in Keychain)", text: $draftToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Toggle("Always route media through /api/proxy", isOn: $draftForceProxy)

                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text("Test Connection")
                            Spacer()
                            if isTesting { ProgressView() }
                        }
                    }
                    .disabled(isTesting)

                    if let testStatus {
                        Text(testStatus)
                            .font(.footnote)
                            .foregroundStyle(testStatus.hasPrefix("Connected") ? .green : .red)
                    }
                }

                Section("Storage & Cache") {
                    HStack {
                        Text("Image Cache")
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))
                            .foregroundStyle(.secondary)
                    }
                    Button("Clear Media Cache", role: .destructive) {
                        Task {
                            await ImagePipeline.shared.clearCache()
                            cacheBytes = await ImagePipeline.shared.diskUsageBytes()
                        }
                    }
                }

                Section {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersionLabel)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        settings.baseURLString = draftURL
                        settings.apiToken = draftToken
                        settings.forceProxy = draftForceProxy
                        settings.notifyConfigChanged()
                        dismiss()
                    }
                    .disabled(MediaURLHelper.normalizeBaseURL(draftURL) == nil)
                }
            }
            .onAppear {
                draftURL = settings.baseURLString
                draftToken = settings.apiToken
                draftForceProxy = settings.forceProxy
                Task { cacheBytes = await ImagePipeline.shared.diskUsageBytes() }
            }
        }
    }

    private var appVersionLabel: String {
        let ver = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "v\(ver) (\(build))"
    }

    private func testConnection() async {
        guard let url = MediaURLHelper.normalizeBaseURL(draftURL) else {
            testStatus = "Enter a valid http(s) backend URL."
            return
        }
        isTesting = true
        testStatus = nil
        let start = CFAbsoluteTimeGetCurrent()
        do {
            let client = APIClient(baseURL: url, apiToken: draftToken)
            let res = try await client.fetchQueue(limit: 1, offset: 0)
            let ms = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
            testStatus = "Connected (\(ms) ms) • \(res.totalCount) items in queue"
        } catch {
            testStatus = error.localizedDescription
        }
        isTesting = false
    }
}
