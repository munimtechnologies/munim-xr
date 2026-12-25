import ARKit
import AVFoundation
import CoreImage
import CoreLocation
import NitroModules
import SceneKit
import simd
import UIKit

// MARK: - Object detection and tracking

struct ObjectSpec: Hashable {
  let name: String
  let uri: String
}

extension HybridXRView {
  static func objectSpecs(_ objects: [XRDetectionObject]?) -> [ObjectSpec] {
    (objects ?? []).map { ObjectSpec(name: $0.name, uri: $0.uri) }
  }

  func missingObjectSpecs() -> [ObjectSpec] {
    let wanted = Set(Self.objectSpecs(detectionObjects) + Self.objectSpecs(trackingObjects))
    return wanted.filter { referenceObjects[$0] == nil }
  }

  func loadedObjects(_ objects: [XRDetectionObject]?) -> Set<ARReferenceObject> {
    Set(Self.objectSpecs(objects).compactMap { referenceObjects[$0] })
  }

  static func loadReferenceObjects(
    _ specs: [ObjectSpec]
  ) async throws -> [ObjectSpec: ARReferenceObject] {
    var objects: [ObjectSpec: ARReferenceObject] = [:]
    for spec in specs {
      let url = try await XRFileLoader.localFileURL(for: spec.uri, kind: "objects")
      do {
        let object = try ARReferenceObject(archiveURL: url)
        object.name = spec.name
        objects[spec] = object
      } catch {
        throw MunimXrError.invalidDetectionObject(spec.name, error.localizedDescription)
      }
    }
    return objects
  }

  func applyTrackingObjects(_ configuration: ARConfiguration) {
    guard trackingObjects?.isEmpty == false else { return }
    #if compiler(>=6.4)
    if #available(iOS 27.0, *) {
      let objects = loadedObjects(trackingObjects)
      (configuration as? ARWorldTrackingConfiguration)?.trackingObjects = objects
      (configuration as? ARGeoTrackingConfiguration)?.trackingObjects = objects
      return
    }
    #endif
    onError?(MunimXrError.requiresIOS("trackingObjects", 27).localizedDescription)
  }

  static func xrObjectAnchor(_ anchor: ARObjectAnchor) -> XRObjectAnchor {
    let object = anchor.referenceObject
    var tracking = true
    var modelPath: String?
    #if compiler(>=6.4)
    if #available(iOS 27.0, *) {
      tracking = anchor.isTracked
      modelPath = object.usdzFile?.path
    }
    #endif
    return XRObjectAnchor(
      id: anchor.identifier.uuidString,
      name: object.name ?? "",
      tracking: tracking,
      pose: xrPose(anchor.transform),
      center: vector(object.center),
      extent: vector(object.extent),
      modelPath: modelPath
    )
  }

  static func signature(_ object: XRObjectAnchor) -> [Float] {
    [object.tracking ? 1 : 0] + poseSignature(object.pose)
  }
}

// MARK: - Coaching overlay

final class XRCoachingDelegate: NSObject, ARCoachingOverlayViewDelegate {
  weak var owner: HybridXRView?

  init(owner: HybridXRView) {
    self.owner = owner
    super.init()
  }

  func coachingOverlayViewWillActivate(_ coachingOverlayView: ARCoachingOverlayView) {
    owner?.onCoachingOverlayChange?(true)
  }

  func coachingOverlayViewDidDeactivate(_ coachingOverlayView: ARCoachingOverlayView) {
    owner?.onCoachingOverlayChange?(false)
  }

  /// "Start Over" during relocalization.
  func coachingOverlayViewDidRequestSessionReset(_ coachingOverlayView: ARCoachingOverlayView) {
    guard let owner else { return }
    do {
      try owner.startSession(resetTracking: true)
    } catch {
      owner.onError?(error.localizedDescription)
    }
  }
}

extension HybridXRView {
  func updateCoachingOverlay() {
    let goal: ARCoachingOverlayView.Goal
    switch coachingOverlay ?? XRCoachingGoal.none {
    case .none:
      let wasActive = coachingView?.isActive == true
      coachingView?.delegate = nil
      coachingView?.removeFromSuperview()
      coachingView = nil
      if wasActive { onCoachingOverlayChange?(false) }
      return
    case .tracking: goal = .tracking
    case .horizontalPlane: goal = .horizontalPlane
    case .verticalPlane: goal = .verticalPlane
    case .anyPlane: goal = .anyPlane
    case .geoTracking: goal = .geoTracking
    }
    let overlay: ARCoachingOverlayView
    if let coachingView {
      overlay = coachingView
    } else {
      overlay = ARCoachingOverlayView(frame: sceneView.bounds)
      overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
      overlay.session = sceneView.session
      overlay.delegate = coachingDelegate
      sceneView.addSubview(overlay)
      coachingView = overlay
    }
    overlay.goal = goal
    overlay.activatesAutomatically = true
  }
}

// MARK: - Tracked raycasts

final class TrackedRaycastEntry {
  var raycast: ARTrackedRaycast?
  var snapshot = HitSnapshot.notFound
}

extension HybridXRView {
  func startTrackedRaycast(normalizedX: Double, normalizedY: Double) throws -> Promise<String> {
    guard normalizedX.isFinite, normalizedY.isFinite,
          (0...1).contains(normalizedX), (0...1).contains(normalizedY)
    else {
      throw MunimXrError.invalidNormalizedPoint
    }
    return Promise.async {
      try await MainActor.run { () throws -> String in
        guard self.running, self.sceneView.session.currentFrame != nil else {
          throw MunimXrError.frameNotYetAvailable
        }
        let point = CGPoint(
          x: self.sceneView.bounds.width * normalizedX,
          y: self.sceneView.bounds.height * normalizedY
        )
        let id = "raycast-\(UUID().uuidString)"
        let entry = TrackedRaycastEntry()
        guard let query = self.sceneView.raycastQuery(
          from: point,
          allowing: .estimatedPlane,
          alignment: .any
        ) else {
          throw MunimXrError.frameNotYetAvailable
        }
        // Registered first: ARKit may deliver a result right away.
        self.trackedRaycasts[id] = entry
        entry.raycast = self.sceneView.session.trackedRaycast(query) { [weak self] results in
          self?.deliverTrackedRaycast(id, results)
        }
        guard entry.raycast != nil else {
          // ARKit refuses while it cannot track, such as in the dark.
          self.trackedRaycasts[id] = nil
          throw MunimXrError.trackedRaycastFailed
        }
        return id
      }
    }
  }

  func stopTrackedRaycast(raycastId: String) throws {
    DispatchQueue.main.async {
      self.trackedRaycasts.removeValue(forKey: raycastId)?.raycast?.stopTracking()
    }
  }

  func stopAllTrackedRaycasts() {
    for entry in trackedRaycasts.values { entry.raycast?.stopTracking() }
    trackedRaycasts.removeAll()
  }

  private func deliverTrackedRaycast(_ id: String, _ results: [ARRaycastResult]) {
    guard let entry = trackedRaycasts[id], let callback = onTrackedRaycastUpdate else { return }
    let hits = Self.xrHits(results, frame: sceneView.session.currentFrame)
    let snapshot = HitSnapshot(hits.first)
    guard snapshot.differs(from: entry.snapshot) else { return }
    entry.snapshot = snapshot
    callback(id, hits)
  }
}

// MARK: - High-resolution capture and torch

extension HybridXRView {
  func applyVideoFormat(_ configuration: ARConfiguration) {
    guard highResolutionCapture == true else { return }
    if #available(iOS 16.0, *),
       let format = type(of: configuration)
         .recommendedVideoFormatForHighResolutionFrameCapturing {
      configuration.videoFormat = format
    } else {
      onError?(MunimXrError.highResolutionFormatUnavailable.localizedDescription)
    }
  }

  func captureHighResolutionFrame() throws -> Promise<XRCapturedFrame> {
    guard #available(iOS 16.0, *) else {
      throw MunimXrError.requiresIOS("captureHighResolutionFrame()", 16)
    }
    return Promise.async {
      let frame: ARFrame = try await withCheckedThrowingContinuation { continuation in
        DispatchQueue.main.async {
          guard self.running else {
            continuation.resume(throwing: MunimXrError.notRunning)
            return
          }
          self.sceneView.session.captureHighResolutionFrame { frame, error in
            if let frame {
              continuation.resume(returning: frame)
            } else {
              continuation.resume(throwing: MunimXrError.captureFailed(
                error?.localizedDescription ?? "ARKit returned no frame."
              ))
            }
          }
        }
      }
      let image = CIImage(cvPixelBuffer: frame.capturedImage)
      let quality = CIImageRepresentationOption(
        rawValue: kCGImageDestinationLossyCompressionQuality as String
      )
      guard let jpeg = CIContext().jpegRepresentation(
        of: image,
        colorSpace: image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!,
        options: [quality: 0.95]
      ) else {
        throw MunimXrError.captureFailed("The image could not be encoded as JPEG.")
      }
      let url = try XROutputFiles.nextURL(kind: "captures", fileExtension: "jpg", keep: 10)
      try jpeg.write(to: url, options: .atomic)
      return XRCapturedFrame(
        path: url.path,
        timestamp: frame.timestamp,
        width: Double(CVPixelBufferGetWidth(frame.capturedImage)),
        height: Double(CVPixelBufferGetHeight(frame.capturedImage)),
        pose: Self.xrPose(frame.camera.transform),
        intrinsics: Self.xrIntrinsics(frame.camera)
      )
    }
  }

  /// Main thread, on the first frame after a session run or a `torch` change:
  /// the capture device is only configurable while the session runs.
  func applyTorch() {
    torchDirty = false
    let wanted = torch == true
    guard #available(iOS 16.0, *) else {
      if wanted { onError?(MunimXrError.requiresIOS("torch", 16).localizedDescription) }
      return
    }
    guard let configuration = sceneView.session.configuration,
          let device = type(of: configuration).configurableCaptureDeviceForPrimaryCamera,
          device.hasTorch, device.isTorchModeSupported(.on)
    else {
      if wanted { onError?(MunimXrError.torchUnavailable.localizedDescription) }
      return
    }
    do {
      try device.lockForConfiguration()
      device.torchMode = wanted ? .on : .off
      device.unlockForConfiguration()
    } catch {
      onError?(error.localizedDescription)
    }
  }
}

// MARK: - Mesh geometry and point cloud

extension HybridXRView {
  func getMeshGeometry(id: String) throws -> Promise<XRMeshGeometry> {
    Promise.async {
      let anchor = await MainActor.run {
        self.sceneView.session.currentFrame?.anchors.first { $0.identifier.uuidString == id }
      }
      let pose = anchor.map { Self.xrPose($0.transform) }
      switch anchor {
      case let mesh as ARMeshAnchor:
        return Self.xrMeshGeometry(id: id, pose: pose!, mesh.geometry)
      case let plane as ARPlaneAnchor:
        return Self.xrMeshGeometry(
          id: id,
          pose: pose!,
          vertices: plane.geometry.vertices,
          triangleIndices: plane.geometry.triangleIndices
        )
      case let face as ARFaceAnchor:
        return Self.xrMeshGeometry(
          id: id,
          pose: pose!,
          vertices: face.geometry.vertices,
          triangleIndices: face.geometry.triangleIndices,
          textureCoordinates: face.geometry.textureCoordinates
        )
      default:
        throw MunimXrError.meshNotFound(id)
      }
    }
  }

  private static func xrMeshGeometry(
    id: String,
    pose: XRPose,
    _ geometry: ARMeshGeometry
  ) -> XRMeshGeometry {
    let vertices = geometry.vertices
    let faces = geometry.faces
    let indexCount = faces.count * faces.indexCountPerPrimitive
    let indices = ArrayBuffer.allocate(size: indexCount * MemoryLayout<UInt32>.size)
    if faces.bytesPerIndex == MemoryLayout<UInt32>.size {
      memcpy(indices.data, faces.buffer.contents(), indices.size)
    } else {
      let source = faces.buffer.contents().assumingMemoryBound(to: UInt16.self)
      indices.data.withMemoryRebound(to: UInt32.self, capacity: indexCount) { target in
        for index in 0..<indexCount { target[index] = UInt32(source[index]) }
      }
    }
    return XRMeshGeometry(
      id: id,
      pose: pose,
      vertexCount: Double(vertices.count),
      vertices: copyRows(
        from: vertices.buffer.contents().advanced(by: vertices.offset),
        sourceStride: vertices.stride,
        rowBytes: MemoryLayout<Float>.size * 3,
        height: vertices.count
      ),
      faceCount: Double(faces.count),
      indices: indices,
      textureCoordinates: nil
    )
  }

  private static func xrMeshGeometry(
    id: String,
    pose: XRPose,
    vertices: [SIMD3<Float>],
    triangleIndices: [Int16],
    textureCoordinates: [SIMD2<Float>]? = nil
  ) -> XRMeshGeometry {
    let indices = ArrayBuffer.allocate(size: triangleIndices.count * MemoryLayout<UInt32>.size)
    indices.data.withMemoryRebound(to: UInt32.self, capacity: triangleIndices.count) { target in
      for (index, value) in triangleIndices.enumerated() {
        target[index] = UInt32(UInt16(bitPattern: value))
      }
    }
    var coordinates: ArrayBuffer?
    if let textureCoordinates {
      let buffer = ArrayBuffer.allocate(size: textureCoordinates.count * MemoryLayout<Float>.size * 2)
      textureCoordinates.withUnsafeBytes { source in
        if let base = source.baseAddress { memcpy(buffer.data, base, buffer.size) }
      }
      coordinates = buffer
    }
    return XRMeshGeometry(
      id: id,
      pose: pose,
      vertexCount: Double(vertices.count),
      vertices: packed(vertices),
      faceCount: Double(triangleIndices.count / 3),
      indices: indices,
      textureCoordinates: coordinates
    )
  }

  /// `SIMD3<Float>` occupies 16 bytes; JavaScript gets 12 (`x, y, z`).
  private static func packed(_ points: [SIMD3<Float>]) -> ArrayBuffer {
    let buffer = ArrayBuffer.allocate(size: points.count * MemoryLayout<Float>.size * 3)
    buffer.data.withMemoryRebound(to: Float.self, capacity: points.count * 3) { target in
      for (index, point) in points.enumerated() {
        target[index * 3] = point.x
        target[index * 3 + 1] = point.y
        target[index * 3 + 2] = point.z
      }
    }
    return buffer
  }

  func getPointCloud() throws -> Promise<XRPointCloud> {
    Promise.async {
      let (points, timestamp) = try await MainActor.run { () throws -> ([SIMD3<Float>], Double) in
        guard let frame = self.sceneView.session.currentFrame else {
          throw MunimXrError.frameNotYetAvailable
        }
        return (frame.rawFeaturePoints?.points ?? [], frame.timestamp)
      }
      return XRPointCloud(
        timestamp: timestamp,
        count: Double(points.count),
        points: Self.packed(points),
        confidence: nil
      )
    }
  }
}

// MARK: - Geo tracking

extension HybridXRView {
  var wantsGeoSession: Bool {
    geospatial == true && (mode ?? .world) == .world && ARGeoTrackingConfiguration.isSupported
  }

  func deliverGeospatialStatus(_ status: ARGeoTrackingStatus?) {
    guard let status else { return }
    let current = XRGeospatialStatus(
      state: Self.geospatialState(status.state),
      accuracy: Self.geospatialAccuracy(status.accuracy),
      reason: Self.geospatialReason(status.stateReason)
    )
    if let last = lastGeospatialStatus, last.state == current.state,
       last.accuracy == current.accuracy, last.reason == current.reason {
      return
    }
    lastGeospatialStatus = current
    onGeospatialStatusChange?(current)
  }

  func getGeospatialPose() throws -> Promise<XRGeospatialPose> {
    Promise.async {
      let (camera, accuracy) = try await MainActor.run {
        () throws -> (simd_float4x4, XRGeospatialAccuracy) in
        guard self.running, self.geoSessionActive,
              let frame = self.sceneView.session.currentFrame,
              let status = frame.geoTrackingStatus, status.state == .localized
        else {
          throw MunimXrError.geospatialNotLocalized
        }
        return (frame.camera.transform, Self.geospatialAccuracy(status.accuracy))
      }
      let position = SIMD3(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
      let here = try await self.geoLocation(position)
      // ARKit reports no heading. Locating a second point 20 m along the
      // world's -Z axis tells how the world axes are turned against north.
      let reference = try await self.geoLocation(position + SIMD3(0, 0, -20))
      let latitude = here.coordinate.latitude * .pi / 180
      let east = (reference.coordinate.longitude - here.coordinate.longitude) * cos(latitude)
      let south = here.coordinate.latitude - reference.coordinate.latitude
      // The rotation about Y that takes -Z to that direction.
      let turn = simd_quatd(angle: atan2(-east, -south), axis: SIMD3(0, 1, 0))
      let local = simd_quatf(camera).vector
      let orientation = turn * simd_quatd(vector: SIMD4<Double>(local))
      let forward = orientation.act(SIMD3(0, 0, -1))
      let heading = atan2(forward.x, -forward.z) * 180 / .pi
      return XRGeospatialPose(
        latitude: here.coordinate.latitude,
        longitude: here.coordinate.longitude,
        altitude: here.altitude,
        heading: heading < 0 ? heading + 360 : heading,
        orientation: XRQuaternion(
          x: orientation.vector.x,
          y: orientation.vector.y,
          z: orientation.vector.z,
          w: orientation.vector.w
        ),
        accuracy: accuracy,
        horizontalAccuracy: nil,
        verticalAccuracy: nil,
        headingAccuracy: nil
      )
    }
  }

  private func geoLocation(
    _ point: SIMD3<Float>
  ) async throws -> (coordinate: CLLocationCoordinate2D, altitude: Double) {
    try await withCheckedThrowingContinuation { continuation in
      DispatchQueue.main.async {
        self.sceneView.session.getGeoLocation(forPoint: point) { coordinate, altitude, error in
          if let error {
            continuation.resume(throwing: error)
          } else {
            continuation.resume(returning: (coordinate, altitude))
          }
        }
      }
    }
  }

  func createGeospatialAnchor(options: XRGeospatialAnchorOptions) throws -> Promise<XRAnchor> {
    guard (-90...90).contains(options.latitude), (-180...180).contains(options.longitude),
          options.altitude?.isFinite ?? true
    else {
      throw MunimXrError.invalidCoordinate
    }
    let coordinate = CLLocationCoordinate2D(
      latitude: options.latitude,
      longitude: options.longitude
    )
    guard options.orientation == nil else {
      throw MunimXrError.geospatialAnchorUnsupported(
        "ARKit geo anchors have a fixed orientation (x east, z south); rotate the attached model instead."
      )
    }
    let altitude: Double?
    switch options.altitudeMode ?? (options.altitude == nil ? .terrain : .absolute) {
    case .absolute:
      guard let value = options.altitude else {
        throw MunimXrError.geospatialAnchorUnsupported("An absolute anchor needs an altitude.")
      }
      altitude = value
    case .terrain:
      guard (options.altitude ?? 0) == 0 else {
        throw MunimXrError.geospatialAnchorUnsupported(
          "ARKit terrain anchors sit on the ground; raise the attached model instead."
        )
      }
      altitude = nil
    case .rooftop:
      throw MunimXrError.geospatialAnchorUnsupported("Rooftop anchors need ARCore and are Android-only.")
    }
    return Promise.async {
      try await MainActor.run { () throws -> XRAnchor in
        guard self.running, self.geoSessionActive else {
          throw MunimXrError.geospatialNotLocalized
        }
        let anchor = ARGeoAnchor(coordinate: coordinate, altitude: altitude)
        self.stateLock.synchronized {
          self.userAnchors[anchor.identifier.uuidString] = anchor
        }
        self.sceneView.session.add(anchor: anchor)
        return self.xrAnchor(anchor)
      }
    }
  }

  private static func geospatialState(_ state: ARGeoTrackingStatus.State) -> XRGeospatialState {
    switch state {
    case .notAvailable: return .notAvailable
    case .initializing: return .initializing
    case .localizing: return .localizing
    case .localized: return .localized
    @unknown default: return .notAvailable
    }
  }

  private static func geospatialAccuracy(
    _ accuracy: ARGeoTrackingStatus.Accuracy
  ) -> XRGeospatialAccuracy {
    switch accuracy {
    case .undetermined: return .undetermined
    case .low: return .low
    case .medium: return .medium
    case .high: return .high
    @unknown default: return .undetermined
    }
  }

  private static func geospatialReason(
    _ reason: ARGeoTrackingStatus.StateReason
  ) -> XRGeospatialReason {
    switch reason {
    case .none: return XRGeospatialReason.none
    case .notAvailableAtLocation: return .locationNotSupported
    case .needLocationPermissions: return .locationPermissionNeeded
    case .worldTrackingUnstable: return .worldTrackingUnstable
    case .waitingForLocation: return .waitingForLocation
    case .waitingForAvailabilityCheck: return .waitingForAvailabilityCheck
    case .geoDataNotLoaded: return .geoDataNotLoaded
    case .devicePointedTooLow: return .devicePointedTooLow
    case .visualLocalizationFailed: return .visualLocalizationFailed
    @unknown default: return .internalError
    }
  }
}

// MARK: - Collaborative sessions

extension HybridXRView {
  func xrAnchor(_ anchor: ARAnchor) -> XRAnchor {
    XRAnchor(
      id: anchor.identifier.uuidString,
      tracking: Self.isTracked(anchor, cameraTrackingNormal: lastTrackingState == .normal),
      pose: Self.xrPose(anchor.transform)
    )
  }

  static func signature(_ anchor: XRAnchor) -> [Float] {
    [anchor.tracking ? 1 : 0] + poseSignature(anchor.pose)
  }

  /// Anchors other participants created arrive like ARKit's own; list them in
  /// `getAnchors()` so models can be attached.
  func addRemoteAnchorIfNeeded(_ anchor: ARAnchor, session: ARSession) {
    guard collaboration == true, type(of: anchor) == ARAnchor.self,
          let origin = anchor.sessionIdentifier, origin != session.identifier
    else { return }
    let id = anchor.identifier.uuidString
    let added = stateLock.synchronized { () -> Bool in
      guard userAnchors[id] == nil else { return false }
      userAnchors[id] = anchor
      return true
    }
    if added { onRemoteAnchorAdded?(xrAnchor(anchor)) }
  }

  func deliverCollaborationData(_ data: ARSession.CollaborationData) {
    guard let callback = onCollaborationData else { return }
    collaborationQueue.async {
      do {
        let archived = try NSKeyedArchiver.archivedData(
          withRootObject: data,
          requiringSecureCoding: true
        )
        callback(try ArrayBuffer.copy(data: archived), data.priority == .critical)
      } catch {
        self.onError?(error.localizedDescription)
      }
    }
  }

  func updateCollaborationData(data: ArrayBuffer) throws {
    // The JavaScript buffer is only valid during this call.
    let bytes = data.toData(copyIfNeeded: true)
    collaborationQueue.async {
      let decoded = try? NSKeyedUnarchiver.unarchivedObject(
        ofClass: ARSession.CollaborationData.self,
        from: bytes
      )
      DispatchQueue.main.async {
        guard let decoded else {
          self.onError?(MunimXrError.collaborationDataInvalid.localizedDescription)
          return
        }
        guard self.running, self.collaboration == true,
              self.sceneView.session.configuration is ARWorldTrackingConfiguration
        else {
          self.onError?(MunimXrError.collaborationDisabled.localizedDescription)
          return
        }
        self.sceneView.session.update(with: decoded)
      }
    }
  }
}

// MARK: - Video recording

extension HybridXRView {
  func startVideoRecording() throws -> Promise<Void> {
    Promise.async {
      try await MainActor.run {
        guard self.running else { throw MunimXrError.notRunning }
        guard self.videoRecorder == nil else { throw MunimXrError.videoRecordingActive }
        guard let device = self.sceneView.device else {
          throw MunimXrError.videoRecordingFailed("The XR view has no Metal device.")
        }
        let scale = self.sceneView.contentScaleFactor
        let recorder = try XRVideoRecorder(
          device: device,
          scene: self.sceneView.scene,
          size: CGSize(
            width: self.sceneView.bounds.width * scale,
            height: self.sceneView.bounds.height * scale
          ),
          url: XROutputFiles.nextURL(kind: "videos", fileExtension: "mp4", keep: 5)
        )
        self.videoRecorder = recorder
        self.sceneView.delegate = recorder
      }
    }
  }

  func stopVideoRecording() throws -> Promise<XRVideoRecording> {
    Promise.async {
      let recorder = try await MainActor.run { () throws -> XRVideoRecorder in
        guard let recorder = self.videoRecorder else {
          throw MunimXrError.videoRecordingInactive
        }
        self.videoRecorder = nil
        self.sceneView.delegate = nil
        return recorder
      }
      return try await recorder.finish()
    }
  }
}

// MARK: - ARCore-only features

extension HybridXRView {
  func reportAndroidOnlyProps() {
    let props = [
      ("streetscapeGeometry", streetscapeGeometry),
      ("sceneSemantics", sceneSemantics),
      ("cloudAnchors", cloudAnchors),
    ]
    for (name, value) in props where value == true && !reportedAndroidOnlyProps.contains(name) {
      reportedAndroidOnlyProps.insert(name)
      onError?(MunimXrError.androidOnly(name).localizedDescription)
    }
  }

  private static func androidOnly<T>(_ what: String) -> Promise<T> {
    Promise.rejected(withError: MunimXrError.androidOnly(what))
  }

  func getSemanticImage() throws -> Promise<XRSemanticImage> {
    Self.androidOnly("getSemanticImage()")
  }

  func getCloudAnchorQuality(pose: XRPose) throws -> Promise<XRCloudAnchorQuality> {
    Self.androidOnly("Cloud Anchors")
  }

  func hostCloudAnchor(anchorId: String, ttlDays: Double) throws -> Promise<String> {
    Self.androidOnly("Cloud Anchors")
  }

  func resolveCloudAnchor(cloudAnchorId: String) throws -> Promise<XRAnchor> {
    Self.androidOnly("Cloud Anchors")
  }

  func startSessionRecording() throws -> Promise<Void> {
    Self.androidOnly("Session recording")
  }

  func stopSessionRecording() throws -> Promise<String> {
    Self.androidOnly("Session recording")
  }

  func startSessionPlayback(path: String) throws -> Promise<Void> {
    Self.androidOnly("Session playback")
  }

  func stopSessionPlayback() throws -> Promise<Void> {
    Self.androidOnly("Session playback")
  }
}
