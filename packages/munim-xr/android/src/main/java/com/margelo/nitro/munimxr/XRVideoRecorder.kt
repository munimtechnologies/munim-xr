package com.margelo.nitro.munimxr

import android.content.Context
import android.media.MediaRecorder
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.os.Build
import java.io.File
import javax.microedition.khronos.egl.EGL10

/**
 * Records what the XR view draws to an H.264 MP4 file. Each frame is drawn a
 * second time into the encoder's input surface, using the view's own EGL
 * context, so no pixels are read back.
 *
 * [attach], [capture] and [detach] run on the GL thread; [finish] and [cancel]
 * on any thread after [detach].
 */
internal class XRVideoRecorder(context: Context, val file: File, viewWidth: Int, viewHeight: Int) {
  val width: Int
  val height: Int
  private val recorder: MediaRecorder
  private var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
  private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
  private var surface: EGLSurface = EGL14.EGL_NO_SURFACE
  private var firstFrameNanos = 0L
  private var lastFrameNanos = 0L

  val durationSeconds: Double get() = (lastFrameNanos - firstFrameNanos) / 1_000_000_000.0

  init {
    require(viewWidth >= 16 && viewHeight >= 16) { "The XR view has no drawable size." }
    val scale = minOf(1.0, MAX_SIDE / maxOf(viewWidth, viewHeight))
    // Hardware encoders want multiples of 16.
    width = maxOf(16, (viewWidth * scale).toInt() / 16 * 16)
    height = maxOf(16, (viewHeight * scale).toInt() / 16 * 16)
    @Suppress("DEPRECATION")
    recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(context) else MediaRecorder()
    try {
      recorder.setVideoSource(MediaRecorder.VideoSource.SURFACE)
      recorder.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
      recorder.setVideoEncoder(MediaRecorder.VideoEncoder.H264)
      recorder.setVideoSize(width, height)
      recorder.setVideoFrameRate(30)
      recorder.setVideoEncodingBitRate(width * height * 5)
      recorder.setOutputFile(file.absolutePath)
      recorder.prepare()
      recorder.start()
    } catch (error: Throwable) {
      recorder.release()
      file.delete()
      throw error
    }
  }

  fun attach() {
    display = EGL14.eglGetCurrentDisplay()
    eglContext = EGL14.eglGetCurrentContext()
    check(eglContext != EGL14.EGL_NO_CONTEXT) { "The XR view is not drawing." }
    // The encoder surface must use the config the view's context was made with.
    val configId = IntArray(1)
    EGL14.eglQueryContext(display, eglContext, EGL14.EGL_CONFIG_ID, configId, 0)
    val configs = arrayOfNulls<EGLConfig>(1)
    val count = IntArray(1)
    EGL14.eglChooseConfig(
      display, intArrayOf(EGL14.EGL_CONFIG_ID, configId[0], EGL14.EGL_NONE), 0, configs, 0, 1, count, 0,
    )
    check(count[0] == 1) { "The XR view's EGL config was not found." }
    surface = EGL14.eglCreateWindowSurface(display, configs[0], recorder.surface, intArrayOf(EGL14.EGL_NONE), 0)
    check(surface != EGL14.EGL_NO_SURFACE) {
      "The video encoder surface could not be created (EGL error ${EGL14.eglGetError()})."
    }
  }

  /**
   * Draws one frame with [draw]. When the view's aspect ratio no longer matches
   * the video (rotation), the picture is letterboxed.
   */
  fun capture(viewWidth: Int, viewHeight: Int, draw: () -> Unit) {
    // A lost EGL context takes the encoder surface with it; the file still ends cleanly.
    if (surface == EGL14.EGL_NO_SURFACE || EGL14.eglGetCurrentContext() != eglContext) return
    val viewDraw = EGL14.eglGetCurrentSurface(EGL14.EGL_DRAW)
    val viewRead = EGL14.eglGetCurrentSurface(EGL14.EGL_READ)
    if (!EGL14.eglMakeCurrent(display, surface, surface, eglContext)) return
    try {
      setViewport(viewWidth, viewHeight)
      GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT or GLES20.GL_DEPTH_BUFFER_BIT)
      draw()
      val now = System.nanoTime()
      EGLExt.eglPresentationTimeANDROID(display, surface, now)
      if (EGL14.eglSwapBuffers(display, surface)) {
        if (firstFrameNanos == 0L) firstFrameNanos = now
        lastFrameNanos = now
      }
    } finally {
      EGL14.eglMakeCurrent(display, viewDraw, viewRead, eglContext)
      GLES20.glViewport(0, 0, viewWidth, viewHeight)
    }
  }

  private fun setViewport(viewWidth: Int, viewHeight: Int) {
    val viewAspect = viewWidth.toFloat() / viewHeight
    val videoAspect = width.toFloat() / height
    if (kotlin.math.abs(viewAspect - videoAspect) < 0.05f) {
      GLES20.glViewport(0, 0, width, height)
      return
    }
    val w = if (viewAspect > videoAspect) width else (height * viewAspect).toInt()
    val h = if (viewAspect > videoAspect) (width / viewAspect).toInt() else height
    GLES20.glViewport((width - w) / 2, (height - h) / 2, w, h)
  }

  fun detach() {
    if (surface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, surface)
    surface = EGL14.EGL_NO_SURFACE
  }

  /** Blocking. Throws, and deletes the file, when nothing was recorded. */
  fun finish(): XRVideoRecording {
    try {
      recorder.stop()
    } catch (error: RuntimeException) {
      file.delete()
      throw IllegalStateException("The video recording failed: no frame was drawn while recording.", error)
    } finally {
      recorder.release()
    }
    return XRVideoRecording(file.absolutePath, width.toDouble(), height.toDouble(), durationSeconds)
  }

  fun cancel() {
    try { recorder.stop() } catch (_: RuntimeException) { }
    recorder.release()
    file.delete()
  }

  private companion object {
    const val MAX_SIDE = 1920.0
  }
}

/**
 * `GLSurfaceView`'s default choice (RGB 888, 16-bit depth), but preferring a
 * config that video encoder surfaces accept as well.
 */
internal class XRConfigChooser : GLSurfaceView.EGLConfigChooser {
  override fun chooseConfig(
    egl: EGL10,
    display: javax.microedition.khronos.egl.EGLDisplay,
  ): javax.microedition.khronos.egl.EGLConfig {
    val base = intArrayOf(
      EGL10.EGL_RED_SIZE, 8,
      EGL10.EGL_GREEN_SIZE, 8,
      EGL10.EGL_BLUE_SIZE, 8,
      EGL10.EGL_ALPHA_SIZE, 0,
      EGL10.EGL_DEPTH_SIZE, 16,
      EGL10.EGL_STENCIL_SIZE, 0,
      EGL10.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
    )
    return choose(egl, display, base + intArrayOf(EGLExt.EGL_RECORDABLE_ANDROID, 1, EGL10.EGL_NONE))
      ?: choose(egl, display, base + EGL10.EGL_NONE)
      ?: throw IllegalArgumentException("No EGL config with RGB 888 and a 16-bit depth buffer.")
  }

  private fun choose(
    egl: EGL10,
    display: javax.microedition.khronos.egl.EGLDisplay,
    attributes: IntArray,
  ): javax.microedition.khronos.egl.EGLConfig? {
    val count = IntArray(1)
    if (!egl.eglChooseConfig(display, attributes, null, 0, count) || count[0] <= 0) return null
    val configs = arrayOfNulls<javax.microedition.khronos.egl.EGLConfig>(count[0])
    if (!egl.eglChooseConfig(display, attributes, configs, configs.size, count)) return null
    val value = IntArray(1)
    fun size(config: javax.microedition.khronos.egl.EGLConfig, attribute: Int): Int =
      if (egl.eglGetConfigAttrib(display, config, attribute, value)) value[0] else 0
    // EGL sorts deeper colours first, so look for the exact size.
    return configs.firstOrNull { config ->
      config != null && size(config, EGL10.EGL_DEPTH_SIZE) >= 16 &&
        size(config, EGL10.EGL_RED_SIZE) == 8 && size(config, EGL10.EGL_GREEN_SIZE) == 8 &&
        size(config, EGL10.EGL_BLUE_SIZE) == 8 && size(config, EGL10.EGL_ALPHA_SIZE) == 0
    }
  }
}
