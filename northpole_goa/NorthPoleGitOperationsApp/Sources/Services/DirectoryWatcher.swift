import Darwin
import Dispatch
import Foundation

/// A lightweight filesystem watcher for a single directory.
/// Events are coalesced by Dispatch and delivered on a private queue; callers
/// should debounce expensive reload work on their actor or main queue.
final class DirectoryWatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var source: DispatchSourceFileSystemObject?
    private var generation = 0

    func start(watching directory: URL, onChange: @escaping @Sendable () -> Void) {
        stop()
        lock.lock()
        let currentGeneration = generation
        lock.unlock()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let descriptor = open(directory.path, O_EVTONLY)
            guard descriptor >= 0 else { return }
            guard let self else {
                close(descriptor)
                return
            }

            let queue = DispatchQueue(label: "com.rama.rbwm.directory-watcher", qos: .utility)
            let debounce = DispatchSource.makeTimerSource(queue: queue)
            debounce.setEventHandler { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let shouldDeliver = self.generation == currentGeneration
                self.lock.unlock()
                if shouldDeliver { onChange() }
            }
            debounce.schedule(deadline: .distantFuture)
            debounce.resume()

            let eventSource = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor,
                eventMask: [.write, .delete, .rename, .attrib, .extend],
                queue: queue
            )
            eventSource.setEventHandler {
                debounce.schedule(deadline: .now() + .milliseconds(200), leeway: .milliseconds(50))
            }
            eventSource.setCancelHandler {
                debounce.cancel()
                close(descriptor)
            }

            self.lock.lock()
            guard self.generation == currentGeneration else {
                self.lock.unlock()
                eventSource.resume()
                eventSource.cancel()
                return
            }
            self.source = eventSource
            eventSource.resume()
            self.lock.unlock()
        }
    }

    func stop() {
        lock.lock()
        generation &+= 1
        let currentSource = source
        source = nil
        lock.unlock()
        currentSource?.cancel()
    }

    deinit {
        stop()
    }
}

/// Summary of a folder's visible entries (names, sizes, modification dates). It notices in-place edits that a
/// directory watch cannot see. Returns nil for folders too large to re-check cheaply.
enum DirectoryFingerprint {
    struct PollingProfile: Equatable, Sendable {
        let intervalNanoseconds: UInt64
        let entryLimit: Int
    }

    static let entryLimit = 2_000

    static func pollingProfile(isLocalVolume: Bool, isRemovableVolume: Bool) -> PollingProfile {
        if !isLocalVolume {
            PollingProfile(intervalNanoseconds: 10_000_000_000, entryLimit: 250)
        } else if isRemovableVolume {
            PollingProfile(intervalNanoseconds: 5_000_000_000, entryLimit: 500)
        } else {
            PollingProfile(intervalNanoseconds: 2_000_000_000, entryLimit: entryLimit)
        }
    }

    static func pollingProfile(for directory: URL) async -> PollingProfile {
        await Task.detached(priority: .utility) {
            let keys: Set<URLResourceKey> = [.volumeIsLocalKey, .volumeIsRemovableKey]
            let values = try? directory.resourceValues(forKeys: keys)
            return pollingProfile(
                isLocalVolume: values?.volumeIsLocal ?? true,
                isRemovableVolume: values?.volumeIsRemovable ?? false
            )
        }.value
    }

    static func compute(
        _ directory: URL,
        showHidden: Bool,
        maximumEntries: Int = entryLimit
    ) async -> Int? {
        let worker = Task.detached(priority: .utility) { () -> Int? in
            let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
            var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
            if !showHidden { options.insert(.skipsHiddenFiles) }
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: keys,
                options: options,
                errorHandler: { _, _ in true }
            ) else { return nil }

            var urls: [URL] = []
            while let url = enumerator.nextObject() as? URL {
                guard !Task.isCancelled else { return nil }
                urls.append(url)
                guard urls.count <= maximumEntries else { return nil }
                enumerator.skipDescendants()
            }

            var hasher = Hasher()
            for url in urls.sorted(by: { $0.path < $1.path }) {
                guard !Task.isCancelled else { return nil }
                let values = try? url.resourceValues(forKeys: Set(keys))
                hasher.combine(url.path)
                hasher.combine(values?.contentModificationDate)
                hasher.combine(values?.fileSize)
            }
            return hasher.finalize()
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
