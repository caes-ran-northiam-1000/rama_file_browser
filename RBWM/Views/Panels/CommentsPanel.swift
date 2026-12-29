import AppKit
import SwiftUI

/// Per-folder comments stored in private Application Support data (never written until a comment is posted).
struct CommentsPanel: View {
    let itemName: String?
    let folderURL: URL?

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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(itemName.map { "Comments · \($0)" } ?? "Comments")
                .rbwmFont(size: 17, weight: .semibold)
                .lineLimit(1)
                .truncationMode(.middle)
            Divider()
            if let loadError {
                Text(loadError.userMessage)
                    .rbwmFont(size: 14)
                    .foregroundStyle(Color.textSecondary)
                if let folderURL {
                    Button("Reveal local comments data in Finder") {
                        Self.reveal(CommentsStore.shared.fileURL(in: folderURL))
                    }
                }
            } else if folderURL == nil {
                ContentUnavailableView(
                    "Comments unavailable",
                    systemImage: "bubble.left",
                    description: Text("Open a folder to view its local item comments.")
                )
            } else if let itemName {
                let comments = commentsFile.items[itemName] ?? []
                if comments.isEmpty {
                    ContentUnavailableView(
                        "No comments yet",
                        systemImage: "bubble.left",
                        description: Text("Add a note about this item. Comments are stored locally on this Mac and are not synced with the folder.")
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(comments.sorted { $0.createdAt < $1.createdAt }) { comment in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(comment.authorName).rbwmFont(size: 12, weight: .semibold)
                                        Spacer()
                                        Text(comment.createdAt, style: .date).rbwmFont(size: 11).foregroundStyle(.secondary)
                                    }
                                    if editingCommentID == comment.id {
                                        VStack(spacing: 6) {
                                            TextEditor(text: $editDraft).frame(minHeight: 52, maxHeight: 90).rbwmTextInputShortcutScope()
                                            HStack {
                                                Button("Save") { Task { await saveEdit(comment.id) } }
                                                Button("Cancel") { editingCommentID = nil }
                                            }
                                        }
                                        .transition(.opacity.combined(with: .move(edge: .top)))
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
                                    Group {
                                        if replyTargetID == comment.id {
                                            VStack(spacing: 6) {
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
                                    }
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                                }
                                .padding(8)
                                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                                .rbwmAnimate(
                                    "\(editingCommentID == comment.id)|\(replyTargetID == comment.id)",
                                    using: RBWMMotion.disclosure
                                )
                            }
                        }
                    }
                }
                TextEditor(text: $draft)
                    .rbwmTextInputShortcutScope()
                    .rbwmFont(size: 14)
                    .frame(minHeight: 72, maxHeight: 120)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.25)))
                HStack {
                    if let statusMessage {
                        Text(statusMessage)
                            .rbwmFont(size: 12)
                            .foregroundStyle(.secondary)
                            .transition(.opacity)
                    }
                    Spacer()
                    Button("Post") { Task { await postComment() } }
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
                .rbwmAnimate(statusMessage != nil, using: RBWMMotion.disclosure)
            } else {
                Text("Select a file to view or add comments.")
                    .rbwmFont(size: 14)
                    .foregroundStyle(Color.textSecondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: taskKey) { await loadComments() }
    }

    private var taskKey: String {
        "\(folderURL?.path ?? "")|\(itemName ?? "")"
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

    static func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

#if DEBUG
#Preview {
    CommentsPanel(itemName: PreviewFixtures.fileItems[0].name, folderURL: PreviewFixtures.folderURL)
        .frame(width: 320, height: 500)
}
#endif
