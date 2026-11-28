import OCleanerCore
import SwiftUI

struct SuggestionsView: View {
    @EnvironmentObject private var model: SuggestionsModel

    var body: some View {
        switch model.stage {
        case .browsing:
            browse
        case .confirming:
            SuggestionsConfirmView()
        case .moving:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Moving to Trash…")
                Spacer()
            }
            .padding(16)
        }
    }

    private var browse: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let message = model.message {
                        Label(message, systemImage: "checkmark.circle")
                            .font(.caption)
                            .foregroundStyle(.green)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(model.failures.enumerated()), id: \.offset) { _, failure in
                        Label(failure, systemImage: "xmark.octagon")
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(SuggestionKind.allCases, id: \.self) { kind in
                        let items = model.items(of: kind)
                        if !items.isEmpty {
                            SuggestionSection(kind: kind, items: items)
                        }
                    }
                    if model.suggestions.isEmpty {
                        Text(model.isLoading ? "Searching Spotlight…" : "No suggestions right now.")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 24)
                    }
                }
                .padding(12)
            }
            .frame(maxHeight: 420)
            Divider()
            HStack {
                Text("Nothing is selected for you. Files go to the Trash.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Move to Trash…") { model.requestTrash() }
                    .disabled(model.selectedItems.isEmpty || model.isLoading)
            }
            .padding(12)
        }
    }
}

struct SuggestionSection: View {
    let kind: SuggestionKind
    let items: [Suggestion]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(kind.title.uppercased())
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(ByteFormat.string(items.reduce(0) { $0 + $1.bytes }))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                SuggestionRow(item: item)
            }
        }
    }
}

struct SuggestionRow: View {
    @EnvironmentObject private var model: SuggestionsModel
    let item: Suggestion

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Toggle(isOn: model.binding(for: item.id)) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(item.url.path)
                    Text(item.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .toggleStyle(.checkbox)
            Spacer()
            Text(ByteFormat.string(item.bytes))
                .monospacedDigit()
            Button {
                model.reveal(item)
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.borderless)
            .help("Show in Finder")
        }
    }
}

struct SuggestionsConfirmView: View {
    @EnvironmentObject private var model: SuggestionsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Move \(model.selectedItems.count) item(s) to the Trash?")
                .font(.title3.weight(.semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(model.selectedItems) { item in
                        HStack {
                            Text(item.displayPath).lineLimit(1).truncationMode(.head)
                                .help(item.url.path)
                            Spacer()
                            Text(ByteFormat.string(item.bytes)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                }
            }
            .frame(maxHeight: 240)
            Text("Total \(ByteFormat.string(model.selectedBytes)). You can put items back from the Trash until you empty it.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { model.cancelTrash() }
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash") { model.confirmTrash() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }
}
