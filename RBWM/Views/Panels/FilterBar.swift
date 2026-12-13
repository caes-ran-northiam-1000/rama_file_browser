import SwiftUI

/// Compact filter controls. Multiple active filters are combined with AND.
struct FilterBar: View {
    @Bindable var tab: TabModel

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                Section("File type") {
                    ForEach(TypeFilter.allCases, id: \.self) { filter in
                        Toggle(filter.rawValue.capitalized, isOn: binding(for: filter))
                    }
                }
                Section("Modified") {
                    Button("Any date") { tab.filters.date = nil }
                    Button("Today") { tab.filters.date = .today }
                    Button("Yesterday") { tab.filters.date = .yesterday }
                    Button("Past week") { tab.filters.date = .pastWeek }
                    Button("Past month") { tab.filters.date = .pastMonth }
                }
                Section("Size") {
                    Button("Any size") { tab.filters.size = nil }
                    Button("Small (under 1 MB)") { tab.filters.size = .small }
                    Button("Medium (1–100 MB)") { tab.filters.size = .medium }
                    Button("Large (100 MB or more)") { tab.filters.size = .large }
                }
                Section("Tags") {
                    ForEach(TagColor.allCases, id: \.self) { color in
                        Toggle(color.rawValue.capitalized, isOn: tagBinding(for: color))
                    }
                }
                if FeatureFlags.gitEnabled {
                    Section("Git status") {
                        ForEach(GitFilter.allCases, id: \.self) { filter in
                            Toggle(filter.displayName, isOn: gitBinding(for: filter))
                        }
                    }
                }
                if FeatureFlags.commentsEnabled {
                    Section("Comments") {
                        Picker("Comment presence", selection: commentBinding) {
                            Text("Any").tag(CommentFilter?.none)
                            Text("Has comments").tag(CommentFilter?.some(.hasComments))
                            Text("No comments").tag(CommentFilter?.some(.noComments))
                        }
                    }
                }
                Divider()
                Button("Clear all filters", role: .destructive) { tab.filters = FilterSet() }
                    .disabled(tab.filters.isEmpty)
            } label: {
                Label("Filters", systemImage: "line.3.horizontal.decrease.circle")
            }
            .menuStyle(.borderlessButton)

            if !tab.filters.isEmpty {
                Text(activeDescription)
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
                    .lineLimit(1)
                Button("Clear") { tab.filters = FilterSet() }
                    .buttonStyle(.link)
                    .font(.caption)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    private var activeDescription: String {
        var values = tab.filters.types.map { $0.rawValue.capitalized }
        if let date = tab.filters.date { values.append(String(describing: date).capitalized) }
        if let size = tab.filters.size { values.append(String(describing: size).capitalized) }
        values.append(contentsOf: tab.filters.tags.map { "Tag: \($0.rawValue)" })
        if FeatureFlags.gitEnabled {
            values.append(contentsOf: tab.filters.git.map { "Git: \($0.rawValue)" })
        }
        if FeatureFlags.commentsEnabled, let comments = tab.filters.comments {
            values.append("Comments: \(comments == .hasComments ? "yes" : "no")")
        }
        return values.joined(separator: " · ")
    }

    private func binding(for filter: TypeFilter) -> Binding<Bool> {
        Binding(
            get: { tab.filters.types.contains(filter) },
            set: { enabled in
                if enabled { tab.filters.types.insert(filter) } else { tab.filters.types.remove(filter) }
            }
        )
    }

    private func tagBinding(for color: TagColor) -> Binding<Bool> {
        Binding(
            get: { tab.filters.tags.contains(color) },
            set: { enabled in
                if enabled { tab.filters.tags.insert(color) } else { tab.filters.tags.remove(color) }
            }
        )
    }

    private func gitBinding(for filter: GitFilter) -> Binding<Bool> {
        Binding(
            get: { tab.filters.git.contains(filter) },
            set: { enabled in
                if enabled { tab.filters.git.insert(filter) } else { tab.filters.git.remove(filter) }
            }
        )
    }

    private var commentBinding: Binding<CommentFilter?> {
        Binding(get: { tab.filters.comments }, set: { tab.filters.comments = $0 })
    }
}

#if DEBUG
#Preview {
    FilterBar(tab: TabModel(location: PreviewFixtures.location, viewMode: .grid))
}
#endif
