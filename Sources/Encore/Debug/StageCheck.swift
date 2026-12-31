#if DEBUG
import AppKit
import CoreImage
import RealityKit

/// `--render-stage <file>`: draws moments of the earbuds' spin side by side without a window, so it works on a locked Mac
@MainActor
enum StageCheck {
    static func runIfAsked(finish: Finish) {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--render-stage"), index + 1 < arguments.count else { return }
        let path = arguments[index + 1]
        Task {
            let width = 480, height = 620
            let scene = StageScene()
            await scene.load()
            scene.paint(finish)
            await scene.enter(animated: false)
            scene.show(.pair, animated: false)
            try? await Task.sleep(for: .milliseconds(300))
            guard let device = MTLCreateSystemDefaultDevice(), let renderer = try? RealityRenderer() else { exit(1) }
            renderer.entities.append(scene.root)
            renderer.activeCamera = scene.camera
            renderer.cameraSettings.colorBackground = .color(CGColor(gray: 0.17, alpha: 1))
            renderer.lighting.resource = scene.environment
            renderer.lighting.intensityExponent = 0.55
            let begin = CACurrentMediaTime()
            var sheet = CIImage.empty()
            print("spinning:", scene.isSpinning)
            for (column, second) in [0.0, 2.75, 4.5, 6.25, 8, 9.75, 11.5, 13.25].enumerated() {
                let description = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
                description.usage = [.renderTarget, .shaderRead]
                description.storageMode = .shared
                guard let texture = device.makeTexture(descriptor: description),
                      let output = try? RealityRenderer.CameraOutput(.singleProjection(colorTexture: texture)) else { exit(1) }
                scene.advance(to: begin + second)
                // Twice: the first frames still take the models in
                for _ in 0..<(column == 0 ? 8 : 2) {
                    await withCheckedContinuation { done in
                        do { try renderer.updateAndRender(deltaTime: 0.02, cameraOutput: output) { _ in done.resume() } } catch { done.resume() }
                    }
                    try? await Task.sleep(for: .milliseconds(60))
                }
                if let image = CIImage(mtlTexture: texture) {
                    let upright = image.transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -CGFloat(height)))
                    sheet = upright.transformed(by: CGAffineTransform(translationX: CGFloat(column % 4 * width), y: CGFloat((1 - column / 4) * height))).composited(over: sheet)
                }
            }
            if let image = CIContext().createCGImage(sheet, from: sheet.extent) {
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            exit(0)
        }
    }
}
#endif
