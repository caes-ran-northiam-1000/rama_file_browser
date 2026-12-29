import SwiftUI

struct BatchRenameSheet: View {
    let urls: [URL]
    let onCancel: () -> Void
    let onApply: (BatchRenameOptions) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var options = BatchRenameOptions()

    private var preview: [BatchRenameEntry] { BatchRenameEngine.preview(urls, options: options) }
    private var validCount: Int { preview.filter(\.isValid).count }
    private var invalidCount: Int { preview.count - validCount }
    private var hasChanges: Bool {
        preview.contains { $0.targetName != $0.sourceURL.lastPathComponent }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Batch Rename").rbwmFont(size: 22, weight: .semibold)
                Text("Preview all names before applying. Extensions are preserved.")
                    .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
            }
            Form {
                TextField("Prefix", text: $options.prefix)
                    .rbwmTextInputShortcutScope()
                TextField("Find in name", text: $options.findText)
                    .rbwmTextInputShortcutScope()
                TextField("Replace with", text: $options.replacementText)
                    .rbwmTextInputShortcutScope()
                TextField("Suffix", text: $options.suffix)
                    .rbwmTextInputShortcutScope()
                Toggle("Append sequential numbers", isOn: $options.addSequence)
                if options.addSequence {
                    HStack {
                        TextField("Start", value: $options.sequenceStart, format: .number)
                            .rbwmTextInputShortcutScope()
                            .frame(width: 100)
                        TextField("Digits", value: $options.sequenceDigits, format: .number)
                            .rbwmTextInputShortcutScope()
                            .frame(width: 100)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text("Preview").rbwmFont(size: 17, weight: .semibold)
                Spacer()
                Text("\(validCount) valid · \(invalidCount) issues")
                    .rbwmFont(size: 12).foregroundStyle(invalidCount == 0 ? Color.textSecondary : Color.red)
            }
            List(preview) { entry in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: entry.isValid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(entry.isValid ? Color.green : Color.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.sourceURL.lastPathComponent)
                            .rbwmFont(size: 12).foregroundStyle(Color.textSecondary)
                        Text(entry.targetName)
                        if let issue = entry.issue {
                            Text(issue).rbwmFont(size: 11).foregroundStyle(Color.red)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                    dismiss()
                }
                Button("Rename \(urls.count) Items") {
                    onApply(options)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(urls.isEmpty || invalidCount > 0 || validCount != urls.count || !hasChanges)
            }
        }
        .padding(16)
        .frame(minWidth: 620, minHeight: 560)
    }
}

#if DEBUG
#Preview {
    BatchRenameSheet(urls: PreviewFixtures.fileItems.prefix(2).map(\.url), onCancel: {}, onApply: { _ in })
}
#endif
