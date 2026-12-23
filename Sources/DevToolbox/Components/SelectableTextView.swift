import SwiftUI
import AppKit

/// Read-only monospaced text view for large, selectable output.
///
/// A `LazyVStack` of rows costs one view per line plus a hover hit-test on each
/// one, which stalls once there are a few hundred rows. `NSTextView` keeps a
/// single text storage, lays out only what is visible, and gives drag-selection
/// plus ⌘C / ⌘A for free — which is exactly what "select a batch and copy" needs.
///
/// `revision` lets `updateNSView` skip comparing a multi-megabyte string on
/// every selection change: the text is only pushed in when it actually changed.
struct SelectableTextView: NSViewRepresentable {
    let text: String
    let revision: Int
    @Binding var selection: String
    var fontSize: CGFloat = 12.5

    func makeCoordinator() -> Coordinator {
        Coordinator(selection: $selection)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }

        textView.delegate = context.coordinator
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.font = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 10, height: 8)

        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = false

        // Wrap instead of scrolling sideways: values are short enough to fit the
        // pane width, and wrapping keeps a horizontal scroller out of the way.
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.contentSize.width,
            height: .greatestFiniteMagnitude
        )

        textView.string = text
        context.coordinator.lastRevision = revision
        context.coordinator.textView = textView
        context.coordinator.applyLineSpacing()
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        context.coordinator.textView = textView

        guard context.coordinator.lastRevision != revision else { return }
        context.coordinator.lastRevision = revision

        textView.string = text
        context.coordinator.applyLineSpacing()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let selection: Binding<String>
        var lastRevision = -1
        weak var textView: NSTextView?

        init(selection: Binding<String>) {
            self.selection = selection
        }

        /// Apply the paragraph style to the whole storage once per text change.
        /// Setting only `defaultParagraphStyle` would affect new typing, which a
        /// read-only view never does.
        func applyLineSpacing() {
            guard let textView, let storage = textView.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            guard full.length > 0 else { return }
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            storage.addAttribute(.paragraphStyle, value: paragraph, range: full)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            let range = textView.selectedRange()
            let value = range.length > 0
                ? (textView.string as NSString).substring(with: range)
                : ""
            if selection.wrappedValue != value {
                selection.wrappedValue = value
            }
        }
    }
}
