import SwiftUI

struct Report: Decodable, Identifiable, Sendable, Hashable {
    /// What was reported, as it is now.
    struct Subject: Decodable, Sendable, Hashable {
        /// Who wrote the comment, or the person reported.
        let userId: UUID?
        let username: String?
        /// The clip reported, or the one commented on.
        let clipId: UUID?
        let clipTitle: String?
        let comment: String?
        let isRemoved: Bool
    }

    let id: UUID
    let reportableType: String
    let reportableId: UUID
    let reason: String
    let description: String?
    let status: String
    let createdAt: Date
    let reporterUsername: String?
    /// Nil once it no longer exists.
    let subject: Subject?

    var reasonTitle: String {
        ReportReason(rawValue: reason)?.title ?? reason.capitalized
    }

    var summary: String { "\(reportableType.capitalized) · \(status.capitalized) · \(createdAt.moderationText)" }

    var aboutTitle: String { "Reported \(reportableType == "user" ? "person" : reportableType)" }

    /// The comment, the clip's title or the person's name.
    var about: String {
        guard let subject else { return "This \(reportableType) no longer exists." }
        switch reportableType {
        case "comment": return subject.isRemoved ? "This comment was already removed." : subject.comment ?? ""
        case "clip": return (subject.clipTitle ?? "") + (subject.isRemoved ? " (already removed)" : "")
        default: return subject.username ?? ""
        }
    }
}

private struct ReportDetail: Decodable, Sendable {
    let report: Report
    let relatedReports: [Report]?
}

private struct Resolution: Encodable {
    let status: String
    let action: String
}

extension APIClient {
    func reports(status: String?, type: String?, page: Int, limit: Int = 20) async throws -> AdminList<Report> {
        var query = ["page": String(page), "limit": String(limit)]
        query["status"] = status
        query["type"] = type
        return try await get("admin/reports", query: query)
    }

    /// `action` is "mark_false", "remove_content" or "ban_user".
    func resolve(report id: UUID, _ action: String) async throws {
        let status = action == "mark_false" ? "dismissed" : "actioned"
        try await send(.put, "admin/reports/\(id.path)", body: Resolution(status: status, action: action))
    }
}

enum ReportStatus: String, CaseIterable {
    case all, pending, reviewed, actioned, dismissed

    var title: String { rawValue.capitalized }
}

enum ReportedType: String, CaseIterable {
    case all, clip, comment, user

    var title: String { rawValue.capitalized }
}

struct ReportsView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var status = ReportStatus.pending
    @State private var type = ReportedType.all

    var body: some View {
        VStack(spacing: 0) {
            ButtonRow {
                FilterMenu(title: "Status", choice: $status) { $0.title }
                    .frame(maxWidth: .infinity, alignment: .leading)
                FilterMenu(title: "Type", choice: $type) { $0.title }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            PagedList(
                ListCopy(items: "reports", emptyTitle: "No reports", emptyAdvice: "Nothing matches these filters."),
                version: session.moderationVersion,
                fetch: { [api, status, type] in
                    try await api.reports(
                        status: status == .all ? nil : status.rawValue, type: type == .all ? nil : type.rawValue,
                        page: $0 ?? 1
                    ).page
                }
            ) { _, report in
                NavigationLink(value: ModerationRoute.report(report)) {
                    LinkRow(
                        title: report.reasonTitle,
                        detail: [report.summary, report.description].compactMap(\.self).joined(separator: "\n"),
                        note: "\(report.aboutTitle): \(report.about)"
                    )
                }
            }
            .id("\(status.rawValue) \(type.rawValue)")
        }
        .background(Theme.background)
        .navigationTitle("Reports")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One report: what it is about, who sent it and what to do.
struct ReportView: View {
    let api: APIClient
    let report: Report

    @Environment(Session.self) private var session
    @State private var confirmation: Confirmation?

    var body: some View {
        Loaded("reports", version: session.moderationVersion, load: { [api, report] in
            try await api.get("admin/reports/\(report.id.path)") as ReportDetail
        }) { $detail in
            ScrollView { facts(detail) }
        }
        .navigationTitle("Report")
        .navigationBarTitleDisplayMode(.inline)
        .confirms($confirmation)
    }

    private func facts(_ detail: ReportDetail) -> some View {
        let report = detail.report
        let others = (detail.relatedReports ?? []).filter { $0.id != report.id }
        return VStack(alignment: .leading, spacing: 16) {
            FactRow("Reason", report.reasonTitle)
            if let description = report.description { FactRow("Details", description) }
            FactRow(report.aboutTitle, report.about)
            if report.reportableType == "comment", let subject = report.subject {
                if let author = subject.username { FactRow("Written by", author) }
                if let title = subject.clipTitle { FactRow("On the clip", title) }
            }
            if let reporter = report.reporterUsername { FactRow("Reported by", reporter) }
            FactRow("When", report.createdAt.moderationText)
            FactRow("Status", report.status.capitalized)
            if !others.isEmpty {
                FactRow("Other reports about this", others.map(\.reasonTitle).joined(separator: ", "))
            }
            if let subject = report.subject { links(report, subject) }
            if report.status == "pending" { actions(report) }
        }
        .padding(16)
    }

    @ViewBuilder private func links(_ report: Report, _ subject: Report.Subject) -> some View {
        if let clip = subject.clipId {
            if report.reportableType == "comment" {
                NavigationLink("Open comments", value: CommentsRoute(clipID: clip)).buttonStyle(.secondary)
            } else if !subject.isRemoved {
                NavigationLink("Open clip", value: ModerationRoute.clip(clip)).buttonStyle(.secondary)
            }
        }
        if let person = subject.userId {
            NavigationLink("Open person", value: ModerationRoute.personID(person)).buttonStyle(.secondary)
        }
    }

    @ViewBuilder private func actions(_ report: Report) -> some View {
        if report.reportableType != "user" {
            Button("Remove content") {
                ask(
                    "Remove this \(report.reportableType)?",
                    "This will remove the reported content and mark the report as actioned.",
                    "Remove content", "remove_content", done: "Removed."
                )
            }
            .buttonStyle(.secondary)
        }
        if report.reportableType != "clip" {
            Button("Ban user") {
                ask(
                    "Ban this user?", "This will ban the user who created the reported content.",
                    "Ban user", "ban_user", done: "Banned."
                )
            }
            .buttonStyle(.secondary)
        }
        Button("Dismiss") {
            ask(
                "Dismiss this report?", "This will mark the report as dismissed (false report).",
                "Dismiss", "mark_false", done: "Report dismissed."
            )
        }
        .buttonStyle(.secondary)
    }

    private func ask(_ title: String, _ message: String, _ button: String, _ action: String, done: String) {
        confirmation = Confirmation(
            title: title, message: message, button: button, failure: "Couldn't update the report."
        ) { [session, report] in
            try await session.api.resolve(report: report.id, action)
            session.show(done)
        }
    }
}
