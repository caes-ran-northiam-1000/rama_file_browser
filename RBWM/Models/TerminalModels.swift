import Foundation

/// Whether a terminal tab runs a shell or shows read-only Git output (brief §6).
enum TerminalTabKind: String, Codable, Sendable { case shell, gitOutput }

/// Split direction for a terminal pane.
enum SplitAxis: String, Codable, Sendable { case horizontal, vertical }

/// The pane layout of one terminal tab. Leaves are session identifiers;
/// live PTY sessions are owned by SwiftTerm LocalProcessTerminalView instances.
indirect enum SplitNode: Equatable, Sendable {
    case leaf(UUID)
    case split(SplitAxis, [SplitNode])
}
