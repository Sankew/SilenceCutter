import CutEngine
import SwiftUI

/// The transcript as an editing surface: click a word to audition it, click
/// then shift-click to select a span, press Delete to cut it from the
/// timeline (or restore it if the span is already a manual cut).
struct TranscriptView: View {
    @Bindable var model: AppModel
    @State private var selectionAnchor: Int?
    @State private var selectionEnd: Int?
    @FocusState private var focused: Bool

    private var selectedRange: ClosedRange<Int>? {
        guard let anchor = selectionAnchor, let end = selectionEnd else { return nil }
        return min(anchor, end)...max(anchor, end)
    }

    private var selectedWords: [TranscriptWord] {
        guard let range = selectedRange else { return [] }
        return model.transcript.filter { range.contains($0.id) }
    }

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
                transcriptBody
            }
        }
        .padding()
    }

    private var header: some View {
        HStack {
            Text("Transcript").font(.headline)
            Spacer()
            if model.canUndoManualCut {
                Button("Undo Cut", systemImage: "arrow.uturn.backward") {
                    model.undoManualCut()
                }
                .keyboardShortcut("z")
                .labelStyle(.titleAndIcon)
                .controlSize(.small)
            }
        }
    }

    private var transcriptBody: some View {
        ScrollView {
            FlowLayout(spacing: 3) {
                ForEach(model.transcript) { word in
                    wordView(word)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onDeleteCommand {
            let words = selectedWords
            guard !words.isEmpty else { return }
            if words.allSatisfy(model.isManuallycut) {
                model.restoreWords(words)
            } else {
                model.cutWords(words)
            }
            selectionAnchor = nil
            selectionEnd = nil
        }
        .onTapGesture { focused = true }
    }

    private func wordView(_ word: TranscriptWord) -> some View {
        let manuallyCut = model.isManuallycut(word)
        let kept = model.isKept(word)
        let selected = selectedRange?.contains(word.id) ?? false

        return Text(word.text)
            .font(.system(size: 13))
            .strikethrough(!kept, color: manuallyCut ? .red : .secondary)
            .foregroundStyle(kept ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 3)
            .padding(.vertical, 1)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill(selected ? Color.accentColor.opacity(0.3) : .clear)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                focused = true
                if NSEvent.modifierFlags.contains(.shift), selectionAnchor != nil {
                    selectionEnd = word.id
                } else {
                    selectionAnchor = word.id
                    selectionEnd = word.id
                    model.seek(to: word)
                }
            }
            .help(manuallyCut
                ? "Cut by you — select and press Delete to restore"
                : kept ? "Click to preview; shift-click to extend selection"
                       : "Removed as silence")
    }
}

/// Minimal left-aligned wrapping layout for word chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(
        proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y), anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
