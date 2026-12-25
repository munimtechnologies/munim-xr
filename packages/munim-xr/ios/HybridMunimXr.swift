import ARKit
import AVFoundation
import CoreLocation
import NitroModules

final class HybridMunimXr: HybridMunimXrSpec {
  var platform: String { "arkit" }

  var sdkVersion: String {
    "ARKit / iOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
  }

  func isSupported() throws -> Bool {
    ARWorldTrackingConfiguration.isSupported
  }

  func checkAvailability(feature: XRFeature) throws -> Promise<XRAvailability> {
    let feature: XRFeature? = feature
    return Promise.resolved(withResult: Self.isAvailable(feature) ? .supported : .unsupported)
  }

  func requestInstall() throws -> Promise<Bool> {
    Promise.resolved(withResult: ARWorldTrackingConfiguration.isSupported)
  }

  func checkGeospatialAvailability(
    latitude: Double,
    longitude: Double
  ) throws -> Promise<XRGeospatialAvailability> {
    guard (-90...90).contains(latitude), (-180...180).contains(longitude) else {
      throw MunimXrError.invalidCoordinate
    }
    let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    guard ARGeoTrackingConfiguration.isSupported else {
      return Promise.resolved(withResult: .unsupported)
    }
    let promise = Promise<XRGeospatialAvailability>()
    ARGeoTrackingConfiguration.checkAvailability(at: coordinate) { available, error in
      if available {
        promise.resolve(withResult: .available)
      } else if let error = error as NSError?, error.domain == NSURLErrorDomain {
        promise.resolve(withResult: .networkError)
      } else {
        promise.resolve(withResult: .unavailable)
      }
    }
    return promise
  }

  private static func isAvailable(_ feature: XRFeature?) -> Bool {
    let world = ARWorldTrackingConfiguration.self
    guard let feature else { return world.isSupported }
    switch feature {
    case .worldTracking, .imageTracking:
      return world.isSupported
    case .depth:
      return world.isSupported && world.supportsFrameSemantics(.sceneDepth)
    case .smoothedDepth:
      return world.isSupported && world.supportsFrameSemantics(.smoothedSceneDepth)
    case .sceneReconstruction:
      return world.isSupported && world.supportsSceneReconstruction(.mesh)
    case .meshClassification:
      return world.isSupported && world.supportsSceneReconstruction(.meshWithClassification)
    case .faceTracking:
      return ARFaceTrackingConfiguration.isSupported
    case .environmentalHdr:
      // ARKit only reports a directional light estimate in face-tracking sessions.
      return ARFaceTrackingConfiguration.isSupported
    case .models:
      return world.isSupported || ARFaceTrackingConfiguration.isSupported
    case .bodyTracking:
      return ARBodyTrackingConfiguration.isSupported
    case .peopleOcclusion:
      return world.isSupported && world.supportsFrameSemantics(.personSegmentationWithDepth)
    case .worldMap, .objectDetection, .coachingOverlay, .collaboration:
      return world.isSupported
    case .objectTracking:
      #if compiler(>=6.4)
      if #available(iOS 27.0, *) { return world.isSupported }
      #endif
      return false
    case .highResolutionCapture:
      if #available(iOS 16.0, *) { return world.isSupported }
      return false
    case .torch:
      guard #available(iOS 16.0, *) else { return false }
      return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)?
        .hasTorch == true
    case .geospatial:
      return ARGeoTrackingConfiguration.isSupported
    case .videoRecording:
      return world.isSupported || ARFaceTrackingConfiguration.isSupported
    case .streetscapeGeometry, .sceneSemantics, .cloudAnchors, .sessionRecording:
      // ARCore-only.
      return false
    @unknown default:
      return false
    }
  }
}
