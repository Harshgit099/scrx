import CoreImage
import CoreMedia
import ImageIO
import ReplayKit

/// Places each screen frame on a fixed-size canvas and draws the overlay on top.
/// Frames are handled one at a time to stay within the extension's small memory limit.
final class Compositor {
  private let canvas: CGRect
  private let context = CIContext(options: [.cacheIntermediates: false])
  private let colorSpace = CGColorSpaceCreateDeviceRGB()
  private var pool: CVPixelBufferPool?
  private var overlay: CIImage?

  init(width: Int, height: Int) {
    canvas = CGRect(x: 0, y: 0, width: width, height: height)
    let attributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height,
      kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
    ]
    CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
  }

  func setOverlay(contentsOf url: URL) {
    guard let data = try? Data(contentsOf: url), let image = CIImage(data: data) else { return }
    overlay = image.transformed(
      by: CGAffineTransform(
        scaleX: canvas.width / image.extent.width,
        y: canvas.height / image.extent.height))
  }

  func compose(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
    guard let source = CMSampleBufferGetImageBuffer(sample), let pool else { return nil }

    var image = CIImage(cvPixelBuffer: source)
    if let raw = CMGetAttachment(
      sample, key: RPVideoSampleOrientationKey as CFString, attachmentModeOut: nil) as? NSNumber,
      let orientation = CGImagePropertyOrientation(rawValue: raw.uint32Value)
    {
      image = image.oriented(orientation)
    }

    // Fit the whole screen inside the canvas, with black bars if shapes differ.
    let scale = min(canvas.width / image.extent.width, canvas.height / image.extent.height)
    image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    image = image.transformed(
      by: CGAffineTransform(
        translationX: (canvas.width - image.extent.width) / 2 - image.extent.minX,
        y: (canvas.height - image.extent.height) / 2 - image.extent.minY))

    var result = image.composited(over: CIImage(color: .black).cropped(to: canvas))
    if let overlay { result = overlay.composited(over: result) }

    var output: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
    guard let output else { return nil }
    context.render(result, to: output, bounds: canvas, colorSpace: colorSpace)

    var format: CMVideoFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: nil, imageBuffer: output, formatDescriptionOut: &format)
    guard let format else { return nil }

    var timing = CMSampleTimingInfo()
    CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing)

    var composed: CMSampleBuffer?
    CMSampleBufferCreateReadyWithImageBuffer(
      allocator: nil, imageBuffer: output, formatDescription: format,
      sampleTiming: &timing, sampleBufferOut: &composed)
    return composed
  }
}
