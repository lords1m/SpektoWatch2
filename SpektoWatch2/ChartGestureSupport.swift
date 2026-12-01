import SwiftUI
import UIKit

enum ChartGestureMode: Equatable {
    case homeScreen
    case fullScreen
    case passive
}

enum ChartTouchPhase: Equatable {
    case began
    case changed
    case ended
    case cancelled
}

enum ChartTouchKind: Equatable {
    case pan
    case horizontalPinch
    case verticalPinch
    case pinch
}

struct ChartTouchValue {
    let phase: ChartTouchPhase
    let kind: ChartTouchKind
    let touchCount: Int
    let location: CGPoint
    let translation: CGSize
    let velocity: CGSize
    let scaleX: CGFloat
    let scaleY: CGFloat
}

enum ChartGestureMath {
    static func pinchKind(startVector: CGVector) -> ChartTouchKind {
        let angleFromHorizontal = atan2(abs(startVector.dy), abs(startVector.dx)) * 180 / .pi
        if angleFromHorizontal < 30 { return .horizontalPinch }
        if angleFromHorizontal > 60 { return .verticalPinch }
        return .pinch
    }

    static func scale(current: CGFloat, initial: CGFloat) -> CGFloat {
        max(0.02, abs(current) / max(abs(initial), 1))
    }
}

struct ChartGestureHint: View {
    let text: String

    @AppStorage("chartGestureHintShown") private var hasShownHint = false
    @State private var isVisible = false

    var body: some View {
        Group {
            if isVisible {
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
                    .allowsHitTesting(false)
            }
        }
        .task {
            guard !hasShownHint else { return }
            hasShownHint = true
            withAnimation(.easeInOut(duration: 0.2)) { isVisible = true }
            try? await Task.sleep(for: .seconds(4))
            withAnimation(.easeInOut(duration: 0.2)) { isVisible = false }
        }
    }
}

struct ChartGestureOverlay: UIViewRepresentable {
    var mode: ChartGestureMode
    var onTap: () -> Void = {}
    var onTapAt: ((CGPoint) -> Void)?
    var onDoubleTap: () -> Void = {}
    var onScrub: (CGPoint?) -> Void = { _ in }
    var onTouch: (ChartTouchValue) -> Void = { _ in }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = true

        let singleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleSingleTap(_:))
        )
        singleTap.numberOfTapsRequired = 1
        singleTap.cancelsTouchesInView = false

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        doubleTap.cancelsTouchesInView = false
        singleTap.require(toFail: doubleTap)

        let touch = AxisAwareTouchRecognizer(target: nil, action: nil)
        touch.delegate = context.coordinator
        touch.cancelsTouchesInView = false
        touch.delaysTouchesBegan = false
        touch.delaysTouchesEnded = false
        touch.onValue = { [weak coordinator = context.coordinator] value in
            coordinator?.handleTouch(value)
        }

        let hold = UILongPressGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleHold(_:))
        )
        hold.minimumPressDuration = 0.35
        hold.cancelsTouchesInView = false
        hold.delegate = context.coordinator

        [singleTap, doubleTap, touch, hold].forEach(view.addGestureRecognizer)
        context.coordinator.singleTap = singleTap
        context.coordinator.doubleTap = doubleTap
        context.coordinator.touch = touch
        context.coordinator.hold = hold
        context.coordinator.parent = self
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
        let enabled = mode != .passive
        context.coordinator.singleTap?.isEnabled = enabled
        context.coordinator.doubleTap?.isEnabled = enabled
        context.coordinator.touch?.isEnabled = enabled
        context.coordinator.touch?.requiresTwoTouches = mode == .homeScreen
        context.coordinator.hold?.isEnabled = mode == .fullScreen
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ChartGestureOverlay
        weak var singleTap: UITapGestureRecognizer?
        weak var doubleTap: UITapGestureRecognizer?
        weak var touch: AxisAwareTouchRecognizer?
        weak var hold: UILongPressGestureRecognizer?
        private var isScrubbing = false

        init(_ parent: ChartGestureOverlay) {
            self.parent = parent
        }

        @objc func handleSingleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            let point = recognizer.location(in: recognizer.view)
            if let onTapAt = parent.onTapAt {
                onTapAt(point)
            } else {
                parent.onTap()
            }
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended else { return }
            parent.onDoubleTap()
        }

        func handleTouch(_ value: ChartTouchValue) {
            if isScrubbing {
                if value.phase == .ended || value.phase == .cancelled {
                    isScrubbing = false
                }
                return
            }
            parent.onTouch(value)
        }

        @objc func handleHold(_ recognizer: UILongPressGestureRecognizer) {
            let point = recognizer.location(in: recognizer.view)
            switch recognizer.state {
            case .began, .changed:
                isScrubbing = true
                parent.onScrub(point)
            case .ended, .cancelled, .failed:
                isScrubbing = false
                parent.onScrub(nil)
            default:
                break
            }
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

private final class AxisAwareTouchRecognizer: UIGestureRecognizer {
    var onValue: ((ChartTouchValue) -> Void)?
    var requiresTwoTouches = false

    private var touchOrder: [ObjectIdentifier] = []
    private var points: [ObjectIdentifier: CGPoint] = [:]
    private var startPoints: [ObjectIdentifier: CGPoint] = [:]
    private var startCentroid: CGPoint = .zero
    private var previousCentroid: CGPoint = .zero
    private var previousTimestamp: TimeInterval = 0
    private var velocity: CGSize = .zero
    private var startVector = CGVector.zero
    private var kind: ChartTouchKind = .pan
    private var hasRecognized = false
    private var touchCountAtStart = 0

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func reset() {
        super.reset()
        touchOrder.removeAll(keepingCapacity: true)
        points.removeAll(keepingCapacity: true)
        startPoints.removeAll(keepingCapacity: true)
        startCentroid = .zero
        previousCentroid = .zero
        previousTimestamp = 0
        velocity = .zero
        startVector = .zero
        kind = .pan
        hasRecognized = false
        touchCountAtStart = 0
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view else {
            state = .failed
            return
        }
        guard touchOrder.count + touches.count <= 2 else {
            state = .failed
            return
        }

        for touch in touches {
            let id = ObjectIdentifier(touch)
            touchOrder.append(id)
            let location = touch.location(in: view)
            points[id] = location
            startPoints[id] = location
        }
        touchCountAtStart = touchOrder.count

        if touchOrder.count == 2, startVector == .zero {
            let pair = touchOrder.compactMap { points[$0] }
            startCentroid = Self.centroid(pair)
            startVector = CGVector(dx: pair[1].x - pair[0].x, dy: pair[1].y - pair[0].y)
            kind = ChartGestureMath.pinchKind(startVector: startVector)
        } else if touchOrder.count == 1 {
            startCentroid = points[touchOrder[0]] ?? .zero
        }
        previousCentroid = startCentroid
        previousTimestamp = event.timestamp
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let view, !touchOrder.isEmpty else { return }
        for touch in touches {
            points[ObjectIdentifier(touch)] = touch.location(in: view)
        }

        let currentPoints = touchOrder.compactMap { points[$0] }
        guard !requiresTwoTouches || touchCountAtStart == 2 else { return }
        let location = Self.centroid(currentPoints)
        let translation = CGSize(width: location.x - startCentroid.x, height: location.y - startCentroid.y)
        let elapsed = event.timestamp - previousTimestamp
        if elapsed > 0.001 {
            velocity = CGSize(
                width: (location.x - previousCentroid.x) / elapsed,
                height: (location.y - previousCentroid.y) / elapsed
            )
        }
        previousCentroid = location
        previousTimestamp = event.timestamp
        let movement = hypot(translation.width, translation.height)
        let pinchScales = scales(currentPoints)
        let scaleDelta = abs(pinchScales.x - 1) + abs(pinchScales.y - 1)

        guard hasRecognized || movement >= 3 || (touchCountAtStart == 2 && scaleDelta >= 0.04) else { return }
        let phase: ChartTouchPhase = hasRecognized ? .changed : .began
        hasRecognized = true
        state = state == .possible ? .began : .changed

        let currentKind: ChartTouchKind = touchCountAtStart == 2 && scaleDelta >= 0.04 ? kind : .pan
        onValue?(ChartTouchValue(
            phase: phase,
            kind: currentKind,
            touchCount: touchCountAtStart,
            location: location,
            translation: translation,
            velocity: velocity,
            scaleX: pinchScales.x,
            scaleY: pinchScales.y
        ))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(phase: .ended)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish(phase: .cancelled)
        state = .cancelled
    }

    private func finish(phase: ChartTouchPhase) {
        guard hasRecognized else {
            state = .failed
            return
        }
        let currentPoints = touchOrder.compactMap { points[$0] }
        onValue?(ChartTouchValue(
            phase: phase,
            kind: kind,
            touchCount: touchCountAtStart,
            location: Self.centroid(currentPoints),
            translation: .zero,
            velocity: velocity,
            scaleX: 1,
            scaleY: 1
        ))
        state = .ended
    }

    private func scales(_ currentPoints: [CGPoint]) -> (x: CGFloat, y: CGFloat) {
        guard touchCountAtStart == 2, touchOrder.count == 2 else { return (1, 1) }
        let start = touchOrder.compactMap { startPoints[$0] }
        guard start.count == 2, currentPoints.count == 2 else { return (1, 1) }
        let startX = start[1].x - start[0].x
        let startY = start[1].y - start[0].y
        let currentX = currentPoints[1].x - currentPoints[0].x
        let currentY = currentPoints[1].y - currentPoints[0].y
        switch kind {
        case .horizontalPinch:
            return (ChartGestureMath.scale(current: currentX, initial: startX), 1)
        case .verticalPinch:
            return (1, ChartGestureMath.scale(current: currentY, initial: startY))
        case .pinch:
            return (
                ChartGestureMath.scale(current: currentX, initial: startX),
                ChartGestureMath.scale(current: currentY, initial: startY)
            )
        case .pan:
            return (1, 1)
        }
    }

    private static func centroid(_ points: [CGPoint]) -> CGPoint {
        guard !points.isEmpty else { return .zero }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }
}
