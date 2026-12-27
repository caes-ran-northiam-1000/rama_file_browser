import AppKit
import SwiftUI

private enum BrowserPasteboardType {
    static let cut = NSPasteboard.PasteboardType("com.rama.rbwm.cut")
}

private func commentsRenameUndoCommand(
    store: CommentsStore,
    from oldName: String,
    to newName: String,
    in folder: URL
) -> UndoableOperation {
    UndoableOperation(label: "Rename") {
        try await store.renameItem(from: oldName, to: newName, in: folder)
        return commentsRenameUndoCommand(store: store, from: newName, to: oldName, in: folder)
    }
}

private func folderCommentsTransferUndoCommand(
    store: CommentsStore,
    from sourceStoreURL: URL,
    to destinationStoreURL: URL
) -> UndoableOperation {
    UndoableOperation(label: "Move") {
        try await store.moveFolderStore(from: destinationStoreURL, to: sourceStoreURL)
        return folderCommentsTransferUndoCommand(
            store: store,
            from: destinationStoreURL,
            to: sourceStoreURL
        )
    }
}

private struct ConflictTransferWorkItem: Sendable {
    let source: URL
    let destinationFolder: URL
    let resolution: FileConflictResolution
    let conflict: FileConflict?
}

private func makeConflictTransferWorkItems(
    sources: [URL],
    into folder: URL,
    isCopy: Bool,
    resolutions: [String: FileConflictResolution],
    conflicts: [String: FileConflict]
) throws -> [ConflictTransferWorkItem] {
    var workItems: [ConflictTransferWorkItem] = []
    for source in sources {
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        let resolution = resolutions[destination.standardizedFileURL.path] ?? .keepBoth
        switch resolution {
        case .skip:
            continue
        case .mergeDirectories:
            guard isCopy,
                  FileConflictPlanner.isMergeableDirectory(source),
                  FileConflictPlanner.isMergeableDirectory(destination) else {
                throw FileOperationError.failed("Only ordinary folders can be merged during a copy.")
            }
            try appendMergedFolderContents(source, into: destination, workItems: &workItems)
        case .keepBoth, .replace:
            workItems.append(
                ConflictTransferWorkItem(
                    source: source,
                    destinationFolder: folder,
                    resolution: resolution,
                    conflict: conflicts[destination.standardizedFileURL.path]
                )
            )
        }
    }
    return workItems
}

private func appendMergedFolderContents(
    _ sourceFolder: URL,
    into destinationFolder: URL,
    workItems: inout [ConflictTransferWorkItem]
) throws {
    let children = try FileManager.default.contentsOfDirectory(
        at: sourceFolder,
        includingPropertiesForKeys: nil,
        options: []
    )
    for child in children {
        let destination = destinationFolder.appendingPathComponent(child.lastPathComponent)
        if FileConflictPlanner.isMergeableDirectory(child),
           FileConflictPlanner.isMergeableDirectory(destination) {
            try appendMergedFolderContents(child, into: destination, workItems: &workItems)
        } else {
            workItems.append(
                ConflictTransferWorkItem(
                    source: child,
                    destinationFolder: destinationFolder,
                    resolution: .keepBoth,
                    conflict: nil
                )
            )
        }
    }
}

/// File actions, reversible mutations and folder transfers.
@MainActor
extension MainView {
    // MARK: File actions

    private func registerUndoBatch(_ operations: [UndoableOperation], action: String) async {
        guard !operations.isEmpty else { return }
        let label = operations.count == 1 ? action : "\(action) \(operations.count) Items"
        await FileUndoCoordinator.shared.registerDurably(
            UndoableOperation.grouped(label: label, operations: operations),
            with: undoManager
        )
    }

    func handle(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .open, .openInNewTab, .openWith:
            handleOpenAction(item, action: action, in: tab)
        case .openInTerminal:
            openInTerminal(at: item.url)
        case .pasteIntoFolder, .copy, .copyPath, .reveal, .toggleFinderTag, .clearFinderTags:
            handleUtilityAction(item, action: action, in: tab)
        case .compress, .duplicate, .moveToBin, .rename:
            handleMutationAction(item, action: action, in: tab)
        case .getInfo, .quickActions:
            handleInspectorAction(item, action: action, in: tab)
        case .addToFavorites:
            Task {
                do {
                    try await SidebarStore.shared.add(item.url)
                } catch {
                    showError(error)
                }
            }
        case .pin, .unpin:
            let shouldPin: Bool
            if case .pin = action {
                shouldPin = true
            } else {
                shouldPin = false
            }
            Task {
                do {
                    try await PinnedStore.shared.setPinned(item.url, isPinned: shouldPin)
                } catch {
                    showError(error)
                }
            }
        }
    }

    private func handleOpenAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .open:
            open(item, in: tab)
        case .openInNewTab:
            openInNewTab(item, from: tab)
        case .openWith(let applicationURL):
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.open([item.url], withApplicationAt: applicationURL, configuration: configuration) { _, error in
                guard let error else { return }
                let message = error.localizedDescription
                Task { @MainActor in
                    NSApp.presentError(NSError(domain: "RBWMOpenWith", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
                }
            }
        default:
            break
        }
    }

    private func handleUtilityAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .pasteIntoFolder:
            pasteItems(into: item.url, in: tab)
        default:
            performUtilityAction(item, action: action, in: tab)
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

    func beginRename(_ item: FileItem, in tab: TabModel) {
        renameTarget = item
        renameTabID = tab.id
        renameName = item.name
        isRenamePresented = true
    }

    func duplicate(_ item: FileItem, in tab: TabModel) {
        Task {
            let estimates = await FileTransferEstimator.estimateBytes(for: [item.url])
            let result = await fileOperationCenter.runBatchWithByteProgress(
                title: "Duplicating item",
                items: [item.url],
                bytesTotal: estimates[item.url] ?? 0,
                retryFailedItems: false
            ) { url, reportBytes in
                let (duplicateURL, undoOperation) = try await Task.detached {
                    try FileOperations().duplicateUndoable(url, onBytesCopied: reportBytes)
                }.value
                let colorCopies = [FolderColorPathMove(source: url, destination: duplicateURL)]
                FolderColorStore.shared.copySubtrees(colorCopies)
                let colorUndo = FolderColorStore.shared.copyUndoCommand(copies: colorCopies)
                let combinedUndo = UndoableOperation.grouped(
                    label: undoOperation.label,
                    operations: [undoOperation, colorUndo]
                )
                await FileUndoCoordinator.shared.registerDurably(combinedUndo, with: undoManager)
                postFolderContentsChanged(duplicateURL.deletingLastPathComponent())
                recordActivity(.duplicate, duplicateURL.lastPathComponent, at: duplicateURL)
                await refreshTab(id: tab.id)
            }

            if let message = result.errorMessage {
                showErrorMessage(message)
            }
        }
    }

    private func compress(_ item: FileItem, in tab: TabModel) {
        Task {
            let result = await fileOperationCenter.runBatch(title: "Compressing item", items: [item.url]) { url in
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().compressUndoable(url)
                }.value
                await FileUndoCoordinator.shared.registerDurably(undoOperation, with: undoManager)
            }

            if result.completed > 0 {
                postFolderContentsChanged(item.url.deletingLastPathComponent())
                await refreshTab(id: tab.id)
            }
            if let message = result.errorMessage {
                showErrorMessage(message)
            }
        }
    }

    func requestTrash(_ item: FileItem, in tab: TabModel) {
        requestTrash([item], in: tab)
    }

    func requestTrash(_ items: [FileItem], in tab: TabModel) {
        guard !items.isEmpty else { return }
        pendingTrash = items
        pendingTrashTabID = tab.id
        isTrashConfirmationPresented = true
    }

    private func performUtilityAction(_ item: FileItem, action: FileItemAction, in tab: TabModel) {
        switch action {
        case .copy:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            if !pasteboard.writeObjects([item.url as NSURL]) {
                showErrorMessage(String(localized: "The item could not be copied to the clipboard."))
            }
        case .copyPath:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.url.path, forType: .string)
        case .reveal:
            NSWorkspace.shared.activateFileViewerSelecting([item.url])
        case .toggleFinderTag(let tagName):
            toggleFinderTag(tagName, for: item, in: tab)
        case .clearFinderTags:
            clearFinderTags(for: item, in: tab)
        default:
            break
        }
    }

    func copySelection(in tab: TabModel, cut: Bool = false) {
        let urls = selectedItems(in: tab).map { $0.url as NSURL }
        guard !urls.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.writeObjects(urls) else {
            showErrorMessage(String(localized: "The selected items could not be copied to the clipboard."))
            return
        }
        if cut {
            pasteboard.setData(Data([1]), forType: BrowserPasteboardType.cut)
        }
    }

    func pasteSelection(in tab: TabModel, moving: Bool = false) {
        guard case .folder(let folder) = tab.location else {
            showErrorMessage(String(localized: "Paste items while browsing a folder."))
            return
        }
        pasteItems(into: folder, in: tab, moving: moving)
    }

    func duplicateSelection(in tab: TabModel) {
        let items = selectedItems(in: tab)
        guard !items.isEmpty else { return }
        Task {
            var successful: [URL] = []
            var undoOperations: [UndoableOperation] = []
            let result = await fileOperationCenter.runBatch(title: "Duplicating items", items: items.map(\.url)) { url in
                let (duplicateURL, undoOperation) = try await Task.detached {
                    try FileOperations().duplicateUndoable(url)
                }.value
                let colorCopies = [FolderColorPathMove(source: url, destination: duplicateURL)]
                FolderColorStore.shared.copySubtrees(colorCopies)
                let colorUndo = FolderColorStore.shared.copyUndoCommand(copies: colorCopies)
                let combinedUndo = UndoableOperation.grouped(
                    label: undoOperation.label,
                    operations: [undoOperation, colorUndo]
                )
                undoOperations.append(combinedUndo)
                successful.append(url)
            }

            await registerUndoBatch(undoOperations, action: "Duplicate")
            for url in successful {
                postFolderContentsChanged(url.deletingLastPathComponent())
                recordActivity(.duplicate, url.lastPathComponent, at: url)
            }
            if !successful.isEmpty {
                await refreshTab(id: tab.id)
            }
            if let message = result.errorMessage {
                showErrorMessage(message)
            }
        }
    }

    func printSelection(in tab: TabModel) {
        let urls = selectedItems(in: tab).map(\.url)
        guard !urls.isEmpty else { return }
        Task {
            let failures = await Task.detached {
                urls.compactMap { url -> URL? in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/lp")
                process.arguments = [url.path]
                do {
                    try process.run()
                    process.waitUntilExit()
                    return process.terminationStatus == 0 ? nil : url
                } catch {
                    return url
                }
            }
            }.value
            if let failure = failures.first {
                showErrorMessage(
                    String(localized: "The macOS print queue could not print \(failure.lastPathComponent).")
                )
            }
        }
    }

    func showOriginalSelection(in tab: TabModel) {
        guard let item = selectedItems(in: tab).first else { return }
        do {
            let original = try URL(resolvingAliasFileAt: item.url, options: [])
            NSWorkspace.shared.activateFileViewerSelecting([original])
        } catch {
            showError(error)
        }
    }

    func emptyTrash() {
        guard let script = NSAppleScript(source: #"tell application "Finder" to empty trash"#) else {
            showErrorMessage(String(localized: "The macOS Trash service could not be started."))
            return
        }
        var errorInfo: NSDictionary?
        _ = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let message = errorInfo[NSAppleScript.errorMessage] as? String
                ?? String(localized: "The macOS Trash could not be emptied.")
            showErrorMessage(message)
        }
    }

    func connectToServer() {
        let address = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        serverAddress = ""
        guard !address.isEmpty else { return }
        let addressWithScheme = address.contains("://") ? address : "smb://\(address)"
        guard let components = URLComponents(string: addressWithScheme),
              let scheme = components.scheme?.lowercased(),
              ["afp", "ftp", "http", "https", "nfs", "smb"].contains(scheme),
              components.host != nil,
              let url = components.url else {
            showErrorMessage(String(localized: "Enter a valid server address using SMB, AFP, NFS, FTP or HTTP."))
            return
        }
        guard NSWorkspace.shared.open(url) else {
            showErrorMessage(String(localized: "macOS could not open that server address."))
            return
        }
    }

    // swiftlint:disable:next function_body_length
    private func pasteItems(into folder: URL, in tab: TabModel, moving: Bool = false) {
        let urls = NSPasteboard.general.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        guard !urls.isEmpty else {
            showErrorMessage(String(localized: "The clipboard does not contain any files to paste."))
            return
        }
        let pasteboard = NSPasteboard.general
        let shouldMove = moving || pasteboard.data(forType: BrowserPasteboardType.cut) != nil
        if shouldMove {
            let wasCut = pasteboard.data(forType: BrowserPasteboardType.cut) != nil
            transfer(urls, into: folder, in: tab) { moved in
                let movedSet = Set(moved.map(\.standardizedFileURL))
                let remaining = urls.filter { !movedSet.contains($0.standardizedFileURL) }
                pasteboard.clearContents()
                guard !remaining.isEmpty else { return }
                if !pasteboard.writeObjects(remaining.map { $0 as NSURL }) {
                    // Restore the original clipboard rather than losing a retryable item list.
                    pasteboard.clearContents()
                    _ = pasteboard.writeObjects(urls.map { $0 as NSURL })
                    if wasCut { pasteboard.setData(Data([1]), forType: BrowserPasteboardType.cut) }
                    showErrorMessage(String(localized: "The remaining clipboard items could not be restored."))
                    return
                }
                if wasCut { pasteboard.setData(Data([1]), forType: BrowserPasteboardType.cut) }
            }
            return
        }
        Task {
            var successful: [URL] = []
            var undoOperations: [UndoableOperation] = []
            let result = await fileOperationCenter.runBatch(title: "Copying items", items: urls) { url in
                let (copiedURL, undoOperation) = try await Task.detached {
                    try FileOperations().transferUndoable(url, into: folder, copy: true)
                }.value
                let colorCopies = [FolderColorPathMove(source: url, destination: copiedURL)]
                FolderColorStore.shared.copySubtrees(colorCopies)
                let colorUndo = FolderColorStore.shared.copyUndoCommand(copies: colorCopies)
                let combinedUndo = UndoableOperation.grouped(
                    label: undoOperation.label,
                    operations: [undoOperation, colorUndo]
                )
                undoOperations.append(combinedUndo)
                successful.append(url)
            }

            await registerUndoBatch(undoOperations, action: "Copy")
            if !successful.isEmpty {
                postFolderContentsChanged(folder)
                await refreshTab(id: tab.id)
                await refreshComments(for: folder)
            }
            if let message = result.errorMessage {
                showErrorMessage(message)
            }
        }
    }

    func beginCreateFolder(in folder: URL?, tab: TabModel? = nil) {
        guard let folder else {
            showErrorMessage(String(localized: "Create folders while browsing a real folder."))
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
            showErrorMessage(String(localized: "Create folders while browsing a real folder."))
            return
        }
        let name = newFolderName
        let targetTabID = pendingCreateTabID ?? selectedTab.id
        let contentsURLs = pendingFolderContentsURLs
        pendingFolderContentsURLs = []
        Task {
            do {
                let (createdFolder, undoOperation) = try await Task.detached {
                    try FileOperations().createFolderUndoable(named: name, in: parent)
                }.value
                await FileUndoCoordinator.shared.registerDurably(undoOperation, with: undoManager)
                recordActivity(.createFolder, name)
                postFolderContentsChanged(parent)
                if let targetTab = window.tabs.first(where: { $0.id == targetTabID }), !contentsURLs.isEmpty {
                    transfer(contentsURLs, into: createdFolder, in: targetTab)
                } else {
                    await refreshTab(id: targetTabID)
                }
                newFolderName = "Untitled Folder"
                pendingCreateFolderURL = nil
                pendingCreateTabID = nil
            } catch { showError(error) }
        }
    }

    func createFile() {
        guard let parent = pendingCreateFolderURL ?? folderURL(of: selectedTab) else {
            showErrorMessage(String(localized: "Create files while browsing a real folder."))
            return
        }
        let name = newFileName
        let targetTabID = pendingCreateTabID ?? selectedTab.id
        Task {
            do {
                let (_, undoOperation) = try await Task.detached {
                    try FileOperations().createFileUndoable(named: name, in: parent)
                }.value
                await FileUndoCoordinator.shared.registerDurably(undoOperation, with: undoManager)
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
                await FileUndoCoordinator.shared.registerDurably(undoOperation, with: undoManager)
                postFolderContentsChanged(folder)
                await load(tab, recordRecent: false)
            } catch { showError(error) }
        }
    }

    private func openInTerminal(at folder: URL) {
        Task {
            do {
                try await TerminalFolderLauncher().openFolder(at: folder)
            } catch { showError(error) }
        }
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
                        let baseMessage = String(localized: "The file was renamed, but its comments could not be migrated and the file could not be restored:")
                        let message = "\(baseMessage) \(error.localizedDescription)"
                        showErrorMessage(message)
                        return
                    }
                    throw error
                }
                let colorMoves = [FolderColorPathMove(source: item.url, destination: renamedURL)]
                FolderColorStore.shared.remapSubtrees(colorMoves)
                let colorUndo = FolderColorStore.shared.remapUndoCommand(moves: colorMoves)
                let commentUndo = commentsRenameUndoCommand(
                    store: commentsIndex,
                    from: newName,
                    to: item.name,
                    in: parentFolder
                )
                let combinedUndo = UndoableOperation.grouped(
                    label: fileUndo.label,
                    operations: [fileUndo, commentUndo, colorUndo]
                )
                await FileUndoCoordinator.shared.registerDurably(combinedUndo, with: undoManager)
                recordActivity(.rename, "\(item.name) → \(newName)", at: renamedURL)
                postFolderContentsChanged(parentFolder)
                renameTarget = nil
                renameTabID = nil
                await refreshTab(id: targetTabID)
            } catch { showError(error) }
        }
    }

    func trashItem() {
        let items = pendingTrash
        guard !items.isEmpty else { return }
        pendingTrash = []
        isTrashConfirmationPresented = false
        let targetTabID = pendingTrashTabID ?? selectedTab.id
        pendingTrashTabID = nil
        Task {
            var trashed: [URL] = []
            var undoOperations: [UndoableOperation] = []
            let result = await fileOperationCenter.runBatch(title: "Moving items to Bin", items: items.map(\.url)) { url in
                if let undoOperation = try await Task.detached(operation: { try FileOperations().trashUndoable(url) }).value {
                    undoOperations.append(undoOperation)
                }
                trashed.append(url)
            }

            await registerUndoBatch(undoOperations, action: "Move to Bin")
            for url in trashed {
                postFolderContentsChanged(url.deletingLastPathComponent())
                recordActivity(.moveToBin, url.lastPathComponent, at: url)
            }
            if let message = result.errorMessage {
                showErrorMessage(message)
            }
            await refreshTab(id: targetTabID)
        }
    }

    func copyItems(_ urls: [URL], into destinationTab: TabModel, from sourceTab: TabModel) {
        guard sourceTab.id != destinationTab.id else { return }
        guard let destinationFolder = folderURL(of: destinationTab), isLocalFolder(destinationTab) else {
            showErrorMessage(String(localized: "Choose a local folder in the destination pane first."))
            return
        }
        let unique = urls.filter { !FileOperations.isAlreadyInFolder($0, in: destinationFolder) }
        guard !unique.isEmpty else { return }
        beginTransferReview(
            unique,
            into: destinationFolder,
            in: destinationTab,
            isCopy: true,
            alreadyInDestination: [],
            onSuccess: nil
        )
    }

    func moveItems(_ urls: [URL], into destinationTab: TabModel, from sourceTab: TabModel) {
        guard sourceTab.id != destinationTab.id else { return }
        guard let destinationFolder = folderURL(of: destinationTab), isLocalFolder(destinationTab) else {
            showErrorMessage(String(localized: "Choose a local folder in the destination pane first."))
            return
        }
        transfer(urls, into: destinationFolder, in: destinationTab)
    }

    func transfer(_ urls: [URL], into folder: URL, in tab: TabModel, onSuccess: (([URL]) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        var seenPaths = Set<String>()
        let uniqueURLs = urls.filter { seenPaths.insert($0.standardizedFileURL.path).inserted }
        let alreadyInDestination = uniqueURLs.filter { FileOperations.isAlreadyInFolder($0, in: folder) }
        let alreadyInDestinationPaths = Set(alreadyInDestination.map { $0.standardizedFileURL.path })
        let urlsToMove = uniqueURLs.filter { !alreadyInDestinationPaths.contains($0.standardizedFileURL.path) }
        guard !urlsToMove.isEmpty else {
            onSuccess?(alreadyInDestination)
            return
        }
        beginTransferReview(
            urlsToMove,
            into: folder,
            in: tab,
            isCopy: false,
            alreadyInDestination: alreadyInDestination,
            onSuccess: onSuccess
        )
    }

    private func beginTransferReview(
        _ sources: [URL],
        into folder: URL,
        in tab: TabModel,
        isCopy: Bool,
        alreadyInDestination: [URL],
        onSuccess: (([URL]) -> Void)?
    ) {
        Task {
            do {
                let plan = try await Task.detached(priority: .userInitiated) {
                    try FileConflictPlanner.plan(sources: sources, into: folder)
                }.value
                guard !plan.decisions.isEmpty else {
                    await performResolvedTransfer(
                        sources,
                        into: folder,
                        in: tab,
                        isCopy: isCopy,
                        alreadyInDestination: alreadyInDestination,
                        resolutions: [:],
                        conflicts: [:],
                        onSuccess: onSuccess
                    )
                    return
                }
                pendingConflictSources = sources
                pendingConflictFolder = folder
                pendingConflictTabID = tab.id
                pendingConflictIsCopy = isCopy
                pendingConflictAlreadyThere = alreadyInDestination
                pendingConflictOnSuccess = onSuccess
                conflictReviewPlan = plan
                isConflictReviewPresented = true
            } catch {
                showError(error)
            }
        }
    }

    func cancelConflictReview() {
        isConflictReviewPresented = false
        conflictReviewPlan = nil
        pendingConflictSources = []
        pendingConflictFolder = nil
        pendingConflictTabID = nil
        pendingConflictAlreadyThere = []
        pendingConflictOnSuccess = nil
    }

    func applyConflictReview(_ resolutions: [String: FileConflictResolution]) {
        guard let plan = conflictReviewPlan,
              let folder = pendingConflictFolder,
              let tabID = pendingConflictTabID,
              let tab = window.tab(withID: tabID) else {
            cancelConflictReview()
            showErrorMessage(String(localized: "The destination window is no longer available. Review the transfer again."))
            return
        }
        let sources = pendingConflictSources
        let isCopy = pendingConflictIsCopy
        let alreadyThere = pendingConflictAlreadyThere
        let onSuccess = pendingConflictOnSuccess
        let conflicts = Dictionary(uniqueKeysWithValues: plan.decisions.map {
            ($0.conflict.id, $0.conflict)
        })
        cancelConflictReview()
        Task {
            let planIsCurrent = await Task.detached(priority: .userInitiated) {
                FileConflictPlanner.isCurrent(plan)
            }.value
            guard planIsCurrent else {
                showErrorMessage(String(localized: "A source or destination changed while conflicts were being reviewed. Review the transfer again before continuing."))
                return
            }
            await performResolvedTransfer(
                sources,
                into: folder,
                in: tab,
                isCopy: isCopy,
                alreadyInDestination: alreadyThere,
                resolutions: resolutions,
                conflicts: conflicts,
                onSuccess: onSuccess
            )
        }
    }

    private func performResolvedTransfer(
        _ sources: [URL],
        into folder: URL,
        in tab: TabModel,
        isCopy: Bool,
        alreadyInDestination: [URL],
        resolutions: [String: FileConflictResolution],
        conflicts: [String: FileConflict],
        onSuccess: (([URL]) -> Void)?
    ) async {
        let workItems: [ConflictTransferWorkItem]
        do {
            workItems = try await Task.detached(priority: .userInitiated) {
                try makeConflictTransferWorkItems(
                    sources: sources,
                    into: folder,
                    isCopy: isCopy,
                    resolutions: resolutions,
                    conflicts: conflicts
                )
            }.value
        } catch {
            showError(error)
            return
        }

        guard !workItems.isEmpty else {
            if !isCopy { onSuccess?(alreadyInDestination) }
            return
        }

        var durableCopyJob: DurableCopyJob?
        if isCopy && workItems.allSatisfy({ $0.resolution == .keepBoth }) {
            durableCopyJob = try? await DurableOperationStore.shared.createCopyJob(
                items: workItems.map { (source: $0.source, destinationFolder: $0.destinationFolder) }
            )
        }

        var durableCopyItemByPath: [String: DurableCopyItem] = [:]
        if let durableCopyJob {
            for (workItem, durableItem) in zip(workItems, durableCopyJob.items) {
                durableCopyItemByPath[workItem.source.standardizedFileURL.path] = durableItem
            }
        }

        var estimates = await FileTransferEstimator.estimateBytes(for: workItems.map(\.source))
        let bytesTotal = workItems.reduce(Int64(0)) { total, item in
            let shouldCountBytes = isCopy
                || ((try? FileOperations.isSameVolume(item.source, item.destinationFolder)) == false)
            guard shouldCountBytes else { return total }
            let estimate = estimates.removeValue(forKey: item.source) ?? 0
            return total > Int64.max - estimate ? Int64.max : total + estimate
        }

        var completedMoves: [URL] = []
        var itemByPath: [String: ConflictTransferWorkItem] = [:]
        for item in workItems {
            itemByPath[item.source.standardizedFileURL.path] = item
        }

        let result = await fileOperationCenter.runBatchWithByteProgress(
            title: isCopy ? "Copying items to \(folder.lastPathComponent)" : "Moving items",
            items: workItems.map(\.source),
            bytesTotal: bytesTotal,
            retryFailedItems: false
        ) { url, reportBytes in
            guard let item = itemByPath[url.standardizedFileURL.path] else {
                throw FileOperationError.failed("The transfer queue lost its planned item.")
            }
            if isCopy {
                let durableItem = durableCopyItemByPath[url.standardizedFileURL.path]
                do {
                    if let durableItem, let durableCopyJob {
                        guard durableItem.sourceIdentity.matches(item.source),
                              durableItem.destinationFolderIdentity.matches(item.destinationFolder) else {
                            try? await DurableOperationStore.shared.markItemNeedsReview(
                                jobID: durableCopyJob.id, itemID: durableItem.id
                            )
                            throw DurableOperationError.sourceChanged
                        }
                        try await DurableOperationStore.shared.markItemInProgress(
                            jobID: durableCopyJob.id, itemID: durableItem.id
                        )
                    }

                    let output: (URL, UndoableOperation) = try await Task.detached {
                        if item.resolution == .replace {
                            guard let conflict = item.conflict,
                                  let sourceIdentity = conflict.sourceIdentity,
                                  let destinationIdentity = conflict.destinationIdentity,
                                  let sourceSnapshot = conflict.sourceSnapshot,
                                  let destinationSnapshot = conflict.destinationSnapshot else {
                                throw FileOperationError.failed("The reviewed replacement no longer has valid identity data.")
                            }
                            return try FileOperations().transferReplacingUndoable(
                                item.source,
                                into: item.destinationFolder,
                                copy: true,
                                preconditions: FileReplacementPreconditions(
                                    sourceIdentity: sourceIdentity,
                                    destinationIdentity: destinationIdentity,
                                    sourceSnapshot: sourceSnapshot,
                                    destinationSnapshot: destinationSnapshot
                                ),
                                onBytesCopied: reportBytes
                            )
                        }
                        return try FileOperations().transferUndoable(
                            item.source,
                            into: item.destinationFolder,
                            copy: true,
                            onBytesCopied: reportBytes
                        )
                    }.value

                    let undoID = UUID()
                    let journaledUndo = output.1.withDurableJournalID(undoID)
                    let undoWasPersisted = await FileUndoCoordinator.shared.registerDurably(
                        journaledUndo,
                        with: undoManager
                    )
                    if durableItem != nil && !undoWasPersisted {
                        if let durableItem, let durableCopyJob {
                            try? await DurableOperationStore.shared.markItemNeedsReview(
                                jobID: durableCopyJob.id, itemID: durableItem.id
                            )
                        }
                        throw DurableOperationError.unsupportedOperation
                    }

                    if let durableItem, let durableCopyJob {
                        let identitiesStillMatch = await Task.detached(priority: .utility) {
                            durableItem.sourceIdentity.matches(item.source)
                                && durableItem.destinationFolderIdentity.matches(item.destinationFolder)
                        }.value
                        guard identitiesStillMatch else {
                            try? await DurableOperationStore.shared.markItemNeedsReview(
                                jobID: durableCopyJob.id, itemID: durableItem.id
                            )
                            throw DurableOperationError.sourceChanged
                        }
                    }

                    if let durableItem, let durableCopyJob {
                        do {
                            try await DurableOperationStore.shared.markItemCompleted(
                                jobID: durableCopyJob.id,
                                itemID: durableItem.id,
                                outputURL: output.0
                            )
                        } catch {
                            try? await DurableOperationStore.shared.markItemNeedsReview(
                                jobID: durableCopyJob.id, itemID: durableItem.id
                            )
                            throw error
                        }
                    }
                    recordActivity(.copy, output.0.lastPathComponent, at: folder)
                    postFolderContentsChanged(item.destinationFolder)
                    await refreshTab(id: tab.id)
                } catch {
                    if let durableItem, let durableCopyJob {
                        try? await DurableOperationStore.shared.markItemNeedsReview(
                            jobID: durableCopyJob.id, itemID: durableItem.id
                        )
                    }
                    throw error
                }
            } else {
                let undo = try await transferOneItem(
                    item.source,
                    into: item.destinationFolder,
                    resolution: item.resolution,
                    conflict: item.conflict,
                    onBytesCopied: reportBytes
                )
                await registerUndoBatch([undo], action: "Move")
                completedMoves.append(item.source)
                await finishTransfer([item.source], into: folder, in: tab, onSuccess: nil)
                onSuccess?(completedMoves + alreadyInDestination)
            }
        }

        if let message = result.errorMessage {
            showErrorMessage(message)
        }
    }

    private func transferOneItem(
        _ url: URL,
        into folder: URL,
        resolution: FileConflictResolution = .keepBoth,
        conflict: FileConflict? = nil,
        onBytesCopied: @escaping @Sendable (Int64) -> Void = { _ in }
    ) async throws -> UndoableOperation {
        let sourceCommentsURL = try await commentsStoreURLForFolderMove(url)
        let replacedDestination = folder.appendingPathComponent(url.lastPathComponent)
        let colorRoots = resolution == .replace ? [url, replacedDestination] : []
        let previousColors = resolution == .replace
            ? FolderColorStore.shared.snapshotSubtrees(at: colorRoots)
            : nil
        let (destination, fileUndo) = try await Task.detached {
            if resolution == .replace {
                guard let conflict,
                      let sourceIdentity = conflict.sourceIdentity,
                      let destinationIdentity = conflict.destinationIdentity,
                      let sourceSnapshot = conflict.sourceSnapshot,
                      let destinationSnapshot = conflict.destinationSnapshot else {
                    throw FileOperationError.failed("The reviewed replacement no longer has valid identity data.")
                }
                return try FileOperations().transferReplacingUndoable(
                    url,
                    into: folder,
                    copy: false,
                    expectedSourceIdentity: sourceIdentity,
                    expectedDestinationIdentity: destinationIdentity,
                    expectedSourceSnapshot: sourceSnapshot,
                    expectedDestinationSnapshot: destinationSnapshot,
                    onBytesCopied: onBytesCopied
                )
            }
            return try FileOperations().transferUndoable(
                url, into: folder, copy: false, onBytesCopied: onBytesCopied
            )
        }.value
        let fileAndCommentsUndo = try await folderMoveUndo(
            fileUndo,
            sourceCommentsURL: sourceCommentsURL,
            destination: destination
        )
        let colorMoves = [FolderColorPathMove(source: url, destination: destination)]
        FolderColorStore.shared.remapSubtrees(colorMoves)
        let colorUndo: UndoableOperation
        if let previousColors {
            colorUndo = FolderColorStore.shared.subtreeRestorationUndoCommand(
                at: colorRoots,
                restoring: previousColors
            )
        } else {
            colorUndo = FolderColorStore.shared.remapUndoCommand(moves: colorMoves)
        }
        let undoOperation = UndoableOperation.grouped(
            label: fileAndCommentsUndo.label,
            operations: [fileAndCommentsUndo, colorUndo]
        )
        return undoOperation
    }


    private func commentsStoreURLForFolderMove(_ url: URL) async throws -> URL? {
        guard FeatureFlags.commentsEnabled,
              let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]),
              values.isDirectory == true,
              values.isPackage != true else { return nil }
        _ = try await commentsIndex.load(in: url)
        return commentsIndex.fileURL(in: url)
    }

    private func folderMoveUndo(
        _ fileUndo: UndoableOperation,
        sourceCommentsURL: URL?,
        destination: URL
    ) async throws -> UndoableOperation {
        guard let sourceCommentsURL else { return fileUndo }
        let destinationCommentsURL = commentsIndex.fileURL(in: destination)
        guard sourceCommentsURL != destinationCommentsURL else { return fileUndo }
        do {
            try await commentsIndex.moveFolderStore(from: sourceCommentsURL, to: destinationCommentsURL)
        } catch {
            _ = try? await fileUndo.undo()
            throw error
        }
        let commentsUndo = folderCommentsTransferUndoCommand(
            store: commentsIndex,
            from: sourceCommentsURL,
            to: destinationCommentsURL
        )
        return UndoableOperation.grouped(label: fileUndo.label, operations: [fileUndo, commentsUndo])
    }

    private func finishTransfer(
        _ moved: [URL],
        into folder: URL,
        in tab: TabModel,
        onSuccess: (([URL]) -> Void)?
    ) async {
        guard !moved.isEmpty else { return }
        recordActivity(.move, moved.map(\.lastPathComponent).joined(separator: ", "), at: folder)
        postFolderContentsChanged(folder)
        moved.forEach { postFolderContentsChanged($0.deletingLastPathComponent()) }
        await refreshTab(id: tab.id)
        await refreshComments(for: folderURL(of: tab))
        onSuccess?(moved)
    }

    func postFolderContentsChanged(_ folder: URL) {
        NotificationCenter.default.post(name: .rbwmFolderContentsChanged, object: folder)
    }

}
