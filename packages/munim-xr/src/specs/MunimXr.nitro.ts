import type { HybridObject } from 'react-native-nitro-modules'

export type XRAvailability =
  'supported' | 'unsupported' | 'not-installed' | 'update-required' | 'unknown'

/**
 * Optional capabilities that can be queried with `checkAvailability(feature)`.
 *
 * - `world-tracking`: 6DoF world tracking (the default session)
 * - `depth`: per-pixel depth frames (`getDepthFrame()`)
 * - `smoothed-depth`: temporally smoothed depth (iOS LiDAR only)
 * - `scene-reconstruction`: LiDAR mesh anchors (iOS only)
 * - `mesh-classification`: classified LiDAR mesh faces (iOS only)
 * - `face-tracking`: `mode="face"` sessions
 * - `image-tracking`: `detectionImages`
 * - `environmental-hdr`: main light direction and spherical harmonics
 * - `models`: `addModel()` 3D content rendering
 * - `body-tracking`: `mode="body"` sessions (iOS only)
 * - `people-occlusion`: `peopleOcclusion` (iOS only)
 * - `world-map`: `saveWorldMap()` / `loadWorldMap()` (iOS only)
 * - `object-detection`: `detectionObjects` (iOS only)
 * - `object-tracking`: `trackingObjects` (iOS 27+ only)
 * - `coaching-overlay`: `coachingOverlay` (iOS only)
 * - `high-resolution-capture`: `captureHighResolutionFrame()`
 * - `torch`: the `torch` prop
 * - `geospatial`: the `geospatial` prop. Says nothing about credentials or
 *   coverage; see `checkGeospatialAvailability()`
 * - `streetscape-geometry`: `streetscapeGeometry` (Android only)
 * - `scene-semantics`: `getSemanticImage()` (Android only)
 * - `cloud-anchors`: hosting and resolving Cloud Anchors (Android only)
 * - `video-recording`: `startVideoRecording()`
 * - `session-recording`: ARCore dataset recording and playback (Android only)
 * - `collaboration`: collaborative sessions (iOS only)
 */
export type XRFeature =
  | 'world-tracking'
  | 'depth'
  | 'smoothed-depth'
  | 'scene-reconstruction'
  | 'mesh-classification'
  | 'face-tracking'
  | 'image-tracking'
  | 'environmental-hdr'
  | 'models'
  | 'body-tracking'
  | 'people-occlusion'
  | 'world-map'
  | 'object-detection'
  | 'object-tracking'
  | 'coaching-overlay'
  | 'high-resolution-capture'
  | 'torch'
  | 'geospatial'
  | 'streetscape-geometry'
  | 'scene-semantics'
  | 'cloud-anchors'
  | 'video-recording'
  | 'session-recording'
  | 'collaboration'

/**
 * Whether visual localization covers a place. `unavailable`: no street-level
 * data there (Android then falls back to GPS and compass). `not-authorized`:
 * the Google Cloud credentials are missing or rejected.
 */
export type XRGeospatialAvailability =
  | 'available'
  | 'unavailable'
  | 'unsupported'
  | 'not-authorized'
  | 'resource-exhausted'
  | 'network-error'
  | 'unknown'

export interface MunimXr extends HybridObject<{
  ios: 'swift'
  android: 'kotlin'
}> {
  readonly platform: string
  readonly sdkVersion: string

  isSupported(): boolean
  /**
   * Reports whether `feature` is available on this device (`unsupported`
   * when the runtime is present but the device lacks the feature).
   * `world-tracking` reports whether world-tracked XR can run.
   *
   * `feature` is not optional here: optional enum arguments can reach Swift
   * as garbage in iOS Release builds (margelo/nitro#1319). The public
   * `checkAvailability()` in `src/index.ts` defaults it to `world-tracking`.
   */
  checkAvailability(feature: XRFeature): Promise<XRAvailability>
  requestInstall(): Promise<boolean>
  checkGeospatialAvailability(
    latitude: number,
    longitude: number
  ): Promise<XRGeospatialAvailability>
}
