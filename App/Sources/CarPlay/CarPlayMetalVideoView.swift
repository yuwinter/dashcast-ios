import CoreImage
import CoreVideo
import DashCastCore
import Metal
import MetalKit
import UIKit

/// 专为 CarPlay / CarLife 转 CarPlay 盒子设计的防黑屏 Metal 零拷贝渲染视图。
/// 通过 MTKView + CIContext(mtlDevice:) 将 CVPixelBuffer 或 CGImage 渲染至标准 Metal Drawable，
/// 彻底规避 CarPlay 跨进程合成器对受保护 AVPlayerLayer / AVSampleBufferDisplayLayer 的涂黑问题。
@MainActor
public final class CarPlayMetalVideoView: UIView, MTKViewDelegate {
    private let mtkView: MTKView
    private let commandQueue: MTLCommandQueue?
    private let ciContext: CIContext?
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private var currentCIImage: CIImage?
    private var currentRotationDegrees: Int = 0
    public var aspectMode: VideoAspectMode = .aspectFit {
        didSet {
            requestRedraw()
        }
    }

    public override init(frame: CGRect) {
        let device = MTLCreateSystemDefaultDevice()
        self.mtkView = MTKView(frame: frame, device: device)
        self.commandQueue = device?.makeCommandQueue()
        if let device {
            self.ciContext = CIContext(mtlDevice: device, options: [
                .workingColorSpace: NSNull(),
                .cacheIntermediates: false
            ])
        } else {
            self.ciContext = nil
        }

        super.init(frame: frame)
        backgroundColor = .black

        mtkView.backgroundColor = .black
        mtkView.framebufferOnly = false
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = true
        mtkView.autoResizeDrawable = true
        mtkView.contentMode = .scaleToFill
        mtkView.delegate = self
        mtkView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(mtkView)
        NSLayoutConstraint.activate([
            mtkView.leadingAnchor.constraint(equalTo: leadingAnchor),
            mtkView.trailingAnchor.constraint(equalTo: trailingAnchor),
            mtkView.topAnchor.constraint(equalTo: topAnchor),
            mtkView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if currentCIImage != nil {
            requestRedraw()
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, currentCIImage != nil {
            requestRedraw()
        }
    }

    /// 渲染来自 AVPlayerItemVideoOutput 或 VTDecompressionSession 的 CVPixelBuffer
    public func render(pixelBuffer: CVPixelBuffer, rotationDegrees: Int = 0) {
        currentCIImage = CIImage(cvPixelBuffer: pixelBuffer)
        currentRotationDegrees = rotationDegrees
        requestRedraw()
    }

    /// 渲染来自 WKWebView 帧捕模式的 CGImage / UIImage
    public func render(cgImage: CGImage, rotationDegrees: Int = 0) {
        currentCIImage = CIImage(cgImage: cgImage)
        currentRotationDegrees = rotationDegrees
        requestRedraw()
    }

    public func clear() {
        currentCIImage = nil
        currentRotationDegrees = 0
        requestRedraw()
    }

    /// 主动调用 mtkView.draw()，避免手机切后台运行镜像时 UIKit setNeedsDisplay 被系统降频节流
    private func requestRedraw() {
        guard window != nil, !isHidden, bounds.width > 1, bounds.height > 1 else { return }
        mtkView.draw()
    }

    // MARK: - MTKViewDelegate

    nonisolated public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        Task { @MainActor [weak self] in
            self?.requestRedraw()
        }
    }

    nonisolated public func draw(in view: MTKView) {
        MainActor.assumeIsolated {
            drawFrame(in: view)
        }
    }

    private func drawFrame(in view: MTKView) {
        guard let commandQueue,
              let ciContext,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        let drawableWidth = CGFloat(drawable.texture.width)
        let drawableHeight = CGFloat(drawable.texture.height)
        guard drawableWidth > 0, drawableHeight > 0 else { return }

        let targetBounds = CGRect(x: 0, y: 0, width: drawableWidth, height: drawableHeight)

        // 先用纯黑清屏，避免切换比例或旋转时残留边缘帧
        var outputImage = CIImage(color: CIColor.black).cropped(to: targetBounds)

        if var source = currentCIImage {
            source = applyRotation(to: source, degrees: currentRotationDegrees)
            let srcExtent = source.extent
            if srcExtent.width > 0 && srcExtent.height > 0 {
                // 归零原点
                let normalized = source.transformed(
                    by: CGAffineTransform(translationX: -srcExtent.origin.x, y: -srcExtent.origin.y)
                )

                let scaleX = drawableWidth / srcExtent.width
                let scaleY = drawableHeight / srcExtent.height
                let scale: CGFloat
                switch aspectMode {
                case .aspectFit:
                    scale = min(scaleX, scaleY)
                case .aspectFill:
                    scale = max(scaleX, scaleY)
                }

                let scaledWidth = srcExtent.width * scale
                let scaledHeight = srcExtent.height * scale
                let offsetX = (drawableWidth - scaledWidth) / 2.0
                let offsetY = (drawableHeight - scaledHeight) / 2.0

                let transform = CGAffineTransform(scaleX: scale, y: scale)
                    .concatenating(CGAffineTransform(translationX: offsetX, y: offsetY))

                let fitted = normalized.transformed(by: transform).cropped(to: targetBounds)
                outputImage = fitted.composited(over: outputImage)
            }
        }

        ciContext.render(
            outputImage,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: targetBounds,
            colorSpace: colorSpace
        )
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func applyRotation(to image: CIImage, degrees: Int) -> CIImage {
        let normalized = ((degrees % 360) + 360) % 360
        switch normalized {
        case 90:
            return image.oriented(.right)
        case 180:
            return image.oriented(.down)
        case 270:
            return image.oriented(.left)
        default:
            return image
        }
    }
}
