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
