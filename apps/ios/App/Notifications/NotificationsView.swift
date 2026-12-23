import SwiftUI

struct NotificationsView: View {
    @Environment(Session.self) private var session
    @Environment(\.openURL) private var openURL
    @State private var filter = InboxFilter.all
    @State private var list: PagedListModel<InboxItem, Int>
    @State private var opened: InboxDestination?
    @State private var deleting: InboxItem?

    init(api: APIClient) {
        _list = State(initialValue: Self.list(.all, api))
    }

    private static func list(_ filter: InboxFilter, _ api: APIClient) -> PagedListModel<InboxItem, Int> {
        PagedListModel { try await api.notifications(filter, page: $0 ?? 1) }
    }

    var body: some View {
        PagedList(ListCopy(items: "notifications", emptyTitle: emptyTitle, emptyAdvice: emptyAdvice), model: list) {
            _, item in row(item)
        }
        .id(filter)
        .safeAreaInset(edge: .top, spacing: 0) { filterPicker }
        .background(Theme.background)
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if session.unread > 0 {
                Button("Mark all as read", systemImage: "checkmark.circle", action: markAllRead)
            }
            NavigationLink { NotificationPreferencesView() } label: {
                Label("Preferences", systemImage: "gearshape")
            }
        }
        .navigationDestination(item: $opened) { destination in
            switch destination {
            case .clip(let id): ClipDetailView(id: id, clip: nil, api: session.api)
            case .user(let username): ProfileView(username: username)
            case .submissions: SubmissionsView(api: session.api)
            // Pages of the website open in the browser.
            case .web: EmptyView()
            }
        }
        .alert("Delete this notification?", isPresented: isDeleting, presenting: deleting) { item in
            Button("Delete", role: .destructive) { delete(item) }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: filter) { list = Self.list(filter, session.api) }
        .task { await session.refreshUnread() }
    }

    private var emptyTitle: String {
        switch filter {
        case .all: "No notifications"
        case .unread: "No unread notifications"
        case .read: "No read notifications"
        }
    }

    private var emptyAdvice: String {
        switch filter {
        case .all: "You'll see notifications here when you get them."
        case .unread: "You're all caught up."
        case .read: "You haven't read any notifications yet."
        }
    }

    private var isDeleting: Binding<Bool> {
        Binding { deleting != nil } set: { if !$0 { deleting = nil } }
    }

    private var filterPicker: some View {
        Picker("Show", selection: $filter) {
            ForEach(InboxFilter.allCases) { choice in
                let count = choice == .unread ? session.unread : 0
                Text(count > 0 ? "\(choice.title) (\(count.formatted()))" : choice.title).tag(choice)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.background)
    }

    private func row(_ item: InboxItem) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Button { open(item) } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: item.symbol)
                        .foregroundStyle(item.isRead ? Theme.textTertiary : Theme.link)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                        if !item.message.isEmpty {
                            Text(item.message).font(Theme.body).foregroundStyle(Theme.textSecondary)
                        }
                        Text(details(item)).font(Theme.data).foregroundStyle(Theme.textTertiary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding([.vertical, .leading], 16)
                .contentShape(.rect)
                .accessibilityElement(children: .combine)
            }
            .buttonStyle(.plain)
            Menu {
                if !item.isRead {
                    Button("Mark as read", systemImage: "checkmark") { markRead(item) }
                }
                Button("Delete", systemImage: "trash", role: .destructive) { deleting = item }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Theme.textTertiary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("More for \(item.title): \(item.message.prefix(40))")
            .padding([.top, .trailing], 8)
        }
        .background(item.isRead ? Theme.background : Theme.surface)
    }

    /// "New · Mobile Friend · 2 hours ago": being unread is said, not only coloured.
    private func details(_ item: InboxItem) -> String {
        [
            item.isRead ? nil : "New", item.sourceDisplayName,
            item.createdAt.formatted(.relative(presentation: .named)),
        ].compactMap(\.self).joined(separator: " · ")
    }

    private func open(_ item: InboxItem) {
        markRead(item)
        switch item.destination(ownUsername: session.account?.username ?? "") {
        case .web(let url): openURL(url)
        case let destination: opened = destination
        }
    }

    private func markRead(_ item: InboxItem) {
        guard !item.isRead else { return }
        let api = session.api
        session.perform("read notifications", failure: "Couldn't mark it as read.") {
            set(read: true, item.id)
            do {
                try await api.markRead(notification: item.id)
            } catch {
                set(read: false, item.id)
                throw error
            }
        }
    }

    private func set(read: Bool, _ id: UUID) {
        list.update { items in
            guard let index = items.firstIndex(where: { $0.id == id }), items[index].isRead != read else { return }
            items[index].isRead = read
            session.unread = max(session.unread + (read ? -1 : 1), 0)
        }
    }

    private func markAllRead() {
        let api = session.api
        session.perform("read notifications", failure: "Couldn't mark them as read.") {
            try await api.markAllNotificationsRead()
            list.update { items in
                for index in items.indices { items[index].isRead = true }
            }
            session.unread = 0
        }
    }

    private func delete(_ item: InboxItem) {
        let api = session.api
        session.perform("delete notifications", failure: "Couldn't delete the notification.") {
            try await api.delete(notification: item.id)
            list.update { $0.removeAll { $0.id == item.id } }
            await session.refreshUnread()
        }
    }
}
