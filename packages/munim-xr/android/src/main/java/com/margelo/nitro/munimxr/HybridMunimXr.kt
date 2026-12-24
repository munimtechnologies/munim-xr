package com.margelo.nitro.munimxr

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.os.SystemClock
import androidx.annotation.Keep
import com.facebook.proguard.annotations.DoNotStrip
import com.google.ar.core.ArCoreApk
import com.google.ar.core.Config
import com.google.ar.core.FutureState
import com.google.ar.core.Session
import com.google.ar.core.VpsAvailability
import com.google.ar.core.exceptions.UnsupportedConfigurationException
import com.margelo.nitro.NitroModules
import com.margelo.nitro.core.Promise
import java.util.EnumSet

@Keep
@DoNotStrip
class HybridMunimXr : HybridMunimXrSpec() {
  override val platform: String = "arcore"
  override val sdkVersion: String = "ARCore 1.58.0"

  override fun isSupported(): Boolean {
    return when (ArCoreApk.getInstance().checkAvailability(applicationContext)) {
      ArCoreApk.Availability.SUPPORTED_INSTALLED,
      ArCoreApk.Availability.SUPPORTED_APK_TOO_OLD,
      ArCoreApk.Availability.SUPPORTED_NOT_INSTALLED -> true
      else -> false
    }
  }

  override fun checkAvailability(feature: XRFeature): Promise<XRAvailability> {
    return Promise.async {
      val base = when (ArCoreApk.getInstance().checkAvailability(applicationContext)) {
        ArCoreApk.Availability.SUPPORTED_INSTALLED -> XRAvailability.SUPPORTED
        ArCoreApk.Availability.SUPPORTED_APK_TOO_OLD -> XRAvailability.UPDATE_REQUIRED
        ArCoreApk.Availability.SUPPORTED_NOT_INSTALLED -> XRAvailability.NOT_INSTALLED
        ArCoreApk.Availability.UNSUPPORTED_DEVICE_NOT_CAPABLE -> XRAvailability.UNSUPPORTED
        else -> XRAvailability.UNKNOWN
      }
      if (base != XRAvailability.SUPPORTED) return@async base
      if (featureSupported(feature)) XRAvailability.SUPPORTED else XRAvailability.UNSUPPORTED
    }
  }

  override fun requestInstall(): Promise<Boolean> {
    val promise = Promise<Boolean>()
    val context = applicationContext
    context.runOnUiQueueThread {
      try {
        val activity = context.currentActivity
          ?: throw IllegalStateException("No foreground Activity is available.")
        val status = ArCoreApk.getInstance().requestInstall(activity, true)
        promise.resolve(status == ArCoreApk.InstallStatus.INSTALLED)
      } catch (error: Throwable) {
        promise.reject(error)
      }
    }
    return promise
  }

  /**
   * The query belongs to a Session, but needs neither a configured nor a
   * running one, so a short-lived session asks and is closed afterwards.
   */
  override fun checkGeospatialAvailability(latitude: Double, longitude: Double): Promise<XRGeospatialAvailability> {
    require(latitude in -90.0..90.0 && longitude in -180.0..180.0) { INVALID_COORDINATE }
    return Promise.parallel {
      if (ArCoreApk.getInstance().checkAvailability(applicationContext) != ArCoreApk.Availability.SUPPORTED_INSTALLED) {
        return@parallel XRGeospatialAvailability.UNSUPPORTED
      }
      val session = Session(applicationContext)
      try {
        if (!session.isGeospatialModeSupported(Config.GeospatialMode.ENABLED)) {
          return@parallel XRGeospatialAvailability.UNSUPPORTED
        }
        val future = session.checkVpsAvailabilityAsync(latitude, longitude, null)
        val deadline = SystemClock.uptimeMillis() + VPS_TIMEOUT_MS
        while (future.state == FutureState.PENDING && SystemClock.uptimeMillis() < deadline) Thread.sleep(50)
        if (future.state != FutureState.DONE) {
          future.cancel()
          return@parallel XRGeospatialAvailability.NETWORK_ERROR
        }
        when (future.result) {
          VpsAvailability.AVAILABLE -> XRGeospatialAvailability.AVAILABLE
          VpsAvailability.UNAVAILABLE -> XRGeospatialAvailability.UNAVAILABLE
          VpsAvailability.ERROR_NOT_AUTHORIZED -> XRGeospatialAvailability.NOT_AUTHORIZED
          VpsAvailability.ERROR_RESOURCE_EXHAUSTED -> XRGeospatialAvailability.RESOURCE_EXHAUSTED
          VpsAvailability.ERROR_NETWORK_CONNECTION -> XRGeospatialAvailability.NETWORK_ERROR
          else -> XRGeospatialAvailability.UNKNOWN
        }
      } finally {
        session.close()
      }
    }
  }

  /** Probes a short-lived, never-resumed ARCore session; the camera is not opened. */
  private fun featureSupported(feature: XRFeature): Boolean {
    return when (feature) {
      XRFeature.WORLD_TRACKING, XRFeature.IMAGE_TRACKING -> true
      // ARCore's full-resolution depth image is already temporally smoothed.
      XRFeature.DEPTH, XRFeature.SMOOTHED_DEPTH -> probe(frontCamera = false) {
        it.isDepthModeSupported(Config.DepthMode.AUTOMATIC)
      }
      XRFeature.ENVIRONMENTAL_HDR -> probe(frontCamera = false) { session ->
        configures(session, Config(session).setLightEstimationMode(Config.LightEstimationMode.ENVIRONMENTAL_HDR))
      }
      XRFeature.FACE_TRACKING -> probe(frontCamera = true) { session ->
        configures(session, Config(session).setAugmentedFaceMode(Config.AugmentedFaceMode.MESH3D))
      }
      // OBJ models drawn with OpenGL ES over the camera feed.
      XRFeature.MODELS -> true
      XRFeature.HIGH_RESOLUTION_CAPTURE,
      XRFeature.VIDEO_RECORDING,
      XRFeature.SESSION_RECORDING,
      XRFeature.CLOUD_ANCHORS -> true
      XRFeature.TORCH -> probe(frontCamera = false) { hasFlash(applicationContext, it) }
      // Streetscape Geometry is part of the Geospatial API.
      XRFeature.GEOSPATIAL, XRFeature.STREETSCAPE_GEOMETRY -> probe(frontCamera = false) {
        it.isGeospatialModeSupported(Config.GeospatialMode.ENABLED)
      }
      XRFeature.SCENE_SEMANTICS -> probe(frontCamera = false) {
        it.isSemanticModeSupported(Config.SemanticMode.ENABLED)
      }
      // iOS-only (LiDAR / ARKit-only APIs); ARCore has no equivalent.
      XRFeature.SCENE_RECONSTRUCTION,
      XRFeature.MESH_CLASSIFICATION,
      XRFeature.BODY_TRACKING,
      XRFeature.PEOPLE_OCCLUSION,
      XRFeature.WORLD_MAP,
      XRFeature.OBJECT_DETECTION,
      XRFeature.OBJECT_TRACKING,
      XRFeature.COACHING_OVERLAY,
      XRFeature.COLLABORATION -> false
    }
  }

  private fun configures(session: Session, config: Config): Boolean {
    return try {
      session.configure(config)
      true
    } catch (_: UnsupportedConfigurationException) {
      false
    }
  }

  private fun probe(frontCamera: Boolean, check: (Session) -> Boolean): Boolean {
    var session: Session? = null
    return try {
      session = if (frontCamera) {
        Session(applicationContext, EnumSet.of(Session.Feature.FRONT_CAMERA))
      } else {
        Session(applicationContext)
      }
      check(session)
    } catch (_: Throwable) {
      false
    } finally {
      try { session?.close() } catch (_: Throwable) { }
    }
  }

  companion object {
    private const val VPS_TIMEOUT_MS = 15_000L
    const val INVALID_COORDINATE =
      "Latitude must be between -90 and 90, longitude between -180 and 180, and altitude finite."

    fun hasFlash(context: Context, session: Session): Boolean {
      val manager = context.getSystemService(CameraManager::class.java) ?: return false
      return manager.getCameraCharacteristics(session.cameraConfig.cameraId)
        .get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true
    }
  }

  private val applicationContext
    get() = NitroModules.applicationContext
      ?: throw IllegalStateException("No React application context is available.")
}
