import SwiftUI

struct CommentsRoute: Hashable {
    let clipID: UUID
}

struct CommentsScreen: View {
    @State private var model: CommentsModel

    init(clipID: UUID, api: APIClient) {
        _model = State(initialValue: CommentsModel(clipID: clipID, api: api))
    }

    var body: some View {
        CommentsView(model: model, root: nil)
    }
}

/// Every thread on a clip, or with `root` the one that starts at that comment.
struct CommentsView: View {
    private enum Draft: Equatable {
        case new
        case reply(Comment)
        case edit(Comment)
    }

    let model: CommentsModel
    let root: UUID?
    @Environment(Session.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text = ""
    @State private var draft = Draft.new
    @State private var selection: TextSelection?
    @State private var isPreviewing = false
    @State private var isPosting = false
    @State private var loadingReplies: Set<UUID> = []
    @State private var thread: UUID?
    @State private var report: ReportTarget?
    @State private var deleting: Comment?
    @State private var blocking: Comment?
    @FocusState private var isWriting: Bool

    var body: some View {
        comments
            .scrollDismissesKeyboard(.immediately)
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .background(Theme.background)
            .navigationTitle(root == nil ? "Comments" : "Thread")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar { if root == nil { sortMenu } }
            .screen(item: $thread) { CommentsView(model: model, root: $0) }
            .sheet(item: $report) { ReportSheet(target: $0) }
            .alert(
                "\(verb(for: deleting)) this comment?", isPresented: presence(of: $deleting), presenting: deleting
            ) { comment in
                Button(verb(for: comment), role: .destructive) { delete(comment) }
                Button("Cancel", role: .cancel) {}
            } message: { comment in
                Text(comment.userId == session.account?.id
                    ? "This can't be undone."
                    : "Everyone sees that a moderator removed it. This can't be undone.")
            }
            .alert(
                "Block \(blocking?.authorDisplayName ?? "this person")?", isPresented: presence(of: $blocking),
                presenting: blocking
            ) { comment in
                Button("Block", role: .destructive) { block(comment) }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("Their comments are hidden from you, and you stop following each other.")
            }
            // A thread has its own composer, so this one may have missed what was typed there.
            .onAppear { if !isEditing { restore() } }
            .task(id: session.account?.id) { await model.loadBlocked(isSignedIn: session.isSignedIn) }
            // Signing in brings this person's own votes.
            .onChange(of: session.account?.id) { if root == nil { Task { await model.list.reload() } } }
    }

    @ViewBuilder private var comments: some View {
        if let root {
            ScrollView {
                if let comment = model.list.items.find(root) { lines(comment) }
            }
        } else {
            ScrollViewReader { scroll in
                PagedList(
                    ListCopy(
                        items: "comments", emptyTitle: "No comments yet", emptyAdvice: "Be the first to say something."
                    ),
                    model: model.list
                ) { _, comment in
                    lines(comment)
                }
                .id(model.sort)
                // The list may be scrolled past where the new comment went.
                .onChange(of: model.postedOnTop) {
                    if let posted = model.postedOnTop { scroll.scrollTo(posted, anchor: .top) }
                }
            }
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: Binding { model.sort } set: { model.show($0) }) {
                ForEach(CommentSort.allCases) { Text($0.title).tag($0) }
            }
        } label: {
            // An icon, as text in a navigation bar does not grow with the text size.
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort: \(model.sort.title)")
    }

    private func lines(_ comment: Comment) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(CommentLine.lines(comment, collapsed: model.collapsed)) { line in
                switch line {
                case .comment(let comment, let depth):
                    indented(depth) { cell(comment) }
                case .more(let comment, let depth):
                    indented(depth) {
                        if loadingReplies.contains(comment.id) {
                            ProgressView().accessibilityLabel("Loading replies").frame(minHeight: 44)
                        } else {
                            textButton(replies(comment.missingReplies, "more")) { loadReplies(comment) }
                        }
                    }
                case .thread(let comment, let depth):
                    indented(depth) {
                        textButton(replies(comment.children.count + comment.missingReplies, "View")) {
                            thread = comment.id
                        }
                    }
                case .collapsed(let comment, let depth):
                    indented(depth) {
                        textButton(replies(comment.children.count + comment.missingReplies, "Show")) {
                            model.collapsed.remove(comment.id)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// "View 2 replies", or "Show 2 more replies".
    private func replies(_ count: Int, _ kind: String) -> String {
        let noun = count == 1 ? "reply" : "replies"
        return kind == "more" ? "Show \(count) more \(noun)" : "\(kind) \(count) \(noun)"
    }

    private func indented(_ depth: Int, @ViewBuilder content: () -> some View) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, depth > 0 ? 10 : 0)
            .overlay(alignment: .leading) {
                if depth > 0 { Rectangle().fill(Theme.border).frame(width: 2) }
            }
            .padding(.leading, 16 + CGFloat(max(depth - 1, 0)) * 12)
            .padding(.trailing, 16)
    }

    private func textButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Theme.title)
                .foregroundStyle(Theme.link)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func cell(_ comment: Comment) -> some View {
        if model.blocked.contains(comment.userId) {
            placeholder("You blocked \(comment.authorDisplayName).")
        } else if comment.isHiddenByCreatorModeration == true {
            placeholder(comment.creatorModerationMessage ?? "This comment is hidden.")
        } else if comment.isRemoved {
            placeholder(comment.isDeletedByAuthor ? "Deleted by its author" : "Removed by a moderator")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                NavigationLink(value: UserRoute(username: comment.authorUsername)) { header(comment) }
                    .buttonStyle(.plain)
                CommentText(source: comment.content)
                actions(comment)
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(Theme.body)
            .foregroundStyle(Theme.textTertiary)
            .frame(minHeight: 44)
    }

    private func header(_ comment: Comment) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Avatar(url: comment.authorAvatarUrl.flatMap(URL.init), name: comment.authorDisplayName, size: 24)
            Text(comment.authorDisplayName).font(Theme.title).foregroundStyle(Theme.textPrimary).lineLimit(2)
            details(comment).font(Theme.data).foregroundStyle(Theme.textTertiary)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private func details(_ comment: Comment) -> Text {
        var parts = [comment.createdAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))]
        if let karma = comment.authorKarma { parts.insert("\(karma.formatted()) uppies", at: 0) }
        if let role = comment.authorRole, role == "moderator" || role == "admin" { parts.insert(role.capitalized, at: 0) }
        if comment.isEdited { parts.append("edited") }
        return Text(parts.joined(separator: " · "))
    }

    private func actions(_ comment: Comment) -> some View {
        HStack(spacing: 4) {
            voteButton(comment, 1, "Upvote", "arrowshape.up")
            Text("\(comment.voteScore)")
                .font(Theme.data)
                .foregroundStyle(Theme.textSecondary)
                // Wide enough for what is spoken, or the audit reads the number as cut off.
                .frame(minWidth: 44)
                .accessibilityElement()
                .accessibilityLabel("Score \(comment.voteScore)")
                .accessibilityAddTraits(.isStaticText)
            voteButton(comment, -1, "Downvote", "arrowshape.down")
            if (model.list.items.depth(of: comment.id) ?? 0) < Comment.maxDepth {
                textButton("Reply") { write(.reply(comment)) }.padding(.leading, 8)
            }
            Spacer(minLength: 0)
            menu(comment)
        }
    }

    private func voteButton(_ comment: Comment, _ value: Int, _ label: String, _ symbol: String) -> some View {
        let isOn = comment.userVote == value
        return Button {
            let target = isOn ? 0 : value
            session.perform("vote on comments", failure: "Couldn't save your vote.") {
                try await model.vote(comment.id, target)
            }
        } label: {
            Image(systemName: isOn ? "\(symbol).fill" : symbol)
                .foregroundStyle(isOn ? Theme.link : Theme.textTertiary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func menu(_ comment: Comment) -> some View {
        let isOwn = comment.userId == session.account?.id
        return Menu {
            if isOwn, comment.createdAt.timeIntervalSinceNow > -Comment.editWindow {
                Button("Edit", systemImage: "pencil") { write(.edit(comment)) }
            }
            if isOwn || session.account?.canModerate == true {
                Button(verb(for: comment), systemImage: "trash", role: .destructive) { deleting = comment }
            }
            ShareLink(item: Website.comment(comment.id, onClip: model.clipID))
            if !comment.children.isEmpty {
                let isCollapsed = model.collapsed.contains(comment.id)
                Button(isCollapsed ? "Show replies" : "Hide replies", systemImage: "arrow.up.and.down") {
                    model.collapsed.formSymmetricDifference([comment.id])
                }
            }
            if !isOwn {
                Button("Report", systemImage: "flag") {
                    session.perform("report a comment", failure: "Couldn't open the report.") {
                        report = ReportTarget(kind: .comment, id: comment.id)
                    }
                }
                Button("Block \(comment.authorDisplayName)", systemImage: "hand.raised", role: .destructive) {
                    session.perform("block someone", failure: "Couldn't block them.") { blocking = comment }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .foregroundStyle(Theme.textTertiary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        // Says which comment, as one person may have written several.
        .accessibilityLabel("More for \(comment.authorDisplayName): \(comment.content.prefix(40))")
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Rectangle().fill(Theme.border).frame(height: 1)
            switch draft {
            case .new: EmptyView()
            case .reply(let comment): composing("Replying to \(comment.authorDisplayName)")
            case .edit: composing("Editing your comment")
            }
            if isWriting || !text.isEmpty { formatting }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(
                    "Add a comment", text: $text, selection: $selection,
                    prompt: Theme.placeholder("Add a comment"), axis: .vertical
                )
                    // Two lines at least: the text alone is the target, and one line is too small to tap.
                    .lineLimit(2...5)
                    .font(Theme.body)
                    .focused($isWriting)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.surface)
                    .border(Theme.border)
                    .onChange(of: text) {
                        if text.count > Comment.maxLength { text = String(text.prefix(Comment.maxLength)) }
                        if !isEditing { model.keep(text, replyingTo: parent) }
                    }
                Button(action: submit) {
                    Group {
                        if isPosting {
                            ProgressView().accessibilityLabel("Working")
                        } else {
                            Image(systemName: "arrow.up.circle.fill").font(.title)
                        }
                    }
                    .foregroundStyle(text.trimmed.isEmpty ? Theme.textTertiary : Theme.action)
                    .frame(minWidth: 44, minHeight: 44)
                }
                .disabled(text.trimmed.isEmpty || isPosting)
                .accessibilityLabel(isEditing ? "Save" : "Post comment")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            if text.count > Comment.maxLength - 500 {
                Text("\(Comment.maxLength - text.count) characters left")
                    .font(Theme.data)
                    .foregroundStyle(Theme.textTertiary)
                    .padding([.horizontal, .bottom], 16)
            }
        }
        .background(Theme.background)
    }

    private var formatting: some View {
        VStack(alignment: .leading, spacing: 8) {
            Wrapping {
                ForEach(MarkdownFormat.allCases) { format in
                    textButton(format.rawValue) { apply(format) }
                }
                textButton(isPreviewing ? "Hide preview" : "Preview") { isPreviewing.toggle() }
            }
            if isPreviewing {
                let source = text.trimmed.isEmpty ? "Nothing to preview." : text
                ScrollView { CommentText(source: source).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 160)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .border(Theme.border)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Preview")
            }
        }
        .padding(.horizontal, 16)
    }

    private func apply(_ format: MarkdownFormat) {
        var chosen = text.utf16.count ..< text.utf16.count
        if isWriting, case .selection(let range) = selection?.indices, range.upperBound <= text.endIndex {
            chosen = range.lowerBound.utf16Offset(in: text) ..< range.upperBound.utf16Offset(in: text)
        }
        let result = format.apply(to: text, selection: chosen)
        text = result.text
        let lower = String.Index(utf16Offset: result.selection.lowerBound, in: result.text)
        let upper = String.Index(utf16Offset: result.selection.upperBound, in: result.text)
        selection = TextSelection(range: lower ..< upper)
        isWriting = true
    }

    private var isEditing: Bool {
        if case .edit = draft { true } else { false }
    }

    private var parent: UUID? {
        if case .reply(let comment) = draft { comment.id } else { nil }
    }

    private func restore() {
        text = model.draft(replyingTo: parent)
        selection = nil
    }

    private func composing(_ title: String) -> some View {
        HStack {
            Text(title).font(Theme.data).foregroundStyle(Theme.textSecondary)
            Spacer()
            textButton("Cancel") {
                draft = .new
                restore()
                isWriting = false
            }
        }
        .padding(.horizontal, 16)
    }

    private func write(_ next: Draft) {
        draft = next
        if case .edit(let comment) = next {
            text = comment.content
            selection = nil
        } else {
            restore()
        }
        isWriting = true
    }

    private func submit() {
        let content = text.trimmed
        let sent = draft
        let target = parent
        let failure = isEditing ? "Couldn't save your changes." : "Couldn't post your comment."
        session.perform("comment", failure: failure) {
            isPosting = true
            defer { isPosting = false }
            do {
                switch sent {
                case .new: try await model.post(content, replyingTo: nil)
                case .reply(let parent): try await model.post(content, replyingTo: parent.id)
                case .edit(let comment):
                    try await model.api.edit(comment: comment.id, content)
                    model.change(comment.id) {
                        $0.content = content
                        $0.isEdited = true
                    }
                }
            } catch APIError.server(let status, let message?, _) where status == 400 || status == 403 {
                // The server says why, like a suspension or the end of the edit window.
                return session.show("\(failure) \(message.prefix(1).uppercased())\(message.dropFirst()).", isProblem: true)
            }
            if case .edit = sent {} else { model.keep("", replyingTo: target) }
            // Someone who has moved on to another comment keeps what they are writing.
            guard draft == sent else { return }
            draft = .new
            restore()
            isWriting = false
            isPreviewing = false
        }
    }

    private func loadReplies(_ comment: Comment) {
        Task {
            loadingReplies.insert(comment.id)
            defer { loadingReplies.remove(comment.id) }
            do {
                try await model.loadReplies(to: comment)
            } catch {
                session.show(error, "Couldn't load the replies.")
            }
        }
    }

    /// A moderator removes what someone else wrote.
    private func verb(for comment: Comment?) -> String {
        comment?.userId == session.account?.id ? "Delete" : "Remove"
    }

    private func delete(_ comment: Comment) {
        session.perform("delete your comment", failure: "Couldn't delete the comment.") {
            try await model.api.delete(comment: comment.id)
            let isOwn = comment.userId == session.account?.id
            model.change(comment.id) {
                $0.content = isOwn ? "[deleted]" : "[removed]"
                $0.isRemoved = true
            }
        }
    }

    private func block(_ comment: Comment) {
        session.perform("block someone", failure: "Couldn't block \(comment.authorDisplayName).") {
            try await model.api.block(comment.userId)
            model.blocked.insert(comment.userId)
            session.show("Blocked \(comment.authorDisplayName). You can unblock them from the You tab.")
        }
    }

    private func presence(of value: Binding<Comment?>) -> Binding<Bool> {
        Binding { value.wrappedValue != nil } set: { if !$0 { value.wrappedValue = nil } }
    }
}
