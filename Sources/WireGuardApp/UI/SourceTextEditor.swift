// SPDX-License-Identifier: MIT
import SwiftUI

#if os(macOS)
import AppKit
typealias ConfigurationSourceFont = NSFont
private typealias SourceColor = NSColor
#else
import UIKit
typealias ConfigurationSourceFont = UIFont
private typealias SourceColor = UIColor
#endif

enum ConfigurationSyntax {
    // The lexer returns UTF-8 byte offsets; TextKit stores ranges in UTF-16.
    // Advance through the source once, including comments containing Unicode.
    static func forEachSpan(in source: String, _ visit: (highlight_type, NSRange) -> Void) {
        guard let first = highlight_config(source) else { return }
        defer { free(first) }
        let bytes = source.utf8
        var index = bytes.startIndex
        var byteOffset = 0
        var utf16Offset = 0

        func advance(to offset: Int) {
            let next = bytes.index(index, offsetBy: offset - byteOffset)
            utf16Offset += source[index..<next].utf16.count
            index = next
            byteOffset = offset
        }

        var cursor = first
        while cursor.pointee.type != HighlightEnd {
            let span = cursor.pointee
            advance(to: span.start)
            let start = utf16Offset
            advance(to: span.start + span.len)
            visit(span.type, NSRange(location: start, length: utf16Offset - start))
            cursor = cursor.successor()
        }
    }

    @MainActor static func apply(to storage: NSTextStorage, font: ConfigurationSourceFont) {
        let source = storage.string
        let range = NSRange(location: 0, length: storage.length)
        #if os(macOS)
        let textColor = NSColor.labelColor
        let commentColor = NSColor.secondaryLabelColor
        #else
        let textColor = UIColor.label
        let commentColor = UIColor.secondaryLabel
        #endif
        storage.beginEditing()
        defer { storage.endEditing() }
        storage.setAttributes([.foregroundColor: textColor, .font: font], range: range)
        forEachSpan(in: source) { type, span in
            let color: SourceColor
            switch type {
            case HighlightError:
                color = .systemRed
                storage.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: color], range: span)
            case HighlightSection: color = .systemTeal
            case HighlightField: color = .systemPurple
            case HighlightPublicKey, HighlightPrivateKey, HighlightPresharedKey: color = .systemOrange
            case HighlightHost, HighlightIP: color = .systemBlue
            case HighlightPort, HighlightCidr, HighlightMTU, HighlightKeepalive: color = .systemIndigo
            case HighlightComment: color = commentColor
            default: color = textColor
            }
            storage.addAttribute(.foregroundColor, value: color, range: span)
        }
    }
}

#if os(macOS)
struct SourceTextEditor: NSViewRepresentable {
    @Binding var text: String

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        let font = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

        init(_ text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            if text.wrappedValue != editor.string { text.wrappedValue = editor.string }
            if !editor.hasMarkedText(), let storage = editor.textStorage { ConfigurationSyntax.apply(to: storage, font: font) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.delegate = context.coordinator
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isContinuousSpellCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticDataDetectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.font = context.coordinator.font
        editor.textContainerInset = NSSize(width: 6, height: 8)
        editor.setAccessibilityIdentifier("configuration-source")
        editor.setAccessibilityLabel(tr("editorConfigurationSource"))
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let editor = scroll.documentView as? NSTextView, editor.string != text, let storage = editor.textStorage else { return }
        editor.string = text
        ConfigurationSyntax.apply(to: storage, font: context.coordinator.font)
    }
}
#else
struct SourceTextEditor: UIViewRepresentable {
    @Binding var text: String

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>

        init(_ text: Binding<String>) { self.text = text }

        func textViewDidChange(_ editor: UITextView) {
            if text.wrappedValue != editor.text { text.wrappedValue = editor.text }
            if editor.markedTextRange == nil, let font = editor.font {
                ConfigurationSyntax.apply(to: editor.textStorage, font: font)
                editor.typingAttributes = [.font: font, .foregroundColor: UIColor.label]
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeUIView(context: Context) -> UITextView {
        let editor = UITextView()
        editor.delegate = context.coordinator
        editor.autocorrectionType = .no
        editor.autocapitalizationType = .none
        editor.spellCheckingType = .no
        editor.smartDashesType = .no
        editor.smartQuotesType = .no
        editor.smartInsertDeleteType = .no
        editor.textContainerInset = UIEdgeInsets(top: 8, left: 6, bottom: 8, right: 6)
        editor.accessibilityIdentifier = "configuration-source"
        editor.accessibilityLabel = tr("editorConfigurationSource")
        return editor
    }

    func updateUIView(_ editor: UITextView, context: Context) {
        context.coordinator.text = $text
        let font = UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .body, compatibleWith: editor.traitCollection).pointSize, weight: .regular)
        let textChanged = editor.text != text
        guard textChanged || editor.font != font else { return }
        if textChanged { editor.text = text }
        editor.font = font
        ConfigurationSyntax.apply(to: editor.textStorage, font: font)
    }
}
#endif
