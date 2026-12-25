import { PermissionsAndroid, Platform } from 'react-native'
import {
  getHostComponent,
  NitroModules,
  type HybridRef,
} from 'react-native-nitro-modules'
import XRViewConfig from '../nitrogen/generated/shared/json/XRViewConfig.json'
import type {
  MunimXr as MunimXrSpec,
  XRAvailability,
  XRFeature,
  XRGeospatialAvailability,
} from './specs/MunimXr.nitro'
import type {
  XRAltitudeMode,
  XRAnchor,
  XRBlendShape,
  XRBody,
  XRBodyJoint,
  XRCamera,
  XRCameraImage,
  XRCameraIntrinsics,
  XRCapturedFrame,
  XRCloudAnchorQuality,
  XRCoachingGoal,
  XRContinuousHitTest,
  XRDepthFormat,
  XRDepthFrame,
  XRDetectionImage,
  XRDetectionObject,
  XREnvironmentTexturing,
  XRFace,
  XRFrame,
  XRGeospatialAccuracy,
  XRGeospatialAnchorOptions,
  XRGeospatialPose,
  XRGeospatialReason,
  XRGeospatialState,
  XRGeospatialStatus,
  XRHitResult,
  XRHitType,
  XRImageAnchor,
  XRImageTrackingMethod,
  XRLightEstimate,
  XRLightEstimationMode,
  XRMeshAnchor,
  XRMeshClassification,
  XRMeshClassificationCount,
  XRMeshGeometry,
  XRModelOptions,
  XRObjectAnchor,
  XRPlane,
  XRPlaneAlignment,
  XRPlaneClassification,
  XRPlaneDetection,
  XRPointCloud,
  XRPose,
  XRQuaternion,
  XRSceneReconstruction,
  XRSemanticFraction,
  XRSemanticImage,
  XRSemanticLabel,
  XRSessionMode,
  XRStreetscapeGeometry,
  XRStreetscapeGeometryQuality,
  XRStreetscapeGeometryType,
  XRTrackingState,
  XRTrackingStateReason,
  XRVector3,
  XRVideoRecording,
  XRViewMethods,
  XRViewProps,
  XRWorldMappingStatus,
} from './specs/XRView.nitro'

const MunimXr = NitroModules.createHybridObject<MunimXrSpec>('MunimXr')

export const XRView = getHostComponent<XRViewProps, XRViewMethods>(
  'XRView',
  () => XRViewConfig
)

export type XRViewRef = HybridRef<XRViewProps, XRViewMethods>

export async function requestCameraPermission(): Promise<boolean> {
  if (Platform.OS !== 'android') return true

  const result = await PermissionsAndroid.request(
    PermissionsAndroid.PERMISSIONS.CAMERA
  )
  return result === PermissionsAndroid.RESULTS.GRANTED
}

export function isSupported(): boolean {
  return MunimXr.isSupported()
}

/**
 * Without an argument, reports whether world-tracked XR can run. Pass a
 * feature to check an optional capability such as `depth` or `face-tracking`.
 *
 * On Android, feature checks briefly create an ARCore session; call them
 * before starting an `XRView`, not while one is running.
 */
export function checkAvailability(
  feature?: XRFeature
): Promise<XRAvailability> {
  // `world-tracking` is exactly what native code reported for a missing feature.
  return MunimXr.checkAvailability(feature ?? 'world-tracking')
}

export function requestInstall(): Promise<boolean> {
  return MunimXr.requestInstall()
}

/**
 * Whether visual localization (Google VPS or Apple's localization imagery)
 * covers a place, in degrees. Needs a network connection; on Android also
 * Google Cloud credentials. Android creates a short-lived ARCore session for it.
 */
export function checkGeospatialAvailability(
  latitude: number,
  longitude: number
): Promise<XRGeospatialAvailability> {
  return MunimXr.checkGeospatialAvailability(latitude, longitude)
}

export function getXRPlatform(): string {
  return MunimXr.platform
}

export function getXRSDKVersion(): string {
  return MunimXr.sdkVersion
}

export type {
  MunimXrSpec,
  XRAltitudeMode,
  XRAnchor,
  XRAvailability,
  XRBlendShape,
  XRBody,
  XRBodyJoint,
  XRCamera,
  XRCameraImage,
  XRCameraIntrinsics,
  XRCapturedFrame,
  XRCloudAnchorQuality,
  XRCoachingGoal,
  XRContinuousHitTest,
  XRDepthFormat,
  XRDepthFrame,
  XRDetectionImage,
  XRDetectionObject,
  XREnvironmentTexturing,
  XRFace,
  XRFeature,
  XRFrame,
  XRGeospatialAccuracy,
  XRGeospatialAnchorOptions,
  XRGeospatialAvailability,
  XRGeospatialPose,
  XRGeospatialReason,
  XRGeospatialState,
  XRGeospatialStatus,
  XRHitResult,
  XRHitType,
  XRImageAnchor,
  XRImageTrackingMethod,
  XRLightEstimate,
  XRLightEstimationMode,
  XRMeshAnchor,
  XRMeshClassification,
  XRMeshClassificationCount,
  XRMeshGeometry,
  XRModelOptions,
  XRObjectAnchor,
  XRPlane,
  XRPlaneAlignment,
  XRPlaneClassification,
  XRPlaneDetection,
  XRPointCloud,
  XRPose,
  XRQuaternion,
  XRSceneReconstruction,
  XRSemanticFraction,
  XRSemanticImage,
  XRSemanticLabel,
  XRSessionMode,
  XRStreetscapeGeometry,
  XRStreetscapeGeometryQuality,
  XRStreetscapeGeometryType,
  XRTrackingState,
  XRTrackingStateReason,
  XRVector3,
  XRVideoRecording,
  XRViewMethods,
  XRViewProps,
  XRWorldMappingStatus,
}

export default MunimXr
