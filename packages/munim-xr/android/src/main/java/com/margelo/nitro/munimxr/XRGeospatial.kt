package com.margelo.nitro.munimxr

import com.google.ar.core.Anchor
import com.google.ar.core.Earth
import com.google.ar.core.Future
import com.google.ar.core.GeospatialPose
import com.google.ar.core.SemanticLabel
import com.google.ar.core.StreetscapeGeometry
import com.google.ar.core.TrackingState
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.PI
import kotlin.math.atan2

/**
 * One request to Google's servers (terrain, rooftop and Cloud Anchors). It
 * settles once: by the result, or by [cancel] when the session closes, because
 * ARCore drops the callbacks of a closed session.
 */
internal class XRPendingTask(private val reject: (Throwable) -> Unit) {
  private val done = AtomicBoolean(false)
  @Volatile var future: Future? = null

  fun finish(block: () -> Unit) {
    if (done.compareAndSet(false, true)) block()
  }

  fun cancel() = finish {
    try { future?.cancel() } catch (_: Throwable) { }
    reject(IllegalStateException("The XR session was closed before the request finished."))
  }
}

/** Conversions between ARCore's Geospatial, Cloud Anchor and semantics types and the spec's. */
internal object XRGeospatialConversions {
  fun status(earth: Earth): XRGeospatialStatus {
    val failure = when (earth.earthState) {
      Earth.EarthState.ENABLED -> null
      Earth.EarthState.ERROR_NOT_AUTHORIZED -> XRGeospatialReason.NOT_AUTHORIZED
      Earth.EarthState.ERROR_RESOURCE_EXHAUSTED -> XRGeospatialReason.RESOURCE_EXHAUSTED
      Earth.EarthState.ERROR_APK_VERSION_TOO_OLD -> XRGeospatialReason.UPDATE_REQUIRED
      else -> XRGeospatialReason.INTERNAL_ERROR
    }
    if (failure != null) {
      return XRGeospatialStatus(XRGeospatialState.NOT_AVAILABLE, XRGeospatialAccuracy.UNDETERMINED, failure)
    }
    return when (earth.trackingState) {
      TrackingState.TRACKING -> XRGeospatialStatus(
        XRGeospatialState.LOCALIZED, accuracy(earth.cameraGeospatialPose), XRGeospatialReason.NONE,
      )
      TrackingState.PAUSED -> XRGeospatialStatus(
        XRGeospatialState.LOCALIZING, XRGeospatialAccuracy.UNDETERMINED, XRGeospatialReason.NONE,
      )
      else -> XRGeospatialStatus(
        XRGeospatialState.NOT_AVAILABLE, XRGeospatialAccuracy.UNDETERMINED, XRGeospatialReason.INTERNAL_ERROR,
      )
    }
  }

  fun accuracy(pose: GeospatialPose): XRGeospatialAccuracy {
    val meters = pose.horizontalAccuracy
    val degrees = pose.orientationYawAccuracy
    return when {
      meters <= 2 && degrees <= 5 -> XRGeospatialAccuracy.HIGH
      meters <= 10 && degrees <= 15 -> XRGeospatialAccuracy.MEDIUM
      else -> XRGeospatialAccuracy.LOW
    }
  }

  fun pose(pose: GeospatialPose): XRGeospatialPose {
    val (x, y, z, w) = pose.eastUpSouthQuaternion
    // The camera looks along -Z; rotate that into the east/up/south frame.
    val east = -2.0 * (x * z + w * y)
    val south = -(1.0 - 2.0 * (x * x + y * y))
    val heading = atan2(east, -south) * 180 / PI
    return XRGeospatialPose(
      latitude = pose.latitude,
      longitude = pose.longitude,
      altitude = pose.altitude,
      heading = if (heading < 0) heading + 360 else heading,
      orientation = XRQuaternion(x.toDouble(), y.toDouble(), z.toDouble(), w.toDouble()),
      accuracy = accuracy(pose),
      horizontalAccuracy = pose.horizontalAccuracy,
      verticalAccuracy = pose.verticalAccuracy,
      headingAccuracy = pose.orientationYawAccuracy,
    )
  }

  fun type(type: StreetscapeGeometry.Type): XRStreetscapeGeometryType = when (type) {
    StreetscapeGeometry.Type.TERRAIN -> XRStreetscapeGeometryType.TERRAIN
    StreetscapeGeometry.Type.BUILDING -> XRStreetscapeGeometryType.BUILDING
  }

  fun quality(quality: StreetscapeGeometry.Quality): XRStreetscapeGeometryQuality = when (quality) {
    StreetscapeGeometry.Quality.NONE -> XRStreetscapeGeometryQuality.NONE
    StreetscapeGeometry.Quality.BUILDING_LOD_1 -> XRStreetscapeGeometryQuality.BUILDING_LOD_1
    StreetscapeGeometry.Quality.BUILDING_LOD_2 -> XRStreetscapeGeometryQuality.BUILDING_LOD_2
  }

  fun label(label: SemanticLabel): XRSemanticLabel = when (label) {
    SemanticLabel.UNLABELED -> XRSemanticLabel.UNLABELED
    SemanticLabel.SKY -> XRSemanticLabel.SKY
    SemanticLabel.BUILDING -> XRSemanticLabel.BUILDING
    SemanticLabel.TREE -> XRSemanticLabel.TREE
    SemanticLabel.ROAD -> XRSemanticLabel.ROAD
    SemanticLabel.SIDEWALK -> XRSemanticLabel.SIDEWALK
    SemanticLabel.TERRAIN -> XRSemanticLabel.TERRAIN
    SemanticLabel.STRUCTURE -> XRSemanticLabel.STRUCTURE
    SemanticLabel.OBJECT -> XRSemanticLabel.OBJECT
    SemanticLabel.VEHICLE -> XRSemanticLabel.VEHICLE
    SemanticLabel.PERSON -> XRSemanticLabel.PERSON
    SemanticLabel.WATER -> XRSemanticLabel.WATER
  }

  /** `null` for success. */
  fun cloudAnchorError(state: Anchor.CloudAnchorState): String? = when (state) {
    Anchor.CloudAnchorState.SUCCESS -> null
    Anchor.CloudAnchorState.ERROR_NOT_AUTHORIZED ->
      "Google Cloud refused the request: check the ARCore API credentials (config plugin arcoreApiKey or " +
        "arcoreKeylessAuth) and that the ARCore API is enabled."
    Anchor.CloudAnchorState.ERROR_SERVICE_UNAVAILABLE,
    Anchor.CloudAnchorState.ERROR_HOSTING_SERVICE_UNAVAILABLE ->
      "The ARCore API could not be reached. Check the network connection."
    Anchor.CloudAnchorState.ERROR_RESOURCE_EXHAUSTED ->
      "The Google Cloud project's ARCore API quota is used up."
    Anchor.CloudAnchorState.ERROR_HOSTING_DATASET_PROCESSING_FAILED ->
      "The surroundings were not mapped well enough. Look at the anchor from more angles and host it again."
    Anchor.CloudAnchorState.ERROR_CLOUD_ID_NOT_FOUND ->
      "No Cloud Anchor with this id exists; it may have expired."
    Anchor.CloudAnchorState.ERROR_RESOLVING_LOCALIZATION_NO_MATCH ->
      "The Cloud Anchor does not match these surroundings."
    Anchor.CloudAnchorState.ERROR_RESOLVING_SDK_VERSION_TOO_OLD ->
      "The Cloud Anchor was hosted with a newer ARCore version than this app uses."
    Anchor.CloudAnchorState.ERROR_RESOLVING_SDK_VERSION_TOO_NEW ->
      "The Cloud Anchor was hosted with an ARCore version that is no longer supported."
    else -> "The Cloud Anchor request failed ($state)."
  }

  fun terrainAnchorError(state: Anchor.TerrainAnchorState): String? = when (state) {
    Anchor.TerrainAnchorState.SUCCESS -> null
    Anchor.TerrainAnchorState.ERROR_NOT_AUTHORIZED ->
      "Google Cloud refused the terrain request: check the ARCore API credentials."
    Anchor.TerrainAnchorState.ERROR_UNSUPPORTED_LOCATION -> "There is no terrain data for this location."
    else -> "The terrain anchor failed ($state)."
  }

  fun rooftopAnchorError(state: Anchor.RooftopAnchorState): String? = when (state) {
    Anchor.RooftopAnchorState.SUCCESS -> null
    Anchor.RooftopAnchorState.ERROR_NOT_AUTHORIZED ->
      "Google Cloud refused the rooftop request: check the ARCore API credentials."
    Anchor.RooftopAnchorState.ERROR_UNSUPPORTED_LOCATION -> "There is no building data for this location."
    else -> "The rooftop anchor failed ($state)."
  }
}
