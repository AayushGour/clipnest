// OwnedSizeHostingTests.swift
//
// T-CRASH172 regression. Clipnest 1.7.1 still crashed (SIGTRAP via
// `_crashOnException:`, "more Update Constraints in Window passes than there
// are views") because the picker, the item preview and the Getting Started
// window hosted SwiftUI in a default `NSHostingView`, which measures its
// content during the window's Update Constraints pass. Every window whose size
// Clipnest owns must host through `OwnedSizeHosting` (empty `sizingOptions`).

import AppKit
import ClipnestCore
import ClipnestViewModels
import SwiftUI
import Testing

@testable import Clipnest

extension NSWindow {
  /// The view hosted INSIDE the window's container content view. Fails the
  /// calling test if a hosting view is the content view itself: that is what
  /// kept 1.7.2 crashing (`updateWindowContentSizeExtremaIfNecessary` runs
  /// inside the window's Update Constraints pass for a content-view host).
  @MainActor
  func hostedContent<V: NSView>(
    as type: V.Type, sourceLocation: SourceLocation = #_sourceLocation
  ) -> V? {
    #expect(
      !(contentView is any NSHostingViewProtocol), "hosting view is the contentView",
      sourceLocation: sourceLocation)
    return contentView?.subviews.first as? V
  }
}

/// Type-erased marker so a test can ask "is this any `NSHostingView<_>`".
protocol NSHostingViewProtocol {}
extension NSHostingView: NSHostingViewProtocol {}

@MainActor
@Suite("Windows own their size (T-CRASH172)")
struct OwnedSizeHostingTests {
  @Test("the picker's hosting view never drives the panel's frame, and it keeps its size")
  func pickerPanel() throws {
    let panel = PickerPanel {
      AnyView(Text("x").frame(maxWidth: .infinity, maxHeight: .infinity))
    }
    let host = try #require(panel.hostedContent(as: NSHostingView<AnyView>.self))
    #expect(host.sizingOptions == [])
    let before = panel.frame.size
    #expect(before == NSSize(width: 560, height: 420))
    panel.contentView?.layoutSubtreeIfNeeded()
    panel.layoutIfNeeded()
    #expect(panel.frame.size == before)
  }

  @Test("the preview's hosting controller never drives the panel, across content swaps")
  func previewPanel() async throws {
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("owned-size-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: dir) }
    let blobStore = BlobStore(baseDirectory: dir)
    let controller = ItemPreviewController()
    let anchor = NSRect(x: 600, y: 300, width: 560, height: 420)
    // `update` defers the panel work one run-loop turn (see its doc comment).
    func show(_ item: ClipItem) async throws {
      controller.update(
        item: item, blobStore: blobStore, besideAnchor: anchor,
        atVerticalCenter: 500, onPreviewHover: { _ in })
      try await Task.sleep(for: .milliseconds(50))
    }
    let text = ClipItem(kind: .text, previewText: "short", contentHash: "t")
    let file = ClipItem(kind: .file, previewText: "a.txt", contentHash: "f")
    try await show(text)
    let panel = try #require(controller.panel)
    defer { panel.orderOut(nil) }
    let hostedView = try #require(panel.hostedContent(as: NSView.self))
    let hosting = try #require(controller.hostingController)
    #expect(hosting.view === hostedView)
    #expect(hosting.sizingOptions == [])

    // The preview still sizes to its content: same size a default
    // (size-driving) hosting controller measured for the same item.
    func legacySize(_ item: ClipItem) -> NSSize {
      let legacy = NSHostingController(
        rootView: AnyView(
          ItemPreview(item: item, blobStore: blobStore, imageMaxWidth: 300, onHover: { _ in })
            .id(item.id)))
      let scratch = NSPanel(
        contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
      scratch.contentViewController = legacy
      let fitting = legacy.view.fittingSize
      return NSSize(width: max(fitting.width, 200), height: max(fitting.height, 100))
    }
    #expect(panel.frame.size == legacySize(text))
    try await show(file)
    #expect(controller.hostingController === hosting)  // reused across hovers
    #expect(panel.contentViewController == nil)
    #expect(hosting.sizingOptions == [])
    let fileSize = panel.frame.size
    #expect(fileSize == legacySize(file))

    // Content changing under a fixed panel (what a hover's async image load
    // does) must not move the frame: only `update`'s setContentSize may.
    hosting.rootView = AnyView(
      Text(String(repeating: "much taller\n", count: 50))
        .frame(maxWidth: .infinity, maxHeight: .infinity))
    panel.contentView?.layoutSubtreeIfNeeded()
    panel.layoutIfNeeded()
    #expect(panel.frame.size == fileSize)
  }

  @Test("idealSize reports what fittingSize did, and leaves sizingOptions empty")
  func idealSizeMatchesLegacyFittingSize() {
    let content = Text("hello").frame(width: 300, height: 150)
    #expect(NSHostingView(rootView: content).fittingSize == NSSize(width: 300, height: 150))
    let view = OwnedSizeHosting.makeView(rootView: content)
    #expect(view.fittingSize == .zero)  // why a plain fittingSize can't be used after clearing
    #expect(OwnedSizeHosting.idealSize(of: view) == NSSize(width: 300, height: 150))
    #expect(view.sizingOptions == [])
    let controller = OwnedSizeHosting.makeController(rootView: content)
    #expect(OwnedSizeHosting.idealSize(of: controller) == NSSize(width: 300, height: 150))
    #expect(controller.sizingOptions == [])
  }

  @Test("the Getting Started window installs fixed-size content that does not drive it")
  func welcomeWindow() throws {
    let defaults = try #require(UserDefaults(suiteName: "owned-size-\(UUID().uuidString)"))
    let session = WelcomeSession(
      settings: SettingsStore(defaults: defaults), isWindowVisible: { false })
    let window = WelcomeWindow(
      contentRect: NSRect(origin: .zero, size: WelcomeView.windowSize),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false  // as the controller does; ARC owns it
    defer { window.close() }
    WelcomeWindowController.install(
      WelcomeView(session: session, viewModel: session.viewModel, onClose: {}), in: window)
    let host = try #require(window.hostedContent(as: NSHostingView<WelcomeView>.self))
    #expect(host.sizingOptions == [])
    window.contentView?.layoutSubtreeIfNeeded()
    window.layoutIfNeeded()
    #expect(window.contentRect(forFrameRect: window.frame).size == WelcomeView.windowSize)
  }
}
