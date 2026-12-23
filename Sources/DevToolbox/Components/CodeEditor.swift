import SwiftUI
import AppKit

/// Native text editor backed by `NSTextView`.
///
/// This is the whole point of the native rewrite: scrolling, selection, caret
/// movement and text layout are handled by AppKit / Core Text directly. There is
/// no web view, no JavaScript, and no cross-process IPC on the keystroke path.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    var isEditable: Bool = true
    var placeholder: String = ""

    @Environment(\.pageActive) private var pageActive

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }

        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textColor = .labelColor
        // Let the enclosing card provide the surface colour.
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 11, height: 10)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true

        // Wrap long lines inside the visible width instead of scrolling sideways.
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: scrollView.contentSize.width,
            height: .greatestFiniteMagnitude
        )

        textView.string = text
        textView.isEditable = isEditable
        textView.isSelectable = true

        context.coordinator.textView = textView
        context.coordinator.updatePlaceholder(placeholder, isEditable: isEditable)

        // 隐藏页里也要保持隐藏，避免刚创建就抢光标。
        scrollView.isHidden = !pageActive
        textView.isHidden = !pageActive
        textView.isSelectable = pageActive

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        textView.isEditable = isEditable

        // Only touch the string when it actually differs, otherwise AppKit
        // resets the selection and the caret jumps on every keystroke.
        if textView.string != text {
            // Preserve a single caret position only. Restoring the full
            // `selectedRanges` array can make AppKit's NSSelectionArray reject
            // stale multi-ranges after an external text replacement.
            let oldLocation = textView.selectedRange.location
            textView.string = text
            let safeLocation = min(max(oldLocation, 0), text.utf16.count)
            textView.selectedRange = NSRange(location: safeLocation, length: 0)
        }

        context.coordinator.updatePlaceholder(placeholder, isEditable: isEditable)

        // 关键修复：SwiftUI 的 `.opacity(0)` 不会改 NSView 的 alphaValue，
        // 隐藏页的 NSTextView 依然会向窗口注册 I-beam 光标区，导致鼠标在
        // 任何空白处都变成文本光标。这里用真正的 `isHidden` 让它退出光标
        // 命中测试，并主动让窗口重算光标区（否则旧的 I-beam 可能残留）。
        let shouldHide = !pageActive
        if scrollView.isHidden != shouldHide {
            scrollView.isHidden = shouldHide
            textView.isHidden = shouldHide
            // 三重保险里最关键的一条：
            //
            // NSTextView 的 `.iBeam` 光标来自 `isSelectable` 为 true 时在
            // `resetCursorRects` 里注册的 cursor rect。仅靠 `isHidden`
            // 在部分 macOS 版本上因为窗口重算时机问题会留下残留光标区。
            // 把 `isSelectable` 一起关掉，它就根本不会再注册 I-beam——
            // 这是从源头断掉，而不是依赖 AppKit 的清理时机。
            textView.isSelectable = !shouldHide
            scrollView.window?.resetCursorRects()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        private let text: Binding<String>
        weak var textView: NSTextView?
        private var placeholderLabel: NSTextField?

        init(text: Binding<String>) {
            self.text = text
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            // Writing back into the binding is what drives live conversion.
            text.wrappedValue = textView.string
            updatePlaceholderVisibility()
        }

        func updatePlaceholder(_ placeholder: String, isEditable: Bool) {
            guard let textView else { return }

            if placeholderLabel == nil {
                let label = NSTextField(labelWithString: "")
                label.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
                label.textColor = .tertiaryLabelColor
                label.translatesAutoresizingMaskIntoConstraints = false
                textView.addSubview(label)
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: textView.leadingAnchor, constant: 15),
                    label.topAnchor.constraint(equalTo: textView.topAnchor, constant: 10)
                ])
                placeholderLabel = label
            }

            placeholderLabel?.stringValue = placeholder
            updatePlaceholderVisibility()
        }

        private func updatePlaceholderVisibility() {
            placeholderLabel?.isHidden = !(textView?.string.isEmpty ?? true)
        }
    }
}
