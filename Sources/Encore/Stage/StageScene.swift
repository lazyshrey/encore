import EncoreCore
import RealityKit
@preconcurrency import QuartzCore
import SwiftUI

/// The earbuds and their case as objects in the room. Pages don't draw them: they ask for a pose
@MainActor
final class StageScene {
    enum Shot: Equatable {
        case stowed, pair, single, stem(BudPart), inside
    }

    private struct Pose {
        var position: SIMD3<Float>
        /// Degrees: pitch, yaw, roll
        var turn: SIMD3<Float>
        var scale: Float

        var transform: Transform {
            let radians = turn * .pi / 180
            let rotation = simd_quatf(angle: radians.y, axis: [0, 1, 0]) * simd_quatf(angle: radians.x, axis: [1, 0, 0]) * simd_quatf(angle: radians.z, axis: [0, 0, 1])
            return Transform(scale: SIMD3(repeating: scale), rotation: rotation, translation: position)
        }
    }

    let root = Entity()
    let camera = PerspectiveCamera()
    private(set) var environment: EnvironmentResource?
    /// Asks for frames for this many seconds. Nothing is drawn while the scene is still
    var wake: (Double) -> Void = { _ in }
    /// Everything that turns when the person drags
    private let turntable = Entity()
    private let left = Entity()
    private let right = Entity()
    private let chargingCase = Entity()
    private var lid: Entity?
    private var shot: Shot?
    private var finish: Finish?
    private var spin = SIMD2<Float>.zero
    private var wanted: Shot?
    private var isOnStage = false
    private var isLoaded = false
    private var sequence: Task<Void, Never>?
    private var landing: Task<Void, Never>?
    /// The earbuds turn on the spot while they stand as a pair; everything else holds still
    private var spinStart: CFTimeInterval?
    private var spinHome: [simd_quatf] = []
    private var arrival: Task<Void, Never>?
    var allowsSpin = true { didSet { if allowsSpin != oldValue { spinWhenLanded(after: 0) } } }
    var isSpinning: Bool { spinStart != nil }
    private static let secondsPerTurn = 14.0

    func load() async {
        guard !isLoaded else { return }
        isLoaded = true
        root.addChild(turntable)
        for (entity, name) in [(left, "BudLeft"), (right, "BudRight"), (chargingCase, "Case")] {
            turntable.addChild(entity)
            guard let url = Assets.url("Models/\(name).usdz"), let model = try? await Entity(contentsOf: url) else { continue }
            entity.addChild(model)
        }
        lid = chargingCase.findEntity(named: "Lid")

        camera.camera.fieldOfViewInDegrees = 24
        camera.camera.near = 0.05
        camera.position = [0, 0, 2.4]
        root.addChild(camera)
        await light()
    }

    /// A photographer's softboxes, painted as a panorama: broad light from the top left, a rim from the right
    private func light() async {
        if let image = Self.studio() { environment = try? await EnvironmentResource(equirectangular: image, withName: "studio") }
        let key = DirectionalLight()
        key.light.intensity = 2200
        key.look(at: .zero, from: [-1.2, 1.6, 1.6], relativeTo: nil)
        root.addChild(key)
    }

    private static func studio() -> CGImage? {
        let width = 1024, height = 512
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 32, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        func color(_ level: CGFloat, _ warmth: CGFloat = 0) -> CGColor { CGColor(colorSpace: space, components: [level * (1 + warmth), level, level * (1 - warmth), 1])! }
        let floor = CGGradient(colorsSpace: space, colors: [color(0.10), color(0.22), color(0.55)] as CFArray, locations: [0, 0.5, 1])!
        context.drawLinearGradient(floor, start: .zero, end: CGPoint(x: 0, y: height), options: [])
        func softbox(_ rect: CGRect, _ level: CGFloat, _ warmth: CGFloat) {
            // Stacked, shrinking boxes give the edge a falloff
            for step in 0..<12 {
                let inset = CGFloat(step) * 3
                context.setFillColor(color(level * CGFloat(step + 1) / 12, warmth))
                context.addPath(CGPath(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerWidth: 24, cornerHeight: 24, transform: nil))
                context.fillPath()
            }
        }
        softbox(CGRect(x: 250, y: 300, width: 230, height: 150), 5.0, 0.02)
        softbox(CGRect(x: 760, y: 190, width: 90, height: 240), 3.2, -0.05)
        softbox(CGRect(x: 60, y: 200, width: 80, height: 200), 1.8, 0.05)
        return context.makeImage()
    }

    // MARK: Poses

    /// Called once the scene is on screen. Connected earbuds start in the case, so opening it is the first thing seen
    func enter(animated: Bool) async {
        isOnStage = true
        let first = wanted ?? .stowed
        show(animated ? .stowed : first, animated: false)
        wanted = first
        // Animations started before the renderer has taken the models in are dropped
        try? await Task.sleep(for: .milliseconds(250))
        show(wanted ?? first, animated: animated)
    }

    /// Before the models are in the room this only remembers the pose; `enter` plays it
    func show(_ next: Shot, animated: Bool) {
        wanted = next
        guard isOnStage, next != shot else { return }
        wake(3.5)
        let previous = shot
        shot = next
        var l = Pose(position: [-0.122, 0.1, 0], turn: [5, 24, 6], scale: 9)
        var r = Pose(position: [0.122, 0.1, 0], turn: [5, -24, -6], scale: 9)
        var c = Pose(position: [0, -1.1, -0.3], turn: [14, 0, 0], scale: 7)
        switch next {
        case .pair: break
        case .stowed:
            c = Pose(position: [0, 0.1, 0], turn: [14, 0, 0], scale: 6.6)
        case .single:
            l = Pose(position: [0, 0.12, 0], turn: [4, 148, 10], scale: 13.5)
            r = Pose(position: [0.9, 0.12, -0.3], turn: [6, -40, -7], scale: 10.5)
        case .stem(let part):
            let near = Pose(position: [0, 0.1, 0], turn: [2, part == .left ? 14 : -14, 0], scale: 15)
            let far = Pose(position: [part == .left ? 0.9 : -0.9, 0.1, -0.3], turn: [6, 0, 0], scale: 10.5)
            l = part == .left ? near : far
            r = part == .left ? far : near
        case .inside:
            l = Pose(position: [-0.105, 0.1, 0], turn: [4, 150, 8], scale: 8.8)
            r = Pose(position: [0.105, 0.1, 0], turn: [4, -150, -8], scale: 8.8)
        }
        sequence?.cancel()
        landing?.cancel()
        stopSpin()
        defer { spinWhenLanded(after: !animated ? 0 : previous == .stowed ? 2.7 : 1.1) }
        let ends = next == .stowed ? [c.transform * Self.seat(.left), c.transform * Self.seat(.right)] : [l.transform, r.transform]
        if animated {
            // Whatever happened to the animation, this is where they end up
            landing = Task {
                try? await Task.sleep(for: .seconds(2.6))
                guard !Task.isCancelled else { return }
                for (entity, end) in zip([left, right], ends) where simd_distance(entity.position, end.translation) > 0.001 {
                    entity.stopAllAnimations()
                    entity.transform = end
                }
                wake(0.3)
            }
        }
        chargingCase.isEnabled = true
        if next == .stowed {
            place(chargingCase, c.transform, animated ? 0.8 : 0)
            place(left, c.transform * Self.seat(.left), animated ? 0.8 : 0)
            place(right, c.transform * Self.seat(.right), animated ? 0.8 : 0)
            turnLid(0, animated ? 0.6 : 0)
        } else if previous == .stowed, animated {
            // The one staged moment: the lid opens, the earbuds lift clear, then the case drops away
            let stowed = chargingCase.transform
            sequence = Task {
                turnLid(-105, 0.55)
                try? await Task.sleep(for: .seconds(0.4))
                guard !Task.isCancelled else { return }
                for (entity, part) in [(left, BudPart.left), (right, .right)] {
                    var lifted = stowed * Self.seat(part)
                    lifted.translation.y += 0.22
                    place(entity, lifted, 0.6)
                }
                try? await Task.sleep(for: .seconds(0.5))
                guard !Task.isCancelled else { return }
                place(left, l.transform, 1)
                place(right, r.transform, 1)
                place(chargingCase, c.transform, 0.8)
                try? await Task.sleep(for: .seconds(0.8))
                guard !Task.isCancelled else { return }
                chargingCase.isEnabled = false
            }
        } else {
            place(left, l.transform, animated ? 0.9 : 0)
            place(right, r.transform, animated ? 0.9 : 0)
            place(chargingCase, c.transform, 0)
            chargingCase.isEnabled = false
        }
        settle(animated: animated)
    }

    // MARK: Spin

    private func spinWhenLanded(after delay: Double) {
        arrival?.cancel()
        guard shot == .pair, allowsSpin else { return stopSpin() }
        arrival = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, shot == .pair else { return }
            landing?.cancel()
            for entity in [left, right] { entity.stopAllAnimations() }
            spinHome = [left.orientation, right.orientation]
            spinStart = CACurrentMediaTime()
            wake(0.3)
        }
    }

    private func stopSpin() {
        arrival?.cancel()
        spinStart = nil
    }

    /// Called for every frame. Mirrored, so the two always face each other the same way
    func advance(to now: CFTimeInterval) {
        guard let spinStart, spinHome.count == 2 else { return }
        let time = now - spinStart
        // Eases into its speed over the first two seconds
        let turned = time < 2 ? time * time / 4 : time - 1
        let angle = Float((turned / Self.secondsPerTurn).truncatingRemainder(dividingBy: 1) * 2 * .pi)
        left.orientation = simd_quatf(angle: angle, axis: [0, 1, 0]) * spinHome[0]
        right.orientation = simd_quatf(angle: -angle, axis: [0, 1, 0]) * spinHome[1]
    }

    /// Where an earbud sits in the case, from tools/models/README.md
    private static func seat(_ part: BudPart) -> Transform {
        let side: Float = part == .left ? -1 : 1
        return Transform(rotation: simd_quatf(angle: side * 59 * .pi / 180, axis: [0, 1, 0]), translation: [side * 0.01392727, 0.00550731, 0.00072008])
    }

    private func turnLid(_ degrees: Float, _ time: Double) {
        guard let lid else { return }
        var turned = lid.transform
        turned.rotation = simd_quatf(angle: degrees * .pi / 180, axis: [1, 0, 0])
        if time == 0 { lid.transform = turned } else { lid.move(to: turned, relativeTo: lid.parent, duration: time, timingFunction: .easeInOut) }
    }

    private func place(_ entity: Entity, _ transform: Transform, _ time: Double) {
        if time == 0 { entity.transform = transform } else {
            entity.move(to: transform, relativeTo: turntable, duration: time, timingFunction: .cubicBezier(controlPoint1: [0.22, 0.8], controlPoint2: [0.2, 1]))
        }
    }

    // MARK: Hand

    func turn(by translation: CGSize) {
        spin = [Float(translation.height) * 0.004, Float(translation.width) * 0.008]
        wake(0.3)
        turntable.stopAllAnimations()
        turntable.orientation = simd_quatf(angle: spin.y, axis: [0, 1, 0]) * simd_quatf(angle: min(max(spin.x, -0.7), 0.7), axis: [1, 0, 0])
    }

    func settle(animated: Bool) {
        spin = .zero
        wake(1.2)
        if animated { turntable.move(to: Transform(), relativeTo: root, duration: 0.8, timingFunction: .easeOut) } else { turntable.transform = Transform() }
    }

    // MARK: Finish

    func paint(_ next: Finish) {
        guard next != finish else { return }
        finish = next
        wake(0.5)
        func visit(_ entity: Entity) {
            if var model = entity.components[ModelComponent.self] {
                model.materials = model.materials.map { material in
                    guard var physical = material as? PhysicallyBasedMaterial, let name = physical.name, let look = Self.look(name, next) else { return material }
                    physical.baseColor.tint = look.color
                    physical.roughness = .init(floatLiteral: look.roughness)
                    return physical
                }
                entity.components.set(model)
            }
            entity.children.forEach(visit)
        }
        visit(turntable)
    }

    private static func look(_ name: String, _ finish: Finish) -> (color: NSColor, roughness: Float)? {
        let isPearl = finish == .pearl
        func color(_ pearl: Int, _ black: Int) -> NSColor { NSColor(Color(hex: isPearl ? pearl : black)) }
        // Exporters may add a number to a material's name
        return switch name.prefix(while: \.isLetter) {
        case "Shell": (color(0xF4F4F2, 0x2B2E31), isPearl ? 0.22 : 0.38)
        case "ShellInner": (color(0xE6E6E3, 0x202225), 0.45)
        case "Groove": (color(0xDFDFDC, 0x212326), isPearl ? 0.3 : 0.45)
        case "Tip": (color(0xE9E9E6, 0x1D1F21), 0.62)
        default: nil
        }
    }
}

struct StageView: View {
    let scene: StageScene
    let shot: StageScene.Shot
    let finish: Finish
    @State private var isVisible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        StageSurface(scene: scene)
            .opacity(isVisible ? 1 : 0)
            .task {
                await scene.load()
                scene.paint(finish)
                scene.allowsSpin = !reduceMotion
                withAnimation(.easeOut(duration: 0.4)) { isVisible = true }
                await scene.enter(animated: !reduceMotion)
            }
            .onChange(of: shot, initial: true) { scene.show(shot, animated: !reduceMotion) }
            .onChange(of: reduceMotion) { scene.allowsSpin = !reduceMotion }
            .onChange(of: finish) { scene.paint(finish) }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { scene.turn(by: $0.translation) }
                    .onEnded { _ in scene.settle(animated: !reduceMotion) }
            )
            .accessibilityElement()
            .accessibilityLabel("3D view of the earbuds")
    }
}

/// Draws the scene only while something in it moves. RealityView redraws every frame for as long as it exists,
/// even with the window closed, which is too much for an app that stays in the menu bar all day
private struct StageSurface: NSViewRepresentable {
    let scene: StageScene

    func makeNSView(context: Context) -> StageLayerView { StageLayerView(scene: scene) }
    func updateNSView(_ view: StageLayerView, context: Context) {}
}

@MainActor
private final class StageLayerView: NSView {
    private let scene: StageScene
    private let renderer = try? RealityRenderer()
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var stillAt: CFTimeInterval = 0
    private var isDrawing = false

    init(scene: StageScene) {
        self.scene = scene
        super.init(frame: .zero)
        metal.device = MTLCreateSystemDefaultDevice()
        metal.pixelFormat = .bgra8Unorm_srgb
        metal.isOpaque = false
        metal.framebufferOnly = false
        layer = metal
        wantsLayer = true
        renderer?.entities.append(scene.root)
        renderer?.activeCamera = scene.camera
        renderer?.cameraSettings.colorBackground = .color(CGColor(gray: 0, alpha: 0))
        scene.wake = { [weak self] in self?.wake(for: $0) }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        link?.invalidate()
        link = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        link = displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
        resize()
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        resize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resize()
    }

    private func resize() {
        let scale = window?.backingScaleFactor ?? 2
        metal.contentsScale = scale
        metal.drawableSize = CGSize(width: max(bounds.width * scale, 1), height: max(bounds.height * scale, 1))
        wake(for: 0.3)
    }

    @objc private func visibilityChanged() { if window?.occlusionState.contains(.visible) == true { wake(for: 0.3) } }

    private func wake(for seconds: Double) {
        let now = CACurrentMediaTime()
        stillAt = max(stillAt, now + seconds)
        guard let link, link.isPaused || last == 0 else { return }
        last = now
        link.isPaused = false
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = CACurrentMediaTime()
        // A spin nobody can see is not drawn: a covered, minimised or closed window rests until it shows again
        let isSeen = window?.occlusionState.contains(.visible) == true
        if now > stillAt, !(scene.isSpinning && isSeen) { return link.isPaused = true }
        // The slow spin alone needs few frames; a change of pose or a dragging hand gets them all
        let pace: Float = now > stillAt ? 30 : 60
        if link.preferredFrameRateRange.preferred != pace { link.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: pace, preferred: pace) }
        guard !isDrawing, bounds.width > 1, let renderer, let drawable = metal.nextDrawable(),
              let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: drawable.texture)) else { return }
        if renderer.lighting.resource == nil, let environment = scene.environment {
            renderer.lighting.resource = environment
            renderer.lighting.intensityExponent = 0.55
        }
        scene.advance(to: now)
        isDrawing = true
        do {
            try renderer.updateAndRender(deltaTime: min(now - last, 0.1), cameraOutput: output) { [weak self] _ in
                drawable.present()
                DispatchQueue.main.async { self?.isDrawing = false }
            }
            last = now
        } catch { isDrawing = false }
    }
}

private func * (parent: Transform, child: Transform) -> Transform {
    Transform(matrix: parent.matrix * child.matrix)
}
