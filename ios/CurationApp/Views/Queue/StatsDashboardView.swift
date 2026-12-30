import SwiftUI
import CurationCore

struct StatsDashboardView: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var vm: QueueViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    lifetimeCard
                    listCard
                    lastScrapeCard
                }
                .padding(16)
            }
            .background(Color(white: 0.06).ignoresSafeArea())
            .navigationTitle("Stats & Sync")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await vm.refreshDashboard() }
                    } label: {
                        if vm.isRefreshingDashboard {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(vm.isRefreshingDashboard)
                }
            }
            .task {
                await vm.refreshDashboard()
            }
        }
        .preferredColorScheme(.dark)
    }

    private var lifetimeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Lifetime")
                .font(.headline)
                .foregroundStyle(.white)
            HStack(spacing: 10) {
                statTile(
                    title: "Loved",
                    value: "\(vm.stats.loved)",
                    systemImage: "heart.fill",
                    tint: .pink
                )
                statTile(
                    title: "Skipped",
                    value: "\(vm.stats.skipped)",
                    systemImage: "xmark",
                    tint: .white.opacity(0.85)
                )
                statTile(
                    title: "Approval",
                    value: approvalRateLabel,
                    systemImage: "checkmark.seal.fill",
                    tint: .green
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private var approvalRateLabel: String {
        let total = vm.stats.loved + vm.stats.skipped
        guard total > 0 else { return "—" }
        let pct = Int((Double(vm.stats.loved) / Double(total) * 100).rounded())
        return "\(pct)%"
    }

    private func statTile(title: String, value: String, systemImage: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.subheadline)
                .foregroundStyle(tint)
            Text(value)
                .font(.title3.bold().monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private var listCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Queue by List")
                .font(.headline)
                .foregroundStyle(.white)

            HStack(spacing: 10) {
                listTile("1")
                listTile("2")
            }

            if vm.isScraping {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(.white)
                    Text(vm.scrapeMessage ?? "Scraping List \(vm.activeList)…")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 12) {
                ForEach(["1", "2"], id: \.self) { list in
                    Button {
                        Task {
                            await vm.triggerScrape(forList: list)
                            await vm.refreshDashboard()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                            Text("Scrape L\(list)")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                    .disabled(vm.isScraping)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private func listTile(_ list: String) -> some View {
        let isActive = vm.activeList == list
        let count = vm.listCounts[list].map(String.init) ?? "—"
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("List \(list)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.8))
                if isActive {
                    Text("Active")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white, in: Capsule())
                }
                Spacer()
            }
            Text(count)
                .font(.title2.bold().monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private var lastScrapeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Last Scrape")
                .font(.headline)
                .foregroundStyle(.white)

            if let req = vm.lastScrapeRequest {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: statusIcon(req.status))
                        .font(.subheadline)
                        .foregroundStyle(statusColor(req.status))
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("List \(req.listNum) · \(statusTitle(req.status))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        if let added = req.added {
                            Text("\(added) new items added")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        if let msg = req.message, !msg.isEmpty {
                            Text(msg)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(3)
                        }
                        if let date = parseDate(req.updatedAt) {
                            Text(date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text("No scrape requests yet.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
    }

    private func statusTitle(_ status: String) -> String {
        switch status {
        case "done": return "Done"
        case "error": return "Error"
        case "running": return "Running"
        case "pending": return "Queued"
        default: return status.capitalized
        }
    }

    private func statusIcon(_ status: String) -> String {
        switch status {
        case "done": return "checkmark.circle.fill"
        case "error": return "exclamationmark.triangle.fill"
        default: return "clock.fill"
        }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "done": return .green
        case "error": return .red
        default: return .orange
        }
    }

    private func parseDate(_ iso: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: iso) { return date }
        return ISO8601DateFormatter().date(from: iso)
    }
}
