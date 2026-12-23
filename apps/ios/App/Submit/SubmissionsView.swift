import SwiftUI

/// The way to My submissions.
struct SubmissionsRoute: Hashable {}

/// A clip known only by its ID, from a submission.
struct SubmittedClip: Hashable {
    let id: UUID
}

extension View {
    func submissionDestinations(api: APIClient) -> some View {
        navigationDestination(for: SubmitRoute.self) { _ in SubmitView(api: api) }
            .navigationDestination(for: SubmissionsRoute.self) { _ in SubmissionsView(api: api) }
            .navigationDestination(for: SubmittedClip.self) { ClipDetailView(id: $0.id, clip: nil, api: api) }
    }
}

/// The You tab's rows for submitting.
struct SubmissionLinks: View {
    var body: some View {
        NavigationLink(value: SubmitRoute()) {
            LinkRow(title: "Submit a clip", detail: "From Twitch, another site or your photos.")
        }
        .buttonStyle(.plain)
        Rectangle().fill(Theme.border).frame(height: 1)
        NavigationLink(value: SubmissionsRoute()) {
            LinkRow(title: "My submissions", detail: "See what became of the clips you sent.")
        }
        .buttonStyle(.plain)
    }
}

struct SubmissionsView: View {
    let api: APIClient
    @Environment(Session.self) private var session

    var body: some View {
        Group {
            if session.isSignedIn {
                list
            } else {
                SignInInvitation(text: "Sign in to see the clips you have submitted.", purpose: "see your submissions")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle("My submissions")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var list: some View {
        let copy = ListCopy(
            items: "submissions", emptyTitle: "No submissions yet",
            emptyAdvice: "Clips you submit appear here, with what became of them."
        )
        return PagedList(copy) { [api] page in
            try await api.submissions(page: page ?? 1)
        } row: { _, entry in
            switch entry {
            case .stats(let stats): totals(stats)
            case .submission(let submission): row(submission)
            }
        }
    }

    private func totals(_ stats: SubmissionStats) -> some View {
        VStack(spacing: 8) {
            TotalRow(name: "Submitted", value: "\(stats.totalSubmissions)")
            TotalRow(name: "Approved", value: "\(stats.approvedCount)")
            TotalRow(name: "Waiting for review", value: "\(stats.pendingCount)")
            TotalRow(
                name: "Approval rate",
                value: (stats.approvalRate / 100).formatted(.percent.precision(.fractionLength(0...1)))
            )
        }
        .padding(16)
    }

    @ViewBuilder private func row(_ submission: Submission) -> some View {
        if submission.status == "approved", let clipID = submission.clipId {
            NavigationLink(value: SubmittedClip(id: clipID)) { details(submission) }
        } else {
            details(submission)
        }
    }

    private func details(_ submission: Submission) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let thumbnail = submission.thumbnailUrl?.nonBlank {
                Thumbnail(url: URL(string: thumbnail)).frame(maxHeight: 180)
            }
            Text(submission.name).font(Theme.title).foregroundStyle(Theme.textPrimary)
            Text(submission.statusText)
                .font(Theme.body)
                .foregroundStyle(submission.status == "rejected" ? Theme.warning : Theme.link)
            if let reason = submission.rejectionReason?.nonBlank {
                Text("Reason: \(reason)").font(Theme.body).foregroundStyle(Theme.textPrimary)
            }
            let about = [submission.broadcasterName?.nonBlank, submission.gameName?.nonBlank].compactMap(\.self)
            if !about.isEmpty {
                Text(about.joined(separator: " · ")).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            if let tags = submission.tags, !tags.isEmpty {
                Text(tags.joined(separator: ", ")).font(Theme.body).foregroundStyle(Theme.textSecondary)
            }
            Text("Submitted \(submission.createdAt, format: .dateTime.day().month().year())")
                .font(Theme.data)
                .foregroundStyle(Theme.textTertiary)
            if let reviewed = submission.reviewedAt {
                Text("Reviewed \(reviewed, format: .dateTime.day().month().year())")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// A name and its number, read out together.
struct TotalRow: View {
    let name: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).font(Theme.body).foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value).font(Theme.title).foregroundStyle(Theme.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }
}
