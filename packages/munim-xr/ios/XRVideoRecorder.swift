import ARKit
import AVFoundation
import CoreVideo
import Metal
import QuartzCore
import SceneKit

/// Records what an `ARSCNView` shows (camera feed and virtual content) to an
/// H.264 MP4 file. The scene is drawn a second time by an offscreen
/// `SCNRenderer` straight into the video encoder's pixel buffers, so the view
/// itself is never read back.
///
/// While recording, this is the view's delegate: SceneKit calls it on its
/// render thread after every drawn frame. Everything else runs on `queue`.
final class XRVideoRecorder: NSObject, ARSCNViewDelegate {
  let width: Int
  let height: Int
  private let url: URL
  private let queue = DispatchQueue(label: "com.munimxr.video-recorder", qos: .userInitiated)
  private let renderer: SCNRenderer
  private let commandQueue: MTLCommandQueue
  private let textureCache: CVMetalTextureCache
  private let depthTexture: MTLTexture
  private let writer: AVAssetWriter
  private let input: AVAssetWriterInput
  private let adaptor: AVAssetWriterInputPixelBufferAdaptor

  // Frames are dropped while one is still being drawn.
  private let busyLock = NSLock()
  private var busy = false

  // `queue` only.
  private var firstTime: CFTimeInterval?
  private var lastTime: CFTimeInterval = 0
  private var finished = false

  /// - Parameter size: the view's size in pixels; scaled down to fit 1920 pixels.
  init(device: MTLDevice, scene: SCNScene, size: CGSize, url: URL) throws {
    guard size.width >= 2, size.height >= 2 else {
      throw MunimXrError.videoRecordingFailed("The XR view has no drawable size.")
    }
    let scale = min(1, 1920 / max(size.width, size.height))
    // H.264 needs even dimensions.
    width = max(2, Int(size.width * scale) / 2 * 2)
    height = max(2, Int(size.height * scale) / 2 * 2)
    self.url = url

    renderer = SCNRenderer(device: device, options: nil)
    renderer.scene = scene
    renderer.autoenablesDefaultLighting = false

    let depth = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .depth32Float,
      width: width,
      height: height,
      mipmapped: false
    )
    depth.usage = .renderTarget
    depth.storageMode = .private
    var cache: CVMetalTextureCache?
    CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
    guard let commandQueue = device.makeCommandQueue(), let cache,
          let depthTexture = device.makeTexture(descriptor: depth)
    else {
      throw MunimXrError.videoRecordingFailed("Metal could not be set up.")
    }
    self.commandQueue = commandQueue
    self.depthTexture = depthTexture
    textureCache = cache

    writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: width * height * 6,
        AVVideoExpectedSourceFrameRateKey: 60,
      ],
    ])
    input.expectsMediaDataInRealTime = true
    adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height,
        kCVPixelBufferMetalCompatibilityKey as String: true,
      ]
    )
    guard writer.canAdd(input) else {
      throw MunimXrError.videoRecordingFailed("The video encoder rejected \(width)x\(height).")
    }
    super.init()
    writer.add(input)
    guard writer.startWriting() else {
      throw MunimXrError.videoRecordingFailed(
        writer.error?.localizedDescription ?? "The video file could not be opened."
      )
    }
    writer.startSession(atSourceTime: .zero)
  }

  func renderer(
    _ renderer: any SCNSceneRenderer,
    didRenderScene scene: SCNScene,
    atTime time: TimeInterval
  ) {
    let viewport = renderer.currentViewport
    capture(
      pointOfView: renderer.pointOfView,
      aspect: viewport.height > 0 ? viewport.width / viewport.height : 0,
      time: time
    )
  }

  /// `aspect` is the view's current width / height; when it no longer matches
  /// the video (rotation), the picture is letterboxed.
  private func capture(pointOfView: SCNNode?, aspect: CGFloat, time: CFTimeInterval) {
    busyLock.lock()
    let skip = busy
    busy = true
    busyLock.unlock()
    if skip { return }
    queue.async {
      self.render(pointOfView: pointOfView, aspect: aspect, time: time) {
        self.busyLock.lock()
        self.busy = false
        self.busyLock.unlock()
      }
    }
  }

  private func render(
    pointOfView: SCNNode?,
    aspect: CGFloat,
    time: CFTimeInterval,
    done: @escaping () -> Void
  ) {
    let start = firstTime ?? time
    // The writer needs strictly increasing times.
    guard !finished, writer.status == .writing, input.isReadyForMoreMediaData,
          firstTime == nil || time > lastTime,
          let pool = adaptor.pixelBufferPool
    else { return done() }

    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
    guard let buffer else { return done() }
    var wrapped: CVMetalTexture?
    CVMetalTextureCacheCreateTextureFromImage(
      kCFAllocatorDefault, textureCache, buffer, nil,
      .bgra8Unorm_srgb, width, height, 0, &wrapped
    )
    guard let wrapped, let texture = CVMetalTextureGetTexture(wrapped),
          let commandBuffer = commandQueue.makeCommandBuffer()
    else { return done() }

    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = texture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
    pass.colorAttachments[0].storeAction = .store
    pass.depthAttachment.texture = depthTexture
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.storeAction = .dontCare

    renderer.pointOfView = pointOfView
    renderer.render(
      atTime: time,
      viewport: viewport(aspect: aspect),
      commandBuffer: commandBuffer,
      passDescriptor: pass
    )
    firstTime = start
    lastTime = time
    commandBuffer.addCompletedHandler { _ in
      // `wrapped` must outlive the GPU work.
      withExtendedLifetime(wrapped) {}
      self.queue.async {
        if !self.finished, self.writer.status == .writing {
          self.adaptor.append(
            buffer,
            withPresentationTime: CMTime(seconds: time - start, preferredTimescale: 600)
          )
        }
        done()
      }
    }
    commandBuffer.commit()
  }

  private func viewport(aspect: CGFloat) -> CGRect {
    let full = CGSize(width: width, height: height)
    let videoAspect = full.width / full.height
    guard aspect.isFinite, aspect > 0, abs(aspect - videoAspect) > 0.02 else {
      return CGRect(origin: .zero, size: full)
    }
    let size = aspect > videoAspect
      ? CGSize(width: full.width, height: full.width / aspect)
      : CGSize(width: full.height * aspect, height: full.height)
    return CGRect(
      x: (full.width - size.width) / 2,
      y: (full.height - size.height) / 2,
      width: size.width,
      height: size.height
    )
  }

  /// Ends the recording and returns the finished file.
  func finish() async throws -> XRVideoRecording {
    let duration: Double = try await withCheckedThrowingContinuation { continuation in
      queue.async {
        guard !self.finished else {
          continuation.resume(throwing: MunimXrError.videoRecordingInactive)
          return
        }
        self.finished = true
        guard let start = self.firstTime, self.writer.status == .writing else {
          let reason = self.writer.error?.localizedDescription
            ?? "No frame was drawn while recording."
          self.writer.cancelWriting()
          continuation.resume(throwing: MunimXrError.videoRecordingFailed(reason))
          return
        }
        let duration = self.lastTime - start
        self.input.markAsFinished()
        self.writer.finishWriting {
          if self.writer.status == .completed {
            continuation.resume(returning: duration)
          } else {
            continuation.resume(throwing: MunimXrError.videoRecordingFailed(
              self.writer.error?.localizedDescription ?? "The video file could not be finished."
            ))
          }
        }
      }
    }
    return XRVideoRecording(
      path: url.path,
      width: Double(width),
      height: Double(height),
      durationSeconds: duration
    )
  }

  /// Ends the recording and deletes the file.
  func cancel() {
    queue.async {
      guard !self.finished else { return }
      self.finished = true
      self.writer.cancelWriting()
    }
  }
}
