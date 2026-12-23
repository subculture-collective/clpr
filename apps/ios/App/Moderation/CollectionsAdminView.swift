import SwiftUI

struct CuratedList: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let description: String?
    let isFeatured: Bool
    /// Shown on clpr.
    let isActive: Bool
    var clipCount: Int?

    var summary: String {
        [isActive ? "Active" : "Inactive", isFeatured ? "Featured" : nil, clipCount.map { $0.counted("clip") }]
            .compactMap(\.self).joined(separator: " · ")
    }
}

/// What someone fills in, sent as it is.
struct CuratedDetails: Encodable, Sendable {
    var name = ""
    var description = ""
    var isFeatured = false
    var isActive = true
}

extension APIClient {
    static let curatedLimit = 200

    func curatedLists() async throws -> [CuratedList] {
        let found: [CuratedList]? = try await get("admin/discovery-lists", query: ["limit": "100"])
        return found ?? []
    }

    func curatedList(_ id: UUID) async throws -> CuratedList {
        try await get("admin/discovery-lists/\(id.path)")
    }

    func curatedClips(of id: UUID) async throws -> [Clip] {
        struct Found: Decodable {
            let clips: [Clip]?
            let hasMore: Bool
        }
        var clips: [Clip] = []
        // The API gives at most 100 at a time.
        for offset in stride(from: 0, to: Self.curatedLimit, by: 100) {
            let found: Found = try await get(
                "admin/discovery-lists/\(id.path)/clips", query: ["limit": "100", "offset": String(offset)]
            )
            clips += found.clips ?? []
            if !found.hasMore { break }
        }
        return clips
    }

    /// A new collection is always shown on clpr.
    func createCuratedList(_ details: CuratedDetails) async throws -> CuratedList {
        try await send(.post, "admin/discovery-lists", body: details)
    }

    func updateCuratedList(_ id: UUID, _ details: CuratedDetails) async throws {
        try await send(.put, "admin/discovery-lists/\(id.path)", body: details)
    }

    func add(clip: UUID, toCurated id: UUID) async throws {
        try await send(.post, "admin/discovery-lists/\(id.path)/clips", body: ["clip_id": clip.path])
    }

    func reorder(curated id: UUID, _ order: [UUID]) async throws {
        try await send(.put, "admin/discovery-lists/\(id.path)/clips/reorder", body: ["clip_ids": order.map(\.path)])
    }
}

struct CollectionsAdminView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var isCreating = false
    @State private var opened: CuratedList?

    var body: some View {
        PagedList(
            ListCopy(
                items: "curated collections", emptyTitle: "No curated collections yet",
                emptyAdvice: "Tap the plus button to make one."
            ),
            version: session.moderationVersion,
            fetch: { [api] (_: Int?) in Page(items: try await api.curatedLists(), next: nil) }
        ) { _, list in
            Button { opened = list } label: { LinkRow(title: list.name, detail: list.summary) }.buttonStyle(.plain)
        }
        .navigationTitle("Curated collections")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("New collection", systemImage: "plus") { isCreating = true } }
        .sheet(isPresented: $isCreating) {
            CuratedForm(heading: "New collection", action: "Create", initial: CuratedDetails(), isNew: true) { details in
                let made = try await api.createCuratedList(details)
                session.moderationVersion += 1
                opened = made
            }
        }
        .navigationDestination(item: $opened) { CuratedListView(id: $0.id, name: $0.name, api: api) }
    }
}

private struct CuratedContents: Sendable {
    var list: CuratedList
    var clips: [Clip]
}

struct CuratedListView: View {
    private enum Sheet: Identifiable {
        case edit, add
        var id: Self { self }
    }

    let id: UUID
    let name: String
    let api: APIClient
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: Sheet?
    @State private var confirmation: Confirmation?
    @State private var editMode = EditMode.inactive
    @State private var version = 0
    @State private var preview: DiscoveryList?

    var body: some View {
        Loaded("curated collections", version: version, load: { [api, id] in
            try await CuratedContents(list: api.curatedList(id), clips: api.curatedClips(of: id))
        }) { $found in
            contents($found)
                .navigationTitle(found.list.name)
                .toolbar { toolbar(found) }
                .sheet(item: $sheet) { sheet($0, found) }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .confirms($confirmation)
        .navigationDestination(item: $preview) { CollectionView(list: $0, api: api) }
    }

    private func contents(_ found: Binding<CuratedContents>) -> some View {
        let list = found.wrappedValue.list
        let clips = found.wrappedValue.clips
        return List {
            VStack(alignment: .leading, spacing: 8) {
                if let description = list.description?.nonEmpty {
                    Text(description).foregroundStyle(Theme.textPrimary)
                }
                Text([list.isActive ? "Active" : "Inactive", list.isFeatured ? "Featured" : nil, "\(clips.count) of \(APIClient.curatedLimit) clips"]
                    .compactMap(\.self).joined(separator: " · "))
                    .foregroundStyle(Theme.textSecondary)
                Button("Add clip") { sheet = .add }
                    .buttonStyle(.primary)
                    .disabled(clips.count >= APIClient.curatedLimit)
                Button("Preview") { open() }.buttonStyle(.secondary)
                if clips.isEmpty { Text("No clips yet.").foregroundStyle(Theme.textSecondary) }
            }
            // Without this, tapping the row anywhere presses every button in it.
            .buttonStyle(.borderless)
            .font(Theme.body)
            .listRowInsets(.init(top: 12, leading: 16, bottom: 16, trailing: 16))
            .listRowSeparator(.hidden)
            .listRowBackground(Theme.background)
            ForEach(clips) { clip in
                LinkRow(title: clip.title, detail: clip.byline, image: .some(clip.picture))
                    .listRowInsets(.init())
                    .listRowBackground(Theme.background)
                    .listRowSeparatorTint(Theme.border)
            }
            .onMove { move(found, $0, $1) }
            .onDelete { offsets in
                if let index = offsets.first { confirmRemoval(of: clips[index]) }
            }
        }
        .listStyle(.plain)
        .themedForm()
        .environment(\.editMode, $editMode)
    }

    @ViewBuilder private func toolbar(_ found: CuratedContents) -> some View {
        if editMode.isEditing {
            Button("Done") { withAnimation { editMode = .inactive } }
        } else {
            Menu("More", systemImage: "ellipsis") {
                Button("Edit details", systemImage: "pencil") { sheet = .edit }
                if !found.clips.isEmpty {
                    Button("Reorder or remove clips", systemImage: "arrow.up.arrow.down") {
                        withAnimation { editMode = .active }
                    }
                }
                Button("Delete collection", systemImage: "trash", role: .destructive) { confirmDelete(found.list) }
            }
        }
    }

    @ViewBuilder private func sheet(_ sheet: Sheet, _ found: CuratedContents) -> some View {
        switch sheet {
        case .edit:
            CuratedForm(
                heading: "Edit details", action: "Save",
                initial: CuratedDetails(
                    name: found.list.name, description: found.list.description ?? "",
                    isFeatured: found.list.isFeatured, isActive: found.list.isActive
                )
            ) { details in
                try await api.updateCuratedList(id, details)
                changed()
            }
        case .add:
            ClipPicker(heading: "Add clip", api: api) { clip in
                session.decide("Couldn't add the clip.") {
                    try await api.add(clip: clip.id, toCurated: id)
                    version += 1
                    session.show("Clip added.")
                }
            }
        }
    }

    private func changed() {
        version += 1
        session.moderationVersion += 1
    }

    private func move(_ found: Binding<CuratedContents>, _ from: IndexSet, _ to: Int) {
        found.wrappedValue.clips.move(fromOffsets: from, toOffset: to)
        let order = found.wrappedValue.clips.map(\.id)
        session.perform("moderate", failure: "Couldn't move the clip.") {
            do {
                try await api.reorder(curated: id, order)
            } catch {
                version += 1
                throw error
            }
        }
    }

    private func confirmRemoval(of clip: Clip) {
        confirmation = Confirmation(
            title: "Remove this clip?", message: "\(clip.title) leaves this collection. It stays on clpr.",
            button: "Remove", failure: "Couldn't remove the clip."
        ) {
            try await api.send(.delete, "admin/discovery-lists/\(id.path)/clips/\(clip.id.path)")
            version += 1
            session.show("Clip removed from the collection.")
        }
    }

    private func confirmDelete(_ list: CuratedList) {
        confirmation = Confirmation(
            title: "Delete \(list.name)?", message: "The collection goes away for everyone. Its clips stay on clpr. You can't undo this.",
            button: "Delete", failure: "Couldn't delete the collection."
        ) {
            try await api.send(.delete, "admin/discovery-lists/\(id.path)")
            dismiss()
            session.show("Collection deleted.")
        }
    }

    private func open() {
        session.perform("moderate", failure: "Couldn't open the preview.") {
            preview = try await api.discoveryList(id: id)
        }
    }
}

private struct CuratedForm: View {
    let heading: String
    let action: String
    var isNew = false
    let save: @MainActor (CuratedDetails) async throws -> Void
    @State private var details: CuratedDetails

    init(
        heading: String, action: String, initial: CuratedDetails, isNew: Bool = false,
        save: @escaping @MainActor (CuratedDetails) async throws -> Void
    ) {
        self.heading = heading
        self.action = action
        self.isNew = isNew
        self.save = save
        _details = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: heading, action: action, failure: "Couldn't save the collection.",
                isComplete: !details.name.trimmed.isEmpty,
                save: {
                    var sent = details
                    sent.name = details.name.trimmed
                    sent.description = details.description.trimmed
                    try await save(sent)
                },
                explain: { $0.complaint }
            ) {
                Section {
                    FormField("Name", text: $details.name, limit: 200)
                    FormField("Description (optional)", text: $details.description, limit: 1000, isLong: true)
                    Toggle("Featured", isOn: $details.isFeatured)
                    if !isNew { Toggle("Shown on clpr", isOn: $details.isActive) }
                }
            }
        }
    }
}
