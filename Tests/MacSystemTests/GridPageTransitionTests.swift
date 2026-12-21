#if os(macOS)
import AppKit
import MacTheme
import Testing
@testable import AppUI

@MainActor
@Suite(.serialized) struct GridPageTransitionTests {
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
    }

    @Test func incomingGridUsesSharedFadeAndRiseAlignment() throws {
        let view = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        GridPageTransition.play(on: view, reduceMotion: false)
        let group = try #require(view.layer?.animation(forKey: GridPageTransition.animationKey) as? CAAnimationGroup)
        #expect(group.duration == ViewTransitionTiming.groupFade)
        #expect(group.animations?.count == 2)
        let rise = try #require(group.animations?.compactMap { $0 as? CABasicAnimation }
            .first { $0.keyPath == "transform.translation.y" })
        #expect((rise.fromValue as? CGFloat) == CGFloat(ViewTransitionTiming.groupRise))
        #expect((rise.toValue as? CGFloat) == 0)
    }

    @Test func rapidInversionReplacesTheSameAnimationAndReducedMotionOnlyFades() throws {
        let view = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        GridPageTransition.play(on: view, reduceMotion: false)
        GridPageTransition.play(on: view, reduceMotion: false)
        #expect(view.layer?.animationKeys()?.filter { $0 == GridPageTransition.animationKey }.count == 1)

        GridPageTransition.play(on: view, reduceMotion: true)
        let reduced = try #require(view.layer?.animation(forKey: GridPageTransition.animationKey) as? CAAnimationGroup)
        #expect(reduced.duration == ViewTransitionTiming.reducedFade)
        #expect(reduced.animations?.count == 1)
    }

    @Test func gridTransitionDoesNotMoveKeyboardFocus() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let view = FlippedView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        window.contentView?.addSubview(view)
        #expect(window.makeFirstResponder(view))
        GridPageTransition.play(on: view, reduceMotion: false)
        #expect(window.firstResponder === view)
    }

    @Test func nativeDetailSwipeReturnsOnlyOnHorizontalRightwardGesture() {
        var backCount = 0
        #expect(AlbumPageBackGesture.handle(deltaX: -1, onBack: { backCount += 1 }))
        #expect(backCount == 1)
        #expect(!AlbumPageBackGesture.handle(deltaX: 1, onBack: { backCount += 1 }))
        #expect(!AlbumPageBackGesture.handle(deltaX: 0, onBack: { backCount += 1 }))
        #expect(backCount == 1)
    }

    @Test func eachGridIdentityRestoresItsScrollAndSelection() throws {
        let cache = GridPageTransition.StateCache()
        #expect(cache.change(to: "root", capturing: .init(origin: .zero, selection: [])) == nil)
        let toSubscriptions = try #require(cache.change(to: "subscriptions", capturing: .init(
            origin: NSPoint(x: 0, y: 260), selection: ["all-playlists-selection"]
        )))
        #expect(toSubscriptions.restored == nil)
        #expect(toSubscriptions.shouldAnimate)

        let root = try #require(cache.change(to: "root", capturing: .init(
            origin: NSPoint(x: 0, y: -18), selection: ["sub-playlist"]
        )))
        #expect(root.shouldAnimate)
        let restoredRoot = try #require(root.restored)
        #expect(restoredRoot.origin == NSPoint(x: 0, y: 260))
        #expect(restoredRoot.selection == ["all-playlists-selection"])

        let subscriptions = try #require(cache.change(to: "subscriptions", capturing: .init(
            origin: NSPoint(x: 0, y: 400), selection: ["all-playlists-selection"]
        )))
        let restoredSubscriptions = try #require(subscriptions.restored)
        #expect(restoredSubscriptions.origin == NSPoint(x: 0, y: -18))
        #expect(restoredSubscriptions.selection == ["sub-playlist"])

        #expect(cache.change(to: nil, capturing: .init(origin: .zero, selection: [])) == nil)
        let returned = try #require(cache.change(to: "subscriptions", capturing: .init(
            origin: .zero, selection: []
        )))
        #expect(!returned.shouldAnimate)
        #expect(returned.restored == restoredSubscriptions)
    }
}
#endif
