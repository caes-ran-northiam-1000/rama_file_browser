import AppKit
import SwiftUI

/// File actions, reversible mutations and folder transfers.
@MainActor
extension MainView {
    // MARK: File actions

    func handle(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .open, .openInNewTab:
            handleOpenAction(item, action: action, in: tab)
        case .pasteIntoFolder, .copy, .copyPath, .reveal:
            handleUtilityAction(item, action: action, in: tab)
        case .compress, .duplicate, .moveToBin, .rename:
            handleMutationAction(item, action: action, in: tab)
        case .getInfo, .quickActions:
            handleInspectorAction(item, action: action, in: tab)
        case .star, .unstar, .pin, .unpin:
            updateCollection(item, action: action, in: tab)
        case .addTag, .removeTag:
            handleTagAction(item, action: action, in: tab)
        }
    }

    private func handleOpenAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .open:
            open(item, in: tab)
        case .openInNewTab:
            openInNewTab(item, from: tab)
        default:
            break
        }
    }

    private func handleUtilityAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .pasteIntoFolder:
            pasteItems(into: item.url, in: tab)
        default:
            performUtilityAction(item, action: action)
        }
    }

    private func handleMutationAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .compress:
            compress(item, in: tab)
        case .duplicate:
            duplicate(item, in: tab)
        case .moveToBin:
            requestTrash(item, in: tab)
        case .rename:
            beginRename(item, in: tab)
        default:
            break
        }
    }

    private func handleInspectorAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        tab.selection = [item.id]
        window.inspectedFolderURL = nil
        switch action {
        case .getInfo:
            window.rightPanel = .info
        case .quickActions:
            window.quickActionsOpen = true
        default:
            break
        }
    }

    private func handleTagAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .addTag(let color):
            updateTag(color, on: item.url, isApplied: false, in: tab)
        case .removeTag(let color):
            updateTag(color, on: item.url, isApplied: true, in: tab)
        default:
            break
        }
    }

    func handleBackgroundAction(_ action: FolderBackgroundAction, in folder: URL, tab: TabModel) {
        switch action {
        case .newFolder:
            beginCreateFolder(in: folder, tab: tab)
        case .newFile:
            beginCreateFile(in: folder, tab: tab)
        case .paste:
            pasteItems(into: folder, in: tab)
        case .getInfo:
            tab.selection.removeAll()
            window.inspectedFolderURL = folder
            window.rightPanel = .info
        case .openInTerminal:
            openInTerminal(at: folder)
        case .showViewOptions:
            window.showViewOptions = true
        case .newTextFile:
            createTextFile(in: folder, tab: tab)
        }
    }

    private func updateCollection(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        let requiresDirectory: Bool
        switch action {
        case .pin, .unpin:
            requiresDirectory = true
        default:
            requiresDirectory = false
        }
        guard !requiresDirectory || item.isDirectory else { return }
        Task {
            do {
                try await collectionsStore.load()
                switch action {
                case .star:
                    try await collectionsStore.star(item.url)
                    recordActivity(.star, item.name)
                case .unstar:
                    try await collectionsStore.unstar(item.url)
                case .pin:
                    try await collectionsStore.pin(item.url)
                case .unpin:
                    try await collectionsStore.unpin(item.url)
                default:
                    return
                }
                await reloadCollectionIfVisible(in: tab)
            } catch { showError(error) }
        }
    }

    private func beginRename(_ item: FileItem, in tab: TabModel) {
        renameTarget = item
        renameTabID = tab.id
        renameName = item.name
        isRenamePresented = true
    }

    private func duplicate(_ item: FileItem, in tab: TabModel) {
        Task {
            let didStart = await fileOperationCenter.runBatch(title: "Duplicating item", items: [item.url]) { url in
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().duplicateUndoable(url)
                }.value
                FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
            }
            guard didStart else {
                showErrorMessage("Another file operation is already running in this window.")
                return
            }
            if case .completedWithErrors(let message) = fileOperationCenter.progress?.state {
                showErrorMessage(message)
                return
            }
            postFolderContentsChanged(item.url.deletingLastPathComponent())
            recordActivity(.duplicate, item.name, at: item.url)
            await refreshTab(id: tab.id)
        }
    }

    private func compress(_ item: FileItem, in tab: TabModel) {
        Task {
            let didStart = await fileOperationCenter.runBatch(title: "Compressing item", items: [item.url]) { url in
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().compressUndoable(url)
                }.value
                FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
            }
            guard didStart else {
                showErrorMessage("Another file operation is already running in this window.")
                return
            }
            if case .completedWithErrors(let message) = fileOperationCenter.progress?.state {
                showErrorMessage(message)
                return
            }
            postFolderContentsChanged(item.url.deletingLastPathComponent())
            await refreshTab(id: tab.id)
        }
    }

    private func requestTrash(_ item: FileItem, in tab: TabModel) {
        pendingTrash = item
        pendingTrashTabID = tab.id
        isTrashConfirmationPresented = true
    }

    private func performUtilityAction(_ item: FileItem, action: FileItemAction) {
        switch action {
        case .copy:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if !pasteboard.writeObjects([item.url as NSURL]) {
                showErrorMessage("The item could not be copied to the clipboard.")
            }
        case .copyPath:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.url.path, forType: .string)
        case .reveal:
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        default:
            break
        }
    }

    func updateTag(_ color: TagColor, on url: URL, isApplied: Bool, in tab: TabModel) {
        Task {
            do {
                try await Task.detached {
                    if isApplied {
                        try TagService().remove(color, from: url)
                    } else {
                        try TagService().add(color, to: url)
                    }
                }.value
                let change = isApplied ? "removed" : "added"
                recordActivity(.tag, "\(url.lastPathComponent): \(color.rawValue) \(change)")
                postFolderContentsChanged(url.deletingLastPathComponent())
                await load(tab, recordRecent: false)
            } catch { showError(error) }
        }
    }

    private func pasteItems(into folder: URL, in tab: TabModel) {
        let urls = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        guard !urls.isEmpty else {
            showErrorMessage("The clipboard does not contain any files to paste.")
            return
        }
        Task {
            var successful: [URL] = []
            let didStart = await fileOperationCenter.runBatch(title: "Copying items", items: urls) { url in
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().transferUndoable(url, into: folder, copy: true)
                }.value
                FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
                successful.append(url)
            }
            guard didStart else {
                showErrorMessage("Another file operation is already running in this window.")
                return
            }
            if !successful.isEmpty {
                postFolderContentsChanged(folder)
                await refreshTab(id: tab.id)
                await refreshComments(for: folder)
            }
            if case .completedWithErrors(let message) = fileOperationCenter.progress?.state {
                showErrorMessage(message)
            }
        }
    }

    func beginCreateFolder(in folder: URL?, tab: TabModel? = nil) {
        guard let folder else {
            showErrorMessage("Create folders while browsing a real folder.")
            return
        }
        pendingCreateFolderURL = folder
        pendingCreateTabID = (tab ?? selectedTab).id
        newFolderName = "Untitled Folder"
        isNewFolderPresented = true
    }

    private func beginCreateFile(in folder: URL, tab: TabModel? = nil) {
        pendingCreateFolderURL = folder
        pendingCreateTabID = (tab ?? selectedTab).id
        newFileName = "Untitled"
        isNewFilePresented = true
    }

    func createFolder() {
        guard let parent = pendingCreateFolderURL ?? folderURL(of: selectedTab) else {
            showErrorMessage("Create folders while browsing a real folder.")
            return
        }
        let name = newFolderName
        let targetTabID = pendingCreateTabID ?? selectedTab.id
        Task {
            do {
                let (_, undoOperation) = try await Task.detached { try FileOperations().createFolderUndoable(named: name, in: parent) }.value
                FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
                recordActivity(.createFolder, name)
                postFolderContentsChanged(parent)
                await refreshTab(id: targetTabID)
                newFolderName = "Untitled Folder"
                pendingCreateFolderURL = nil
                pendingCreateTabID = nil
            } catch { showError(error) }
        }
    }

    func createFile() {
        guard let parent = pendingCreateFolderURL ?? folderURL(of: selectedTab) else {
            showErrorMessage("Create files while browsing a real folder.")
            return
        }
        let name = newFileName
        let targetTabID = pendingCreateTabID ?? selectedTab.id
        Task {
            do {
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().createFileUndoable(named: name, in: parent)
                }.value
                FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
                postFolderContentsChanged(parent)
                await refreshTab(id: targetTabID)
                newFileName = "Untitled"
                pendingCreateFolderURL = nil
                pendingCreateTabID = nil
            } catch { showError(error) }
        }
    }

    private func createTextFile(in folder: URL, tab: TabModel) {
        Task {
            do {
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().createTextFileUndoable(in: folder)
                }.value
                FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
                postFolderContentsChanged(folder)
                await load(tab, recordRecent: false)
            } catch { showError(error) }
        }
    }

    private func openInTerminal(at folder: URL) {
        Task {
            do {
                let status = try await Task.detached {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                    process.arguments = ["-a", "Terminal", "--", folder.path]
                    try process.run()
                    process.waitUntilExit()
                    return process.terminationStatus
                }.value
                guard status == 0 else {
                    showErrorMessage("Terminal could not open this folder.")
                    return
                }
            } catch { showError(error) }
        }
    }

    func beginBatchRename(in tab: TabModel) {
        let urls = selectedItems(in: tab).map(\.url)
        guard urls.count > 1 else { return }
        batchRenameURLs = urls
        batchRenameTabID = tab.id
        isBatchRenamePresented = true
    }

    func performBatchRename(_ urls: [URL], options: BatchRenameOptions, in tab: TabModel) {
        guard !urls.isEmpty else { return }
        guard let invalid = BatchRenameEngine.preview(urls, options: options).first(where: { !$0.isValid }) else {
            let parent = urls[0].deletingLastPathComponent()
            Task {
                do {
                    let renamedURLs = try await renameFilesAndComments(urls, options: options, parent: parent)
                    registerBatchRenameUndo(originals: urls, renamed: renamedURLs, parent: parent)
                    recordActivity(.rename, "Batch renamed \(urls.count) items", at: parent)
                    postFolderContentsChanged(parent)
                    await refreshComments(for: parent)
                    await refreshTab(id: tab.id)
                } catch {
                    showError(error)
                }
            }
            return
        }
        showErrorMessage(invalid.issue ?? "Review the batch rename preview.")
    }

    private func renameFilesAndComments(
        _ originals: [URL],
        options: BatchRenameOptions,
        parent: URL
    ) async throws -> [URL] {
        let renamedURLs = try await Task.detached {
            try FileOperations().batchRename(originals, options: options)
        }.value
        let mapping = Dictionary(uniqueKeysWithValues: zip(originals, renamedURLs).map {
            ($0.lastPathComponent, $1.lastPathComponent)
        })
        do {
            try await commentsIndex.renameItems(mapping, in: parent)
        } catch {
            try await rollBackBatchRename(renamed: renamedURLs, originals: originals)
            throw error
        }
        return renamedURLs
    }

    private func rollBackBatchRename(renamed: [URL], originals: [URL]) async throws {
        let rollback = zip(renamed, originals).map {
            FileRenameMove(source: $0.0, destination: $0.1)
        }
        do {
            try await Task.detached { try FileOperations().renameItems(rollback) }.value
        } catch {
            throw FileOperationError.failed(
                "Comments could not be migrated and the file rollback was incomplete: \(error.localizedDescription)"
            )
        }
    }

    private func registerBatchRenameUndo(originals: [URL], renamed: [URL], parent: URL) {
        let mapping = Dictionary(uniqueKeysWithValues: zip(originals, renamed).map {
            ($0.lastPathComponent, $1.lastPathComponent)
        })
        let reverseMapping = Dictionary(uniqueKeysWithValues: mapping.map { ($0.value, $0.key) })
        let forwardMoves = zip(originals, renamed).map {
            FileRenameMove(source: $0.0, destination: $0.1)
        }
        let reverseMoves = zip(renamed, originals).map {
            FileRenameMove(source: $0.0, destination: $0.1)
        }
        let commentsStore = commentsIndex
        let undo = UndoableOperation(label: "Batch Rename") {
            try FileOperations().renameItems(reverseMoves)
            do {
                try await commentsStore.renameItems(reverseMapping, in: parent)
                NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
            } catch {
                _ = try? FileOperations().renameItems(forwardMoves)
                throw error
            }
        }
        FileUndoCoordinator.shared.register(undo, with: undoManager)
    }

    func renameItem() {
        guard let item = renameTarget else { return }
        let newName = renameName
        let targetTabID = renameTabID ?? selectedTab.id
        Task {
            do {
                let (renamedURL, fileUndo) = try await Task.detached {
                    try FileOperations().renameUndoable(item.url, to: newName)
                }.value
                let parentFolder = item.url.deletingLastPathComponent()
                do {
                    try await commentsIndex.renameItem(from: item.name, to: newName, in: parentFolder)
                    NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
                } catch {
                    do {
                        _ = try await Task.detached {
                            try FileOperations().rename(renamedURL, to: item.name)
                        }.value
                    } catch {
                        showErrorMessage("The file was renamed, but its comments could not be migrated and the file could not be restored: \(error.localizedDescription)")
                        return
                    }
                    throw error
                }
                let combinedUndo = UndoableOperation(label: fileUndo.label) {
                    try await fileUndo.undo()
                    do {
                        try await commentsIndex.renameItem(from: newName, to: item.name, in: parentFolder)
                        NotificationCenter.default.post(name: .rbwmCommentsChanged, object: nil)
                    } catch {
                        // Best-effort rollback keeps the file name aligned with the comments key.
                        _ = try? FileOperations().rename(item.url, to: newName)
                        throw error
                    }
                }
                FileUndoCoordinator.shared.register(combinedUndo, with: undoManager)
                recordActivity(.rename, "\(item.name) → \(newName)", at: renamedURL)
                postFolderContentsChanged(parentFolder)
                renameTarget = nil
                renameTabID = nil
                await refreshTab(id: targetTabID)
            } catch { showError(error) }
        }
    }

    func trashItem() {
        guard let item = pendingTrash else { return }
        pendingTrash = nil
        isTrashConfirmationPresented = false
        let targetTabID = pendingTrashTabID ?? selectedTab.id
        pendingTrashTabID = nil
        Task {
            do {
                if let undoOperation = try await Task.detached(operation: { try FileOperations().trashUndoable(item.url) }).value {
                    FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
                }
                postFolderContentsChanged(item.url.deletingLastPathComponent())
                recordActivity(.moveToBin, item.name, at: item.url)
                await refreshTab(id: targetTabID)
            } catch { showError(error) }
        }
    }

    func transfer(_ urls: [URL], into folder: URL, in tab: TabModel) {
        guard !urls.isEmpty else { return }
        Task {
            var moved: [URL] = []
            let didStart = await fileOperationCenter.runBatch(title: "Moving items", items: urls) { url in
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().transferUndoable(url, into: folder, copy: false)
                }.value
                FileUndoCoordinator.shared.register(undoOperation, with: undoManager)
                moved.append(url)
            }
            guard didStart else {
                showErrorMessage("Another file operation is already running in this window.")
                return
            }
            if !moved.isEmpty {
                recordActivity(.move, moved.map(\.lastPathComponent).joined(separator: ", "), at: folder)
                postFolderContentsChanged(folder)
                for url in moved { postFolderContentsChanged(url.deletingLastPathComponent()) }
                await refreshTab(id: tab.id)
                await refreshComments(for: folderURL(of: tab))
            }
            if case .completedWithErrors(let message) = fileOperationCenter.progress?.state {
                showErrorMessage(message)
            }
        }
    }

    private func postFolderContentsChanged(_ folder: URL) {
        NotificationCenter.default.post(name: .rbwmFolderContentsChanged, object: folder)
    }

}
