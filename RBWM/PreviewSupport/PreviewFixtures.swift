import Foundation

#if DEBUG
/// Sample data for SwiftUI previews. Previews must never read the real file system (brief §4).
/// Fixtures are compiled only in Debug builds so they stay out of the release app.
enum PreviewFixtures {
    static let folderURL = URL(fileURLWithPath: "/Users/preview/Documents/rama_ai_platform")

    static let location: Location = .folder(folderURL)

    /// A fixed date keeps previews and snapshot comparisons stable.
    static let referenceDate = Date(timeIntervalSince1970: 1_765_497_600) // 2025-12-12 00:00 UTC

    static let folderItems: [FileItem] = [
        makeItem(name: "src", isDirectory: true, modified: referenceDate),
        makeItem(name: "components", isDirectory: true, modified: referenceDate.addingTimeInterval(-86_400)),
        makeItem(name: "docs", isDirectory: true, modified: referenceDate.addingTimeInterval(-172_800))
    ]

    static let fileItems: [FileItem] = [
        makeItem(name: "README.md", size: 12_288, modified: referenceDate, kind: "Markdown Document"),
        makeItem(name: "package.json", size: 2_150_000, modified: referenceDate, kind: "JSON"),
        makeItem(name: "tsconfig.json", size: 856, modified: referenceDate, kind: "JSON"),
        makeItem(name: ".gitignore", size: 128, modified: referenceDate, kind: "Document"),
        makeItem(name: "notes.pdf", size: 1_400_000, modified: referenceDate, kind: "PDF Document")
    ]

    static let longNameItem = makeItem(
        name: "a_very_long_file_name_that_must_truncate_in_the_middle_without_losing_the_extension.pdf",
        size: 4_096,
        modified: referenceDate,
        kind: "PDF Document"
    )

    /// Builds a FileItem without touching disk. FileItem's throwing init reads
    /// the file system, so previews use this memberwise-style helper instead.
    static func makeItem(
        name: String,
        isDirectory: Bool = false,
        size: Int64? = nil,
        modified: Date? = nil,
        kind: String = "",
        finderTags: [String] = []
    ) -> FileItem {
        FileItem(
            preview: folderURL.appendingPathComponent(name),
            name: name,
            isDirectory: isDirectory,
            size: isDirectory ? nil : size,
            modified: modified,
            kind: kind,
            finderTags: finderTags
        )
    }
}
#endif
