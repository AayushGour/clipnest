// OwnedSizeHosting.swift
//
// T-CRASH172 (follow-up to T-CRASH171): the one place that creates SwiftUI
// hosting views/controllers for windows whose size Clipnest or AppKit owns.
//
// By default an `NSHostingView` has `sizingOptions` of `.minSize`, `.maxSize`
// and `.intrinsicContentSize` (a controller also `.preferredContentSize`). As a
// window's content view it then measures its SwiftUI content INSIDE the
// window's Update Constraints pass (`updateWindowContentSizeExtremaIfNecessary`
// -> `minSize` -> `_sizeThatFits`). That measurement can dirty the SwiftUI
// graph, which calls `setNeedsUpdateConstraints` on the window mid-pass, and
// AppKit throws ("more Update Constraints in Window passes than there are
// views") — uncatchable from Swift, so the app dies with SIGTRAP. 1.7.0 hit
// it in the editors (T-CRASH171); 1.7.1 fixed only those and the same
// backtrace (no Clipnest frames) killed 1.7.1 on macOS 27.0.1.
//
// Hosting views are also never a window's `contentView` (see `install`).
//
// Windows built here never let SwiftUI content measure itself during layout:
// `sizingOptions` is empty, so the window frame only ever changes through our
// own `setContentSize` / AppKit's resize, never as a side effect of content.
//
// MEASURING: with the options cleared, `NSView.fittingSize` reports 0x0 (it
// reads the intrinsic size the view no longer publishes). A window sized from
// its content calls `idealSize(of:)`, which publishes the intrinsic size for
// the duration of one explicit measurement (from our own call site, never from
// inside AppKit's layout pass) and returns the same number `fittingSize` did
// before the options were cleared. (`NSHostingController.sizeThatFits` is NOT
// equivalent: it sizes scroll views to their maximum frame.)

import AppKit
import SwiftUI

@MainActor
enum OwnedSizeHosting {
  /// A hosting view that never drives its window's size.
  static func makeView<Root: View>(rootView: Root) -> NSHostingView<Root> {
    let host = NSHostingView(rootView: rootView)
    host.sizingOptions = []
    return host
  }

  /// A hosting controller whose view never drives its window's size.
  static func makeController<Root: View>(rootView: Root) -> NSHostingController<Root> {
    let controller = NSHostingController(rootView: rootView)
    controller.sizingOptions = []
    return controller
  }

  /// Makes `hosted` the content of `window` WITHOUT being the window's
  /// `contentView`. A hosting view that is a window's content view runs
  /// `updateWindowContentSizeExtremaIfNecessary` inside the window's Update
  /// Constraints pass even with empty `sizingOptions`; that pass re-runs the
  /// SwiftUI graph, and when the window has moved/resized meanwhile the graph
  /// re-dirties constraints mid-pass and AppKit throws (the first 1.7.2 fix
  /// attempt, which only cleared `sizingOptions`, still crashed this way when
  /// the preview panel was repositioned on selection change).
  /// Nested inside a plain container the hosting view has no window extrema
  /// to maintain. `window` keeps its current size.
  static func install(_ hosted: NSView, in window: NSWindow) {
    let size = window.contentRect(forFrameRect: window.frame).size
    let container = NSView(frame: NSRect(origin: .zero, size: size))
    hosted.translatesAutoresizingMaskIntoConstraints = true
    hosted.frame = container.bounds
    hosted.autoresizingMask = [.width, .height]
    container.addSubview(hosted)
    window.contentView = container
  }

  /// The content's ideal size, for a view made by `makeView`.
  static func idealSize<Root: View>(of host: NSHostingView<Root>) -> NSSize {
    let original = host.sizingOptions
    host.sizingOptions = [.intrinsicContentSize]
    defer { host.sizingOptions = original }
    return host.fittingSize
  }

  /// The content's ideal size, for a controller made by `makeController`.
  static func idealSize<Root: View>(of controller: NSHostingController<Root>) -> NSSize {
    let original = controller.sizingOptions
    controller.sizingOptions = [.intrinsicContentSize]
    defer { controller.sizingOptions = original }
    return controller.view.fittingSize
  }
}
