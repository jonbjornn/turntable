#if os(iOS)
import Metal
import QuartzCore
import SwiftUI
import UIKit

/// The model on the screen, and the fingers on it. It draws only while something changes, so a model that's just being
/// looked at uses no power.
@available(iOS 18, *)
struct StageView: UIViewRepresentable {
    let viewing: Viewing
    let top: Double, bottom: Double, trailing: Double
    /// Whether a tap looks for the object under it.
    let finds: Bool

    func makeUIView(context: Context) -> Canvas { Canvas(viewing: viewing) }

    func updateUIView(_ canvas: Canvas, context: Context) {
        canvas.covered = (top, bottom, trailing)
        canvas.once.isEnabled = finds
        viewing.reducesMotion = context.environment.accessibilityReduceMotion
        canvas.setNeedsLayout()
    }

    static func dismantleUIView(_ canvas: Canvas, coordinator: ()) { canvas.stop() }

    @MainActor final class Canvas: UIView, UIGestureRecognizerDelegate {
        override class var layerClass: AnyClass { CAMetalLayer.self }

        var covered = (top: 0.0, bottom: 0.0, trailing: 0.0)
        let once = UITapGestureRecognizer()
        private let viewing: Viewing
        private var link: CADisplayLink?
        private var last = 0.0
        private var isDirty = true
        private var metal: CAMetalLayer { layer as! CAMetalLayer }

        init(viewing: Viewing) {
            self.viewing = viewing
            super.init(frame: .zero)
            metal.pixelFormat = Stage.format
            metal.colorspace = Stage.colorSpace
            metal.framebufferOnly = false
            metal.isOpaque = true
            isMultipleTouchEnabled = true
            addGestures()
            viewing.wake = { [weak self] in self?.wake() }
            // What a layer held can be gone after the app was in the background.
            NotificationCenter.default.addObserver(self, selector: #selector(cameBack), name: UIApplication.willEnterForegroundNotification, object: nil)
        }

        @objc private func cameBack() { wake() }

        required init?(coder: NSCoder) { fatalError("Not used from a storyboard") }

        // MARK: Frames

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return stop() }
            guard link == nil else { return }
            let link = CADisplayLink(target: Ticker(self), selector: #selector(Ticker.tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
            wake()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let scale = window?.screen.nativeScale ?? traitCollection.displayScale
            metal.contentsScale = scale
            metal.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
            viewing.fit(width: bounds.width, height: bounds.height, top: covered.top, bottom: covered.bottom, trailing: covered.trailing)
            wake()
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        private func wake() {
            isDirty = true
            guard let link, link.isPaused else { return }
            last = 0
            link.isPaused = false
        }

        /// A display link keeps hold of its target, so it gets this instead of the view.
        private final class Ticker: NSObject {
            private weak var canvas: Canvas?
            init(_ canvas: Canvas) { self.canvas = canvas }
            @MainActor @objc func tick(_ link: CADisplayLink) {
                if let canvas { canvas.tick(link) } else { link.invalidate() }
            }
        }

        private func tick(_ link: CADisplayLink) {
            // Nothing to draw with or on yet. Opening the model wakes it up again.
            guard let device = viewing.device, bounds.width > 0 else { return link.isPaused = true }
            if metal.device == nil { metal.device = device }
            guard let drawable = metal.nextDrawable() else { return }
            isDirty = false
            let passed = last == 0 ? link.duration : link.targetTimestamp - last
            last = link.targetTimestamp
            nonisolated(unsafe) let ready = drawable
            let moving = viewing.draw(into: drawable.texture, after: passed) { ready.present() }
            if !moving && !isDirty { link.isPaused = true }
        }

        // MARK: Fingers

        private func addGestures() {
            let turn = UIPanGestureRecognizer(target: self, action: #selector(turned))
            turn.maximumNumberOfTouches = 1
            let move = UIPanGestureRecognizer(target: self, action: #selector(moved))
            move.minimumNumberOfTouches = 2
            // A trackpad's two fingers move it too. A mouse's wheel makes it larger or smaller.
            move.allowedScrollTypesMask = .continuous
            let wheel = UIPanGestureRecognizer(target: self, action: #selector(rolled))
            wheel.allowedScrollTypesMask = .discrete
            wheel.allowedTouchTypes = []
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
            let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice))
            twice.numberOfTapsRequired = 2
            once.addTarget(self, action: #selector(tapped))
            once.require(toFail: twice)
            for gesture in [turn, move, wheel, pinch, twice, once] {
                gesture.delegate = self
                addGestureRecognizer(gesture)
            }
        }

        func gestureRecognizer(_ one: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            // Two fingers move and zoom at once.
            [one, other].contains { $0 is UIPinchGestureRecognizer } && other.view === self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            viewing.hold()
            super.touchesBegan(touches, with: event)
        }

        private func step(_ gesture: UIPanGestureRecognizer) -> SIMD2<Double> {
            let way = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            return SIMD2(way.x, way.y)
        }

        @objc private func turned(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began { viewing.hold() }
            viewing.drag(step(gesture))
            if gesture.state == .ended { let speed = gesture.velocity(in: self); viewing.release(SIMD2(speed.x, speed.y)) }
            if gesture.state == .cancelled || gesture.state == .failed { viewing.release() }
        }

        @objc private func moved(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began { viewing.hold() }
            viewing.move(step(gesture))
            if gesture.state == .ended || gesture.state == .cancelled { viewing.release() }
        }

        @objc private func rolled(_ gesture: UIPanGestureRecognizer) {
            if gesture.state == .began { viewing.hold() }
            viewing.magnify(by: exp(step(gesture).y / 240), around: point(gesture))
            if gesture.state == .ended || gesture.state == .cancelled { viewing.release() }
        }

        @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
            if gesture.state == .began { viewing.hold() }
            viewing.magnify(by: gesture.scale, around: point(gesture))
            gesture.scale = 1
            if gesture.state == .ended || gesture.state == .cancelled { viewing.release() }
        }

        @objc private func tapped(_ gesture: UITapGestureRecognizer) { viewing.find(at: point(gesture)) }

        /// Closer to what was tapped, or back to all that's showing.
        @objc private func tappedTwice(_ gesture: UITapGestureRecognizer) {
            guard viewing.isFilled else { return viewing.fill() }
            let before = viewing.orbit
            viewing.magnify(by: 3, around: point(gesture))
            let after = viewing.orbit
            viewing.orbit = before
            viewing.go(to: after)
        }

        private func point(_ gesture: UIGestureRecognizer) -> SIMD2<Double> {
            let point = gesture.location(in: self)
            return SIMD2(point.x, point.y)
        }
    }
}
#endif
