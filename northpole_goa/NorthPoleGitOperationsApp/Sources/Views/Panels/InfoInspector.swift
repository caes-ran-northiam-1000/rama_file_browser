import AppKit
import SwiftUI

/// Metadata inspector for the selected filesystem item.
struct InfoInspector: View {
    let item: FileItem?
    let folderURL: URL?
    var onClose: () -> Void = {}

    @State private var metadata: FileMetadata?
    @State private var metadataError: String?
    @State private var commentsFile = CommentsFile()
    @State private var draft = ""
    @State private var loadError: CommentsError?
    @State private var statusMessage: String?
    @State private var isSaving = false
    @State private var editingCommentID: UUID?
    @State private var editDraft = ""
    @State private var replyTargetID: UUID?
    @State private var replyDraft = ""
    @State private var store = CommentsStore.shared
    @State private var folderSizeResult: FolderSizeResult?
    @State private var folderSizeProgress: FolderSizeProgress?
    @State private var folderSizeError: String?
    @State private var folderSizeRequestToken = 0
    @State private var folderSizeRequestedURL: URL?
    @State private var folderSizeIsCalculating = false
    @State private var isLargeTextPreviewPresented = false
    @State private var isGitFileHistoryPresented = false
    @State private var isZipArchivePresented = false
    @State private var isDuplicateFinderPresented = false

    private var inspectedURL: URL? { item?.url ?? folderURL }
    private var displayedName: String { item?.name ?? folderURL?.lastPathComponent ?? "Get Info" }
    private var itemName: String? { item?.name }
    private var inspectedDirectory: Bool { item?.isDirectory ?? (folderURL != nil) }
    private var folderSizeTaskKey: String {
        "\(inspectedURL?.standardizedFileURL.path ?? "")|\(folderSizeRequestToken)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    if let item {
                        SystemFileIcon(item: item, size: 44)
                        Text(displayedName).rbwmFont(size: 17, weight: .semibold).lineLimit(2).textSelection(.enabled)
                    } else if folderURL != nil {
                        SystemFolderIcon(size: 36)
                        Text(displayedName).rbwmFont(size: 17, weight: .semibold).lineLimit(2).textSelection(.enabled)
                    } else {
                        Image(systemName: "info.circle").rbwmFont(size: 22, weight: .bold)
                        Text("Get Info").rbwmFont(size: 17, weight: .semibold)
                    }
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.textPrimary)
                            .frame(width: 20, height: 20)
                            .background(Circle().fill(Color.secondary.opacity(0.2)))
                    }
                    .buttonStyle(.plain)
                    .help("Close panel")
                }
                Divider()
                if let inspectedURL {
                    if let item {
                        metadataRow("Kind", value: item.isDirectory ? "Folder" : item.kind)
                        metadataRow("Size", value: item.isDirectory ? "—" : ByteFormat.string(from: item.size))
                        metadataRow("Modified", value: item.modified?.formatted(date: .long, time: .shortened) ?? "Unknown")
                    } else {
                        metadataRow("Kind", value: "Folder")
                    }
                    metadataRow("Location", value: inspectedURL.deletingLastPathComponent().path)
                    metadataRow("Path", value: inspectedURL.path)
                        .textSelection(.enabled)
                    if let metadata {
                        Divider()
                        metadataSection(metadata)
                    } else if let metadataError {
                        Text(metadataError).rbwmFont(size: 12).foregroundStyle(.red)
                    } else {
                        ProgressView("Loading metadata…").rbwmFont(size: 12)
                    }
                    HStack {
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([inspectedURL]) }
                        Button("Copy Path") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(inspectedURL.path, forType: .string)
                        }
                    }
                    .buttonStyle(.bordered)
                    if inspectedDirectory {
                        folderSizeSection
                    } else if let item {
                        fileToolsSection(for: item)
                    }
                } else {
                    Text("Select a file or folder to inspect its metadata.")
                        .rbwmFont(size: 14)
                        .foregroundStyle(Color.textSecondary)
                }
                Divider()
                commentsSection
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("inspector.details")
        }
        .task(id: metadataTaskKey) {
            guard let inspectedURL else {
                metadata = nil
                metadataError = nil
                return
            }
            do {
                metadata = try await FileMetadataService().metadata(for: inspectedURL)
                metadataError = nil
            } catch {
                metadata = nil
                metadataError = error.localizedDescription
            }
        }
        .task(id: commentsTaskKey) { await loadComments() }
        .sheet(isPresented: $isLargeTextPreviewPresented) {
            if let inspectedURL {
                LargeTextFileViewer(url: inspectedURL)
                    .id(inspectedURL.standardizedFileURL.path)
            }
        }
        .sheet(isPresented: $isGitFileHistoryPresented) {
            if let item, !item.isDirectory {
                GitFileHistorySheet(fileURL: item.url)
                    .id(item.url.standardizedFileURL.path)
            }
        }
        .sheet(isPresented: $isZipArchivePresented) {
            if let item, !item.isDirectory {
                ZipArchiveBrowserSheet(archiveURL: item.url)
                    .id(item.url.standardizedFileURL.path)
            }
        }
        .sheet(isPresented: $isDuplicateFinderPresented) {
            if let inspectedURL, inspectedDirectory {
                DuplicateFilesSheet(rootURL: inspectedURL)
                    .id(inspectedURL.standardizedFileURL.path)
            }
        }
        .task(id: folderSizeTaskKey) {
            guard folderSizeRequestToken > 0,
                  let requestedURL = folderSizeRequestedURL,
                  requestedURL.standardizedFileURL == inspectedURL?.standardizedFileURL else { return }
            folderSizeResult = nil
            folderSizeProgress = nil
            folderSizeError = nil
            folderSizeIsCalculating = true
            defer { folderSizeIsCalculating = false }
            do {
                folderSizeResult = try await FolderSizeService().calculate(requestedURL) { progress in
                    folderSizeProgress = progress
                }
            } catch is CancellationError {
                // A changed selection cancels the previous folder scan.
            } catch {
                folderSizeError = error.localizedDescription
            }
        }
        .onChange(of: inspectedURL?.standardizedFileURL.path) { _, _ in
            folderSizeResult = nil
            folderSizeProgress = nil
            folderSizeError = nil
            folderSizeRequestedURL = nil
        }
    }

    private var folderSizeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text("Folder size").rbwmFont(size: 12, weight: .semibold)
                Spacer()
                Button {
                    isDuplicateFinderPresented = true
                } label: {
                    Label("Find Duplicates", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .disabled(inspectedURL == nil)
                .accessibilityIdentifier("inspector.duplicates.open")
                Button {
                    folderSizeRequestedURL = inspectedURL
                    folderSizeRequestToken += 1
                } label: {
                    Label(folderSizeResult == nil ? "Calculate" : "Recalculate", systemImage: "arrow.trianglehead.2.clockwise.rotate.90")
                }
                .buttonStyle(.borderless)
                .disabled(folderSizeIsCalculating || inspectedURL == nil)
                .accessibilityIdentifier("inspector.folderSize.calculate")
            }
            if folderSizeIsCalculating {
                if let progress = folderSizeProgress {
                    ProgressView()
                    Text("\(progress.visitedEntries.formatted()) entries examined")
                        .rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                } else {
                    ProgressView("Calculating folder size…").rbwmFont(size: 12)
                }
            }
            if let folderSizeError {
                Text(folderSizeError).rbwmFont(size: 12).foregroundStyle(.red).textSelection(.enabled)
            }
            if let folderSizeResult {
                metadataRow("Files / Folders", value: "\(folderSizeResult.files.formatted()) / \(folderSizeResult.directories.formatted())")
                metadataRow("Symbolic links", value: folderSizeResult.symbolicLinks.formatted())
                metadataRow("Logical size", value: ByteFormat.string(from: folderSizeResult.logicalBytes))
                metadataRow("Size on disk", value: ByteFormat.string(from: folderSizeResult.allocatedBytes))
                if !folderSizeResult.typeUsage.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("By file type").rbwmFont(size: 12, weight: .semibold)
                        ForEach(folderSizeResult.typeUsage) { usage in
                            HStack(spacing: 8) {
                                Text(usage.fileExtension).lineLimit(1)
                                Text("\(usage.files) files").foregroundStyle(Color.textSecondary)
                                Spacer(minLength: 0)
                                Text(ByteFormat.string(from: usage.logicalBytes)).monospacedDigit()
                            }
                            .rbwmFont(size: 12)
                        }
                    }
                }
                if !folderSizeResult.largestFiles.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Largest files").rbwmFont(size: 12, weight: .semibold)
                        ForEach(folderSizeResult.largestFiles.prefix(5)) { file in
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([file.url])
                            } label: {
                                HStack(spacing: 8) {
                                    Text(file.name).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Text(ByteFormat.string(from: file.logicalBytes)).monospacedDigit()
                                }
                                .rbwmFont(size: 12)
                            }
                            .buttonStyle(.plain)
                            .help(file.url.path)
                        }
                    }
                }
                if folderSizeResult.unreadableEntries > 0 {
                    metadataRow("Unreadable entries", value: folderSizeResult.unreadableEntries.formatted())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hard links are counted once for allocated size. APFS clones may share physical extents.")
                    Text("Allocated bytes are an estimate rather than exclusive disk ownership.")
                }
                .rbwmFont(size: 11)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func fileToolsSection(for item: FileItem) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            Button {
                isGitFileHistoryPresented = true
            } label: {
                Label("Git history & blame…", systemImage: "clock.arrow.circlepath")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("inspector.gitFileHistory")
            if (item.size ?? 0) >= LargeTextFileService.previewThreshold {
                Button {
                    isLargeTextPreviewPresented = true
                } label: {
                    Label("Preview large text file…", systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("inspector.largeText.preview")
            }
            if item.url.pathExtension.lowercased() == "zip" {
                Button {
                    isZipArchivePresented = true
                } label: {
                    Label("Browse ZIP archive…", systemImage: "archivebox")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("inspector.zipArchive")
            }
        }
    }

    private var metadataTaskKey: String {
        inspectedURL?.standardizedFileURL.path ?? ""
    }

    private var commentsTaskKey: String {
        "\(folderURL?.path ?? "")|\(itemName ?? "")"
    }

    @ViewBuilder
    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Comments")
                .rbwmFont(size: 17, weight: .semibold)
            if let loadError {
                Text(loadError.userMessage)
                    .rbwmFont(size: 14)
                    .foregroundStyle(Color.textSecondary)
                if let folderURL {
                    Button("Reveal comments file in Finder") {
                        CommentsPanel.reveal(CommentsStore.shared.fileURL(in: folderURL))
                    }
                }
            } else if folderURL == nil {
                Text("Open a folder to view local item comments.")
                    .rbwmFont(size: 14)
                    .foregroundStyle(Color.textSecondary)
            } else if let itemName {
                let comments = commentsFile.items[itemName] ?? []
                if comments.isEmpty {
                    Text("No comments yet")
                        .rbwmFont(size: 14)
                        .foregroundStyle(Color.textSecondary)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(comments.sorted { $0.createdAt < $1.createdAt }) { comment in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(comment.authorName).rbwmFont(size: 12, weight: .semibold)
                                    Spacer()
                                    Text(comment.createdAt, style: .date).rbwmFont(size: 11).foregroundStyle(.secondary)
                                }
                                if editingCommentID == comment.id {
                                    TextEditor(text: $editDraft).frame(minHeight: 52, maxHeight: 90).rbwmTextInputShortcutScope()
                                    HStack {
                                        Button("Save") { Task { await saveEdit(comment.id) } }
                                        Button("Cancel") { editingCommentID = nil }
                                    }
                                } else {
                                    Text(comment.text).rbwmFont(size: 14).textSelection(.enabled)
                                    if comment.authorId == CommentIdentity.currentID {
                                        HStack {
                                            Button("Edit") { editingCommentID = comment.id; editDraft = comment.text }
                                            Button("Delete", role: .destructive) { Task { await deleteComment(comment.id) } }
                                        }
                                        .buttonStyle(.borderless)
                                        .rbwmFont(size: 12)
                                    }
                                }
                                ForEach(comment.replies) { reply in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("↳ \(reply.authorName)").rbwmFont(size: 12, weight: .semibold)
                                        if editingCommentID == reply.id {
                                            TextEditor(text: $editDraft).frame(minHeight: 44, maxHeight: 76).rbwmTextInputShortcutScope()
                                            HStack {
                                                Button("Save") { Task { await saveEdit(reply.id) } }
                                                Button("Cancel") { editingCommentID = nil }
                                            }
                                        } else {
                                            Text(reply.text).rbwmFont(size: 12).textSelection(.enabled)
                                            if reply.authorId == CommentIdentity.currentID {
                                                HStack {
                                                    Button("Edit reply") { editingCommentID = reply.id; editDraft = reply.text }
                                                    Button("Delete reply", role: .destructive) { Task { await deleteComment(reply.id) } }
                                                }
                                                .buttonStyle(.borderless)
                                                .rbwmFont(size: 11)
                                            }
                                        }
                                    }
                                    .padding(.leading, 10)
                                }
                                Button("Reply") {
                                    replyTargetID = comment.id
                                    replyDraft = ""
                                }
                                .buttonStyle(.borderless)
                                .rbwmFont(size: 12)
                                if replyTargetID == comment.id {
                                    TextField("Write a reply…", text: $replyDraft)
                                        .rbwmTextInputShortcutScope()
                                        .textFieldStyle(.roundedBorder)
                                    HStack {
                                        Button("Send") { Task { await postReply(to: comment.id) } }
                                            .disabled(replyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                                        Button("Cancel") { replyTargetID = nil }
                                            .buttonStyle(.borderless)
                                    }
                                }
                            }
                            .padding(8)
                            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                TextEditor(text: $draft)
                    .rbwmTextInputShortcutScope()
                    .rbwmFont(size: 14)
                    .frame(minHeight: 72, maxHeight: 120)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                HStack {
                    if let statusMessage { Text(statusMessage).rbwmFont(size: 12).foregroundStyle(.secondary) }
                    Spacer()
                    Button("Post") { Task { await postComment() } }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            } else {
                Text("Select a file to view or add comments.")
                    .rbwmFont(size: 14)
                    .foregroundStyle(Color.textSecondary)
            }
        }
    }

    private func loadComments() async {
        guard let folderURL else {
            commentsFile = CommentsFile()
            loadError = nil
            statusMessage = nil
            return
        }
        do {
            commentsFile = try await store.load(in: folderURL)
            loadError = nil
        } catch let error as CommentsError {
            loadError = error
        } catch {
            loadError = .unreadable(CommentsStore.shared.fileURL(in: folderURL))
        }
    }

    private func saveEdit(_ id: UUID) async {
        guard let folderURL, let itemName else { return }
        do {
            try await store.editComment(id, itemNamed: itemName, text: editDraft, in: folderURL)
            NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
            editingCommentID = nil
            await loadComments()
        } catch { statusMessage = error.localizedDescription }
    }

    private func deleteComment(_ id: UUID) async {
        guard let folderURL, let itemName else { return }
        do {
            try await store.deleteComment(id, itemNamed: itemName, in: folderURL)
            NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
            await loadComments()
        } catch { statusMessage = error.localizedDescription }
    }

    private func postComment() async {
        guard let folderURL, let itemName else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSaving = true
        defer { isSaving = false }
        let name = UserDefaults.standard.string(forKey: "rbwm.commentsDisplayName") ?? NSUserName()
        let comment = Comment(
            id: UUID(), authorId: CommentIdentity.currentID, authorName: name,
            createdAt: Date(), editedAt: nil, text: text, replies: []
        )
        do {
            try await store.addComment(comment, toItemNamed: itemName, in: folderURL)
            NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
            draft = ""
            statusMessage = String(localized: "Comment saved locally")
            await loadComments()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func postReply(to rootID: UUID) async {
        guard let folderURL, let itemName else { return }
        let text = replyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSaving = true
        defer { isSaving = false }
        let displayName = UserDefaults.standard.string(forKey: "rbwm.commentsDisplayName") ?? NSUserName()
        let reply = Comment(
            id: UUID(), authorId: CommentIdentity.currentID, authorName: displayName,
            createdAt: Date(), editedAt: nil, text: text, replies: []
        )
        do {
            try await store.addReply(reply, toThread: rootID, itemNamed: itemName, in: folderURL)
            NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
            replyTargetID = nil
            replyDraft = ""
            statusMessage = String(localized: "Reply saved locally")
            await loadComments()
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func metadataSection(_ value: FileMetadata) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("More Information")
                .rbwmFont(size: 12, weight: .semibold)
                .accessibilityIdentifier("inspector.metadata.heading")
            metadataRow("Created", value: value.createdAt?.formatted(date: .long, time: .shortened) ?? "Unknown")
            metadataRow("Accessed", value: value.accessedAt?.formatted(date: .long, time: .shortened) ?? "Unknown")
            metadataRow("Allocated", value: value.allocatedSize.map { ByteFormat.string(from: $0) } ?? "Unknown")
            metadataRow("Kind / UTI", value: [value.kind, value.typeIdentifier].compactMap { $0 }.joined(separator: " · "))
            metadataRow("Owner / Group", value: [value.owner, value.group].compactMap { $0 }.joined(separator: " / "))
            metadataRow("Permissions", value: value.permissions ?? "Unknown")
            metadataRow("Volume", value: value.volumeName ?? "Unknown")
            metadataRow("Inode / Links", value: [
                value.inode.map(String.init),
                value.linkCount.map(String.init)
            ].compactMap { $0 }.joined(separator: " / "))
            metadataRow("Access", value: [
                value.isReadable ? "Read" : nil,
                value.isWritable ? "Write" : nil,
                value.isExecutable ? "Execute" : nil
            ].compactMap { $0 }.joined(separator: ", "))
            if value.isSymbolicLink, let destination = value.symbolicLinkDestination {
                metadataRow("Link Target", value: destination)
            }
        }
    }

    private func metadataRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            Text(value).rbwmFont(size: 14).lineLimit(3).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("inspector.row.\(title.replacingOccurrences(of: " ", with: "-").lowercased())")
    }
}

#if DEBUG
#Preview {
    InfoInspector(item: PreviewFixtures.fileItems[0], folderURL: nil)
}
#endif
