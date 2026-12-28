import AppKit
import SwiftUI

/// Shared drop validation and feedback for browser, search and sidebar destinations.
private struct FileURLDropTarget: ViewModifier {
    let isEnabled: Bool
    let destination: URL?
    let validateDrop: (([URL]) -> Bool)?
    let onDrop: ([URL]) -> Void
    @State private var isTargeted = false
    @State private var isInvalidDrop = false

    func body(content: Content) -> some View {
        content
            .dropDestination(
                for: FileURLBatch.self,
                action: { batches, _ in accept(batches.flatMap(\.urls)) },
                isTargeted: updateTarget
            )
            .dropDestination(
                for: URL.self,
                action: { urls, _ in accept(urls) },
                isTargeted: updateTarget
            )
            .overlay {
                if isTargeted || isInvalidDrop {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill((isInvalidDrop ? Color.red : Color.themeAccent).opacity(0.14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    (isInvalidDrop ? Color.red : Color.themeAccent).opacity(0.85),
                                    lineWidth: 1.5
                                )
                        }
                        .overlay(alignment: .topTrailing) {
                            if isTargeted && destination != nil {
                                Label(
                                    copyModifierHeld ? "Copy" : "Move",
                                    systemImage: copyModifierHeld ? "plus.square.on.square" : "arrowshape.turn.up.right"
                                )
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(.regularMaterial, in: Capsule())
                                .padding(7)
                            }
                        }
                        .allowsHitTesting(false)
                }
            }
    }

    private var copyModifierHeld: Bool {
        NSEvent.modifierFlags.contains(.option)
    }

    private func accept(_ urls: [URL]) -> Bool {
        let batch = FileURLBatch(urls: urls)
        guard isEnabled, !batch.urls.isEmpty else { return false }

        let isValid: Bool
        if let validateDrop {
            isValid = validateDrop(batch.urls)
        } else if let destination {
            isValid = batch.urls.allSatisfy { source in
                (try? FileOperations.validateTransfer(source, into: destination)) != nil
            }
        } else {
            isValid = true
        }

        guard isValid else {
            isInvalidDrop = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(850))
                isInvalidDrop = false
            }
            return false
        }

        isInvalidDrop = false
        onDrop(batch.urls)
        return true
    }

    private func updateTarget(_ targeted: Bool) {
        isTargeted = isEnabled && targeted
        if targeted { isInvalidDrop = false }
    }
}

extension View {
    /// Destination-aware drop target. Invalid filesystem transfers are rejected before reaching the operation queue.
    func rbwmFileDropTarget(
        destination: URL? = nil,
        isEnabled: Bool = true,
        validateDrop: (([URL]) -> Bool)? = nil,
        onDrop: @escaping ([URL]) -> Void
    ) -> some View {
        modifier(FileURLDropTarget(
            isEnabled: isEnabled,
            destination: destination,
            validateDrop: validateDrop,
            onDrop: onDrop
        ))
    }

    /// Compatibility overload for non-filesystem targets such as the Favorites section header.
    func rbwmFileDropTarget(
        isEnabled: Bool = true,
        onDrop: @escaping ([URL]) -> Void
    ) -> some View {
        rbwmFileDropTarget(destination: nil, isEnabled: isEnabled, onDrop: onDrop)
    }
}
