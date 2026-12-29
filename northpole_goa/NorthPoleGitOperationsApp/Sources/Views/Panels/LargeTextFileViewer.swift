import SwiftUI

struct LargeTextFileViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var index: LargeTextFileIndex?
    @State private var page: LargeTextFilePage?
    @State private var errorMessage: String?
    @State private var startLine = 1
    @State private var lineInput = "1"
    @State private var isLoading = false
    private let service = LargeTextFileService()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(url.lastPathComponent).rbwmFont(size: 17, weight: .semibold).lineLimit(1)
                    Text(url.path).rbwmFont(size: 11).foregroundStyle(Color.textSecondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer()
                if let index {
                    Text("\(index.lineCount.formatted()) lines · \(ByteFormat.string(from: index.fileSize))")
                        .rbwmFont(size: 11).foregroundStyle(Color.textSecondary).monospacedDigit()
                }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            Group {
                if let errorMessage {
                    ContentUnavailableView("Text preview unavailable", systemImage: "doc.text.magnifyingglass", description: Text(errorMessage))
                } else if isLoading && page == nil {
                    ProgressView(index == nil ? "Indexing file…" : "Loading lines…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let page {
                    lineList(page)
                } else {
                    ContentUnavailableView("No text to display", systemImage: "doc.text")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 8) {
                Button {
                    startLine = max(1, startLine - max(1, page?.lines.count ?? LargeTextFileService.maximumLinesPerPage))
                    lineInput = String(startLine)
                } label: { Label("Previous", systemImage: "chevron.left") }
                .disabled(isLoading || startLine <= 1 || index == nil)
                Button {
                    guard let page, page.hasMore else { return }
                    startLine = page.nextStartLine
                    lineInput = String(startLine)
                } label: { Label("Next", systemImage: "chevron.right") }
                .disabled(isLoading || page?.hasMore != true)
                Spacer()
                TextField("Line", text: $lineInput)
                    .rbwmTextInputShortcutScope()
                    .textFieldStyle(.roundedBorder).frame(width: 92)
                    .accessibilityIdentifier("largeTextViewer.line")
                Button("Go") {
                    guard let target = Int(lineInput), target > 0 else {
                        lineInput = String(startLine)
                        return
                    }
                    startLine = min(max(1, target), index?.lineCount ?? 1)
                }
                .disabled(isLoading || index == nil)
            }
            .rbwmFont(size: 12)
            .padding(12)
        }
        .frame(minWidth: 620, idealWidth: 900, maxWidth: 1_400, minHeight: 440, idealHeight: 680, maxHeight: 1_000)
        .task(id: "\(url.standardizedFileURL.path)|\(startLine)") {
            isLoading = true
            errorMessage = nil
            defer { isLoading = false }
            do {
                if index == nil { index = try await service.makeIndex(for: url) }
                guard let index else { return }
                page = try await service.readPage(from: url, index: index, startingAt: startLine)
                lineInput = String(startLine)
            } catch is CancellationError {
                // A replacement page request cancels the previous read.
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func lineList(_ page: LargeTextFilePage) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(page.lines.enumerated()), id: \.offset) { offset, line in
                    HStack(alignment: .top, spacing: 12) {
                        Text(String(page.firstLine + offset))
                            .foregroundStyle(Color.textSecondary)
                            .frame(width: 64, alignment: .trailing)
                            .accessibilityHidden(true)
                        Text(line.isEmpty ? " " : line)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .padding(.horizontal, 12).padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("largeTextViewer.line.\(page.firstLine + offset)")
                }
            }
            .padding(.vertical, 8)
        }
        .accessibilityIdentifier("largeTextViewer.lines")
    }
}
