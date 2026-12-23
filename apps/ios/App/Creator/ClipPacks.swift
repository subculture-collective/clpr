import SwiftUI

/// A week's most viewed clips of one channel, made into vertical videos to post elsewhere.
struct ClipPack: Decodable, Identifiable, Sendable {
    let id: UUID
    /// A calendar day, like "2026-11-16".
    let weekStart: String
    let status: String
    let bytes: Int?
    let clipCount: Int?
    let expiresAt: Date?
    /// Signed, and only while the pack can be downloaded.
    let downloadUrl: URL?
    let withdrawn: Bool

    var week: String {
        guard let date = try? Date.ISO8601FormatStyle().year().month().day().parse(weekStart) else { return weekStart }
        return "Week of " + date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt))
    }

    var download: URL? { status == "ready" && !withdrawn ? downloadUrl : nil }

    var detail: String {
        if withdrawn && status == "ready" {
            return "No longer available: a clip in it was removed, or you stopped featuring your clips"
        }
        switch status {
        case "ready":
            let size = bytes.map { bytes in
                let megabytes = Double(bytes) / 1e6
                return "\(megabytes.formatted(.number.precision(.fractionLength(megabytes < 10 ? 1 : 0)))) MB"
            }
            let until = expiresAt.map { "available until \($0.formatted(.dateTime.month(.abbreviated).day()))" }
            return [clipCount?.counted("clip"), size, until].compactMap(\.self).joined(separator: " · ")
        case "pending", "building": return "Being made…"
        case "expired": return "Expired after 7 days"
        default: return "Could not be made: none of the clips could be downloaded"
        }
    }
}

extension APIClient {
    func clipPacks() async throws -> [ClipPack] {
        let found: ListEnvelope<ClipPack> = try await get("users/me/clip-packs")
        return found.data ?? []
    }
}

struct ClipPacksView: View {
    let api: APIClient

    var body: some View {
        Loaded("clip packs") { [api] in
            try await api.clipPacks()
        } content: { $packs in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    note("Every Monday, your most-viewed clips of the past week as captioned vertical videos and a highlight reel, ready to post. Each pack is kept for 7 days.")
                    if packs.isEmpty {
                        note("No clip packs yet. They're made once you feature your clips.")
                    }
                    ForEach(packs) { pack in
                        Rectangle().fill(Theme.border).frame(height: 1)
                        row(pack)
                    }
                }
            }
        }
    }

    private func row(_ pack: ClipPack) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(pack.week).font(Theme.title).foregroundStyle(Theme.textPrimary)
                Text(pack.detail).font(Theme.body).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            if let url = pack.download {
                Link(destination: url) {
                    Text("Download")
                        .font(Theme.title)
                        .foregroundStyle(Theme.link)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .border(Theme.link)
                }
                .accessibilityLabel("Download, \(pack.week)")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Theme.body).foregroundStyle(Theme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(16)
    }
}
