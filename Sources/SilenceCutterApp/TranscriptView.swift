import CutEngine
import SwiftUI

/// Descript-style transcript editor: one sentence per row with a timecode
/// gutter. Click a row to audition it, shift-click to select a range,
/// ⌘-click to toggle rows, press Delete to cut the selection from the
/// timeline (or restore it if the selection is already cut).
struct TranscriptView: View {
    @Bindable var model: AppModel
    @State private var selection: Set<Int> = []
    @State private var anchor: Int?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            switch model.transcriptState {
            case .none:
                Spacer()
            case .working(let message):
                VStack(spacing: 8) {
                    ProgressView()
                    Text(message).font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                sentenceList
            }
        }
        .padding([.top, .horizontal])
    }

    private var header: some View {
        HStack {
            Text("Transcript").font(.headline)
            Spacer()
            if !selection.isEmpty {
                Text("\(selection.count) selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if model.canUndoManualCut {
                Button("Undo Cut", systemImage: "arrow.uturn.backward") {
                    model.undoManualCut()
                }
                .keyboardShortcut("z")
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .help("Undo the last transcript cut (⌘Z)")
            }
        }
    }

    private var selectedSentences: [TranscriptSentence] {
        model.sentences.filter { selection.contains($0.id) }
    }

    private var sentenceList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(model.sentences) { sentence in
                    row(sentence)
                }
            }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onDeleteCommand {
            let sentences = selectedSentences
            guard !sentences.isEmpty else { return }
            if sentences.allSatisfy(model.isManuallyCut) {
                model.restoreSentences(sentences)
            } else {
                model.cutSentences(sentences.filter { !model.isManuallyCut($0) })
            }
            selection = []
        }
        .task { focused = true }
    }

    private func row(_ sentence: TranscriptSentence) -> some View {
        let manuallyCut = model.isManuallyCut(sentence)
        let kept = model.isKept(sentence)
        let isSelected = selection.contains(sentence.id)

        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(model.timecode(sentence))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(width: 40, alignment: .trailing)

            Text(sentence.text)
                .font(.system(size: 13))
                .strikethrough(manuallyCut || !kept, color: manuallyCut ? .red : .secondary)
                .foregroundStyle(
                    manuallyCut || !kept
                        ? AnyShapeStyle(.secondary)
                        : AnyShapeStyle(.primary)
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .multilineTextAlignment(.leading)

            if manuallyCut {
                Image(systemName: "scissors")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .help("Cut by you — select and press Delete to restore")
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : .clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            focused = true
            let modifiers = NSEvent.modifierFlags
            if modifiers.contains(.shift), let anchor {
                let range = min(anchor, sentence.id)...max(anchor, sentence.id)
                selection = Set(range)
            } else if modifiers.contains(.command) {
                if selection.contains(sentence.id) {
                    selection.remove(sentence.id)
                } else {
                    selection.insert(sentence.id)
                    anchor = sentence.id
                }
            } else {
                selection = [sentence.id]
                anchor = sentence.id
                model.seek(to: sentence)
            }
        }
    }
}
