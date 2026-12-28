// EditorPanelSizingTests.swift
//
// T-CRASH171 regression. Clipnest 1.7.0 crashed (SIGTRAP, NSGenericException
// "more Update Constraints in Window passes than there are views") right after
// the user typed into an editor: the bare `NSHostingView` drove the panel's
// frame from the SwiftUI content's ideal size, so every keystroke that changed
// the text area's height resized the window, invalidated the safe area, and
// re-laid-out the window in a loop. `EditorPanel.present` now owns the size.

import AppKit
import ClipnestCore
import ClipnestViewModels
import SwiftUI
import Testing

@testable import Clipnest

@MainActor
@Suite("Editor panels own their size")
struct EditorPanelSizingTests {
  private static func allSubviews(of view: NSView) -> [NSView] {
    view.subviews + view.subviews.flatMap { allSubviews(of: $0) }
  }

  private static func presentItemEditor() -> ItemEditorWindow {
    let window = ItemEditorWindow()
    window.show(
      mode: .content(ClipItem(kind: .text, previewText: "x", contentHash: "h")),
      loaded: MacEditableRichText.load(rtf: nil, plainText: "seed"),
      richContentMissing: true,
      pickerPanel: nil,
      save: { _ in .itemNoLongerExists },
      onSaved: {},
      onClose: {})
    return window
  }

  @Test("the hosting view never drives the panel's frame")
  func hostingViewDoesNotDriveWindowSize() {
    let window = Self.presentItemEditor()
    defer { window.close() }
    let host = window.hostedContent(as: NSHostingView<ItemEditorView>.self)
    #expect(host != nil)
    #expect(host?.sizingOptions == [])
  }

  @Test("growing the text area keeps the panel frame stable")
  func typingDoesNotResizePanel() throws {
    let window = Self.presentItemEditor()
    defer { window.close() }
    let content = try #require(window.contentView)
    content.layoutSubtreeIfNeeded()
    let before = window.frame
    let textView = try #require(
      Self.allSubviews(of: content).compactMap { $0 as? EditorTextView }.first)
    for line in 0..<200 {
      textView.insertText("line \(line)\n", replacementRange: textView.selectedRange())
      window.layoutIfNeeded()
      window.displayIfNeeded()
      RunLoop.current.run(until: Date().addingTimeInterval(0.001))
    }
    #expect(window.frame == before)
  }

  @Test("the snippet editor is sized once and its hosting view does not drive the frame")
  func snippetEditorSizing() {
    let window = SnippetEditorWindow()
    window.show(
      mode: .create, pickerPanel: nil, tagError: { _ in nil }, expandShortcut: "⌥⌘E",
      onSave: { _, _, _ in }, onClose: {})
    defer { window.close() }
    let host = window.hostedContent(as: NSHostingView<SnippetFormView>.self)
    #expect(host?.sizingOptions == [])
    #expect(window.frame.size.width >= 360)
  }
}
