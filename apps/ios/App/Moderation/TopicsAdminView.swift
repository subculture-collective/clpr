import SwiftUI

extension APIClient {
    /// Every topic, including the narrower ones that browsing leaves out.
    func allTopics() async throws -> [Topic] {
        let found: TopicResponse = try await get("categories", query: ["type": "topic"])
        return found.categories ?? []
    }

    func setTopics(_ topics: [UUID], ofClip clip: UUID) async throws {
        try await send(.put, "admin/clips/\(clip.path)/topics", body: ["topic_ids": topics.map(\.path)])
    }

    func merge(topic: UUID, into target: UUID) async throws {
        try await send(.post, "admin/topics/\(topic.path)/merge", body: ["target_topic_id": target.path])
    }

    func split(topic: UUID, _ new: TopicSplit) async throws {
        try await send(.post, "admin/topics/\(topic.path)/split", body: new)
    }
}

struct TopicSplit: Encodable, Sendable {
    var name = ""
    var slug = ""
    var description = ""
    var clipIds: [UUID] = []

    /// "Speed runs!" gives "speed-runs".
    static func slug(for name: String) -> String {
        name.lowercased().split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-")
    }
}

struct TopicsAdminView: View {
    let api: APIClient
    @Environment(Session.self) private var session
    @State private var isChoosingClip = false
    @State private var correcting: Clip?
    @State private var opened: Topic?

    var body: some View {
        PagedList(
            ListCopy(items: "topics", emptyTitle: "No topics", emptyAdvice: "There is nothing to merge or split."),
            version: session.moderationVersion,
            header: AnyView(
                VStack(alignment: .leading, spacing: 12) {
                    Text("Correct clip topics and safely merge or split topics.")
                        .font(Theme.body)
                        .foregroundStyle(Theme.textSecondary)
                    Button("Correct a clip's topics") { isChoosingClip = true }.buttonStyle(.primary)
                }
                .padding(16)
            ),
            fetch: { [api] (_: Int?) in Page(items: try await api.allTopics(), next: nil) }
        ) { _, topic in
            Button { opened = topic } label: { LinkRow(title: topic.name, detail: topic.description?.nonEmpty) }
                .buttonStyle(.plain)
        }
        .navigationTitle("Topics")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isChoosingClip) {
            ClipPicker(heading: "Choose clip", api: api) { correcting = $0 }
        }
        .sheet(item: $correcting) { ClipTopicsForm(api: api, clip: $0) }
        .screen(item: $opened) { TopicAdminView(api: api, topic: $0) }
    }
}

/// Which topics one clip belongs to.
private struct ClipTopicsForm: View {
    let api: APIClient
    let clip: Clip
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Loaded("topics", load: { [api, clip] in
                try await (api.allTopics(), api.topics(ofClip: clip.id).map(\.topicId))
            }) { found in
                TopicChoices(api: api, clip: clip, topics: found.wrappedValue.0, chosen: Set(found.wrappedValue.1))
            }
        }
    }
}

private struct TopicChoices: View {
    let api: APIClient
    let clip: Clip
    let topics: [Topic]
    @Environment(Session.self) private var session
    @State private var chosen: Set<UUID>

    init(api: APIClient, clip: Clip, topics: [Topic], chosen: Set<UUID>) {
        self.api = api
        self.clip = clip
        self.topics = topics
        _chosen = State(initialValue: chosen)
    }

    var body: some View {
        FormSheet(
            heading: "Clip topics", action: "Save", failure: "Couldn't save the topics.", isComplete: chosen.count <= 5,
            save: {
                try await api.setTopics(topics.map(\.id).filter(chosen.contains), ofClip: clip.id)
                session.show("Topics saved.")
            },
            explain: { $0.complaint }
        ) {
            Section {
                ForEach(topics) { topic in
                    Toggle(topic.name, isOn: Binding { chosen.contains(topic.id) } set: { isOn in
                        if isOn { chosen.insert(topic.id) } else { chosen.remove(topic.id) }
                    })
                    .disabled(chosen.count >= 5 && !chosen.contains(topic.id))
                }
            } header: {
                Text(clip.title)
            } footer: {
                FormNote("Up to 5 topics.")
            }
        }
    }
}

/// A topic's clips, to split some off, and the way to merge it into another.
struct TopicAdminView: View {
    let api: APIClient
    let topic: Topic
    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<UUID> = []
    @State private var isSplitting = false
    @State private var others: [Topic] = []
    @State private var confirmation: Confirmation?

    var body: some View {
        PagedList(
            ListCopy(items: "clips", emptyTitle: "No clips here", emptyAdvice: "\(topic.name) has no public clips to split off."),
            version: session.moderationVersion,
            header: AnyView(
                Text("Choose clips to split off into a new topic, or merge all of \(topic.name) into another one.")
                    .font(Theme.body)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(16)
            ),
            fetch: { [api, topic, chosen = $chosen] (page: Int?) in
                let found = try await api.clips(in: .topic(slug: topic.slug), page: page ?? 1)
                // A clip may leave the topic while it is chosen.
                if page == nil { await MainActor.run { chosen.wrappedValue.formIntersection(found.items.map(\.id)) } }
                return found
            }
        ) { _, clip in
            Toggle(isOn: Binding { chosen.contains(clip.id) } set: { isOn in
                if isOn { chosen.insert(clip.id) } else { chosen.remove(clip.id) }
            }) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(clip.title).font(Theme.title).foregroundStyle(Theme.textPrimary)
                    Text(clip.byline).font(Theme.body).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) {
            Button(chosen.isEmpty ? "Choose clips to split off" : "Split off \(chosen.count.counted("clip"))") {
                isSplitting = true
            }
            .buttonStyle(.primary)
            .disabled(chosen.isEmpty)
            .padding(16)
            .background(Theme.background)
        }
        .background(Theme.background)
        .navigationTitle(topic.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Menu("Merge into", systemImage: "arrow.triangle.merge") {
                ForEach(others) { target in
                    Button(target.name) { confirmMerge(into: target) }
                }
            }
        }
        .task { others = ((try? await api.allTopics()) ?? []).filter { $0.id != topic.id } }
        .sheet(isPresented: $isSplitting) {
            SplitForm(api: api, topic: topic, clips: Array(chosen)) {
                chosen = []
            }
        }
        .confirms($confirmation)
    }

    private func confirmMerge(into target: Topic) {
        confirmation = Confirmation(
            title: "Merge \(topic.name) into \(target.name)?",
            message: "Its clips move to \(target.name) and \(topic.name) goes away. You can't undo this.",
            button: "Merge", failure: "Couldn't merge the topics."
        ) {
            try await api.merge(topic: topic.id, into: target.id)
            dismiss()
            session.show("Merged into \(target.name).")
        }
    }
}

private struct SplitForm: View {
    let api: APIClient
    let topic: Topic
    let clips: [UUID]
    let done: () -> Void
    @Environment(Session.self) private var session
    @State private var split = TopicSplit()

    var body: some View {
        NavigationStack {
            FormSheet(
                heading: "New topic", action: "Split", failure: "Couldn't split the topic.",
                isComplete: !split.name.trimmed.isEmpty && !TopicSplit.slug(for: split.slug).isEmpty,
                save: {
                    var new = split
                    new.name = split.name.trimmed
                    new.slug = TopicSplit.slug(for: split.slug)
                    new.description = split.description.trimmed
                    new.clipIds = clips
                    try await api.split(topic: topic.id, new)
                    session.show("Split into \(new.name).")
                    session.moderationVersion += 1
                    done()
                },
                explain: { $0.complaint }
            ) {
                Section {
                    FormField("Name", text: $split.name, limit: 100)
                    FormField("Slug", text: $split.slug, limit: 100)
                    FormField("Description (optional)", text: $split.description, limit: 500, isLong: true)
                } footer: {
                    FormNote("\(clips.count.counted("clip")) will move from \(topic.name) to the new topic.")
                }
            }
            .onChange(of: split.name) { split.slug = TopicSplit.slug(for: split.name) }
        }
    }
}
