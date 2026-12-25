# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Geospatial on both platforms: the `geospatial` prop, `getGeospatialPose()`, `createGeospatialAnchor()`, `onGeospatialStatusChange` and `checkGeospatialAvailability()`, over ARCore Geospatial (absolute, terrain and rooftop anchors) and ARKit geo tracking (absolute and terrain anchors).
- Android: Cloud Anchors (`cloudAnchors`, `getCloudAnchorQuality`, `hostCloudAnchor`, `resolveCloudAnchor`), Streetscape Geometry (`streetscapeGeometry` and its events), Scene Semantics (`sceneSemantics`, `getSemanticImage`), and ARCore dataset recording and playback (`startSessionRecording`, `stopSessionRecording`, `startSessionPlayback`, `stopSessionPlayback`, `onSessionPlaybackFinished`).
- Config plugin options `geospatial`, `locationPermission`, `arcoreApiKey` and `arcoreKeylessAuth`. The Google Play services they need are linked only when they are set.
- iOS: `detectionObjects`, `trackingObjects` (iOS 27) and the object anchor events; `coachingOverlay` with `onCoachingOverlayChange`; collaborative sessions (`collaboration`, `onCollaborationData`, `updateCollaborationData`, participant events, `onRemoteAnchorAdded`); `maximumTrackedImages`.
- `startVideoRecording()` and `stopVideoRecording()` record the camera feed and models to an MP4 file on both platforms.
- `captureHighResolutionFrame()` and the `highResolutionCapture` prop: ARKit still photos (iOS 16) and ARCore's largest CPU image, as JPEG with pose and intrinsics.
- `startTrackedRaycast()`, `stopTrackedRaycast()` and `onTrackedRaycastUpdate` on both platforms.
- `getMeshGeometry()` for planes, faces, LiDAR meshes and streetscape geometry, and `getPointCloud()`.
- `torch`, `autoFocus` and `estimateImageScale` props, and `XRImageAnchor.trackingMethod`.
- Faces: all 52 ARKit blend shapes (previously 10), eye poses and look-at point on iOS; nose tip and forehead poses on Android.
- `checkAvailability` reports the new features.

### Changed

- ARCore 1.58.0 (bug fixes only; it adds no API). React Native 0.88.2 and Expo SDK 58.1.5 in the example and development dependencies.
- Android: the view prefers an EGL config that video encoders accept, and falls back to the previous one.

## [0.6.0] - 2026-11-16

### Added

- `XRView.getCamera(zNear, zFar)` (iOS and Android): the camera pose, view and projection matrices, intrinsics, the tracking state reason and the world mapping status.
- `XRView.getCameraImage()` (iOS and Android): the current camera image as YUV 4:2:0 (NV12) `ArrayBuffer`s with its intrinsics.
- `continuousHitTest` and `onHitTestResult` (iOS and Android): a native hit test for reticles, rate-limited and reported only when the result changes.
- Android: `addModel`, `setModelTransform` and `removeModel`, drawing OBJ models with OpenGL ES, and the `instantPlacement` prop (ARCore Instant Placement as the hit-test fallback).
- iOS: `mode="body"` with `onBodyAdded`, `onBodyUpdated` and `onBodyRemoved` (91 joints); `saveWorldMap` and `loadWorldMap`, which restore anchors with their ids; `peopleOcclusion`.
- `checkAvailability` reports `body-tracking`, `people-occlusion` and `world-map`.

### Changed

- React Native 0.88.1, React 19.3.1, Nitro Modules / nitrogen 0.37.2, Expo SDK 58.0.25 in the example, ARCore 1.57.0 and `targetSdk` 37. `react-native-nitro-modules` >= 0.37.2 is now required (the generated views call `RawPropsCompat::initializeDynamicProps`).
- Nitro 0.37.2 contains the margelo/nitro#1656 fix, so `scripts/patch-nitro-viewprops.js` and the example's exclusive-props flag plugin are gone.

### Performance

- Android: the camera texture is bound once per session, UVs are recomputed only when the display geometry changes, shader locations are cached, camera and anchor poses are converted only when read, the light mode is cached instead of calling `Session.getConfig()` every frame, and camera planes are copied in bulk (1.8-4.7x faster in a JVM micro-benchmark).
- iOS: the mesh classification histogram uses a fixed array, unpadded image planes are copied with one `memcpy`, and the body skeleton is converted only when an update is due.

### Fixed

- Setting an optional `XRView` prop to `null`, which React does when a prop is removed between renders (for example `continuousHitTest={enabled ? config : undefined}` turning off), crashed the app on both platforms: Nitro 0.37's converter only accepts `undefined`. Every optional prop, callbacks included, now treats `null` as unset (`scripts/patch-nitro-nullable-props.js`).
- Android: detection images and models given as bare resource names (what `require()` assets become in Release builds) are found.
- Expo config plugin: repeated prebuilds declare `android.permission.CAMERA` once instead of adding it again each time.

## [0.5.0] - 2026-10-16

### Changed

- React Native 0.88 and Nitro Modules 0.37.1: bindings regenerated with nitrogen 0.37.1, and `react-native-nitro-modules` >= 0.37.1 is now required (its view bindings use Nitro 0.37's `ReactProp`). Apps on React Native 0.83 or older with static CocoaPods cannot build Nitro 0.37 for iOS (margelo/nitro#1573) and should stay on 0.4.x.
- `scripts/patch-nitro-viewprops.js` follows nitrogen 0.37.1's generated props constructor; the margelo/nitro#1656 workaround still applies because the upstream fix (margelo/nitro#1661) is unreleased.
- Example app: Expo SDK 58 (drops the `enableSceneSupport` workaround, which SDK 58 applies itself) and writes the self-test report with `File.writeSync()` now that SDK 58's `File.write()` is asynchronous.

Self-test, Release builds: iPad Air M3 (iPadOS 27.0.1) 14 pass / 0 fail / 3 skip; Galaxy A14 (Android 15, ARCore 1.56) 13 / 0 / 3, with the XRView's `testID` and accessibility label reaching the Android view tree.

## [0.4.0] - 2026-10-03

### Added

- `XRDepthFrame.depthMeters`: depth as row-major float32 metres on both platforms. Android reads it from ARCore 1.56's `Frame.acquireDepthImageMeters()` (undefined if the installed Google Play Services for AR cannot provide it); on iOS it is the same memory as `depth`. `depth` keeps its platform format (`uint16-millimeters` on Android), so existing code is unaffected.
- iOS 27: `environmentTexturing` now also applies to `mode="face"` sessions through `ARFaceTrackingConfiguration.isEnvironmentTexturingEnabled` (automatic texturing; `manual` behaves like `automatic`). On earlier iOS versions face sessions report through `onError` that it is unavailable and continue. Guarded with `#if compiler(>=6.4)` + `#available(iOS 27, *)`, so Xcode 16/26 builds are unaffected.
- The example app has an unattended device self-test (`munimxrexample://selftest` or the Self-test button) that writes `Documents/munim-xr-selftest.json` and logs `MUNIM_XR_CHECK` lines.

### Changed

- Android library defaults (used only when the app does not set them): `compileSdkVersion` 37, `targetSdkVersion` 36, Kotlin 2.2.0, NDK 27.1.12297006 (matching React Native 0.87).
- Android: the camera view follows rotation and resizing explicitly (configuration, size and re-attach changes all refresh ARCore's display geometry). Apps targeting SDK 36+ cannot lock orientation or resizability on large screens, so a portrait-only app's `XRView` can still rotate there.
- Example app: Expo 57.0.26 (keeps `enableSceneSupport`), sets its own `compileSdkVersion` 37 / `targetSdkVersion` 36 / Kotlin 2.2.0 so ARCore 1.56's manifest (`targetSdkVersion` 37) cannot change what is tested, and enables React Native's `enableExclusivePropsUpdateAndroid` flag to exercise React Native 0.87's props path.
- CI restored: package checks (codegen is committed, lint, typecheck, build, example typecheck, Expo config, pack), an Android Release build, and an iOS simulator build on Xcode 26.

### Fixed

- Android on React Native 0.87, and 0.84–0.86 with `enableExclusivePropsUpdateAndroid`: `XRView` received no base view props (`opacity`, `backgroundColor`, `transform`, `testID`, accessibility), because React Native no longer fills a Nitro Hybrid View's raw props (margelo/nitro#1656). `scripts/patch-nitro-viewprops.js` now runs after `nitrogen` and calls `initializeDynamicProps` from the generated props constructor exactly when React Native skips it, mirroring the unreleased upstream fix margelo/nitro#1661. The script fails if the generated code drifts.
- iOS with Xcode 26: the generated Swift did not compile ("value of type 'std.vector<CDouble>' has no member 'map'" in `XRPose.swift` and `XRLightEstimate.swift`), so 0.3.x could only be built with Xcode 27. `scripts/patch-nitro-double-vectors.js` now rewrites nitrogen 0.36's `std::vector<double>` conversions to an explicit loop after codegen, and CI builds the example with Xcode 26.
- iOS: rejected promises and thrown errors now carry the readable message (e.g. "This device does not provide scene depth (requires LiDAR).") instead of the bare case name (`depthUnsupported`).
- Android: after the session was recreated (switching `mode` between `world` and `face`), `onFrame` stopped firing: the frame-rate gate kept the previous camera's timestamp, and the front camera's clock starts lower. The gate and the reported tracking state now reset with the session.
- Android: changing props right after a session (re)started could pause or close ARCore before its asynchronous camera open finished, leaving the camera device held so the next session (e.g. the front camera for `mode="face"`) was refused with "Too many cameras already open". Reconfiguration now waits until a resume has settled (1 s) and coalesces prop changes made in the meantime.

### Documentation

- README: known issues and roadmap — SceneKit/`ARSCNView` deprecation since iOS 26 (RealityKit migration planned as a separate release), Xcode 27 + iOS < 18 Nitro launch crash (margelo/nitro#1652) workaround, UIScene requirement, Android large-screen rotation and `targetSdkVersion` notes.

## [0.3.1] - 2026-09-19

### Fixed

- iOS Release builds: `checkAvailability()` without a feature could receive a garbage feature in Swift (margelo/nitro#1319, swiftlang/swift#84848) and report the wrong capability. The native method now always receives a feature, and the public function defaults it to `world-tracking`, which is what a missing feature already meant on both platforms.
- iOS Release builds: the optional enum props `mode`, `lightEstimationMode`, `environmentTexturing`, and `sceneReconstruction`, and the optional fields `XRFrame.lightEstimate`, `XRLightEstimate.mainLightDirection`, and `XRModelOptions.pose`, are now read in the generated Swift through Nitro's checked bridge helpers instead of the `.value` projection. `scripts/patch-nitro-optionals.js` applies this after `nitrogen` in `npm run codegen` and fails if an unchecked projection is left.

## [0.3.0] - 2026-09-19

### Added

- `mode: 'world' | 'face'` prop: face tracking with `ARFaceTrackingConfiguration` (pose, mesh vertex count, a blend-shape subset) on iOS and ARCore Augmented Faces (pose, 468-vertex mesh count) on Android, with `onFaceAdded`, `onFaceUpdated`, and `onFaceRemoved`.
- Light estimation: `XRFrame.lightEstimate` with ambient intensity and color temperature (iOS), color correction (Android), and main light direction, intensity, and spherical harmonics (iOS face mode; Android `lightEstimationMode="environmental-hdr"`). New `environmentTexturing` prop on iOS.
- Image tracking: `detectionImages` prop (`name`, `uri`, `physicalWidthMeters`) backed by `ARReferenceImage` and `AugmentedImageDatabase`, with `onImageAnchorAdded`, `onImageAnchorUpdated`, and `onImageAnchorRemoved`.
- Depth frames: `getDepthFrame()` returns depth (and confidence when available) as `ArrayBuffer`s; float32 meters from LiDAR scene depth (optional `depthSmoothing`) or TrueDepth in face mode on iOS, uint16 millimeters from the ARCore Depth API on Android.
- LiDAR scene reconstruction on iOS: `sceneReconstruction` prop, mesh anchor events with vertex, face, and classification counts, and `exportMesh()` to an OBJ file.
- 3D models on iOS: `addModel()`, `removeModel()`, and `setModelTransform()` load USDZ, SCN, or OBJ files into the SceneKit view, optionally attached to an anchor. Android rejects these calls as not yet supported.
- `checkAvailability(feature)` reports support for `depth`, `smoothed-depth`, `scene-reconstruction`, `mesh-classification`, `face-tracking`, `image-tracking`, `environmental-hdr`, and `models`.
- `trackableUpdateMaxHz` prop (default 10) limits per-trackable update events.
- `XRPlane.localCenter` and `XRPlane.extentRotationY`.
- The example app exposes every feature with buttons and logs results with a `MUNIM_XR` prefix.

### Changed

- `XRPlane.center` is now in world space on iOS, matching Android. The previous anchor-relative value is available as `localCenter`.
- Android reports plane `classification` as `unknown`. ARCore has no semantic plane labels, so the previous floor, wall, and ceiling values were guesses based on orientation.
- Snapshots are written to `munim-xr/snapshots/` in the temporary (iOS) or cache (Android) directory. Only the newest 10 are kept.
- Example app moved to Expo 57.0.24 and React Native 0.86.3.

### Fixed

- iOS `getAnchors()` returned creation-time poses and always reported `tracking: true`. It now follows ARKit's anchor updates and reports tracking state. Anchors removed by ARKit are dropped.
- iOS plane extents use `planeExtent` on iOS 16 and later instead of the deprecated `extent`.
- `onPlaneUpdated` fired on every frame for every plane. Updates are now rate-limited per plane and sent only when the plane changes by more than about 1 cm.
- iOS `running` state was read across threads without a lock.
- Android now pauses the ARCore session and releases the camera when the app goes to the background, and resumes it on return.
- Android missed 180° display rotations because display geometry was only updated in `onSurfaceChanged`. A `DisplayListener` now covers them.
- Android `getAnchors()` read anchor poses off the GL thread. Poses are now snapshotted on the GL thread after each frame.

## [0.2.0] - 2026-09-05

### Changed

- ARCore updated to 1.56.0.
- `react-native-nitro-modules` peer range is now `>=0.36.5 <1`. Nitro 0.37.x is held back because it breaks static-library iOS builds on React Native 0.83 and older (margelo/nitro#1573).
- Example app moved to Expo 57.0.20.

### Fixed

- `pause()` on Android stops the render loop before pausing the ARCore session, so a pause no longer surfaces a spurious `onError` from `Session.update()`.

## [0.1.1] - 2026-08-06

### Fixed

- Prevent Android session reconfiguration from racing the ARCore render thread after React updates, which could surface `SessionPausedException` on start or resume.

## [0.1.0] - 2026-08-06

### Added

- Initial Expo and React Native package.
- Nitro Hybrid View implemented with ARKit and ARCore.
- Native camera rendering, world tracking, plane detection, frame and tracking callbacks.
- Hit testing, native anchors, camera poses, light estimation, optional depth, and PNG snapshots.
- Runtime support checks and ARCore install/update flow.
- Expo config plugin, typed example app, native build workflows, and npm provenance publishing.

[Unreleased]: https://github.com/munimtechnologies/munim-xr/compare/v0.6.0...HEAD
[0.6.0]: https://github.com/munimtechnologies/munim-xr/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/munimtechnologies/munim-xr/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/munimtechnologies/munim-xr/compare/v0.3.1...v0.4.0
[0.3.1]: https://github.com/munimtechnologies/munim-xr/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/munimtechnologies/munim-xr/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/munimtechnologies/munim-xr/compare/v0.1.1...v0.2.0
[0.1.1]: https://github.com/munimtechnologies/munim-xr/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/munimtechnologies/munim-xr/releases/tag/v0.1.0
