const {
  AndroidConfig,
  withAndroidManifest,
  withGradleProperties,
  withInfoPlist,
} = require('expo/config-plugins')

const API_KEY_METADATA = 'com.google.android.ar.API_KEY'

/** Adds or replaces a `<meta-data>` element. */
function setMetaData(application, name, value) {
  const items = (application['meta-data'] ?? []).filter(
    (item) => item.$?.['android:name'] !== name
  )
  items.push({ $: { 'android:name': name, 'android:value': value } })
  application['meta-data'] = items
}

/** Sets a gradle.properties flag that android/build.gradle reads, or removes it. */
function setGradleFlag(properties, key, enabled) {
  const items = properties.filter(
    (item) => !(item.type === 'property' && item.key === key)
  )
  if (enabled) items.push({ type: 'property', key, value: 'true' })
  return items
}

/**
 * Options:
 * - `cameraPermission`: iOS camera usage text
 * - `arRequired`: only offer the app to AR-capable devices
 * - `geospatial`: adds location permissions, and play-services-location on Android
 * - `locationPermission`: iOS location usage text (with `geospatial`)
 * - `arcoreApiKey`: Google Cloud API key for the ARCore API (Android)
 * - `arcoreKeylessAuth`: OAuth instead of an API key (Android)
 */
function withMunimXr(config, options = {}) {
  const geospatial = options.geospatial === true
  const keylessAuth = options.arcoreKeylessAuth === true
  const { arcoreApiKey } = options
  if (arcoreApiKey !== undefined) {
    // An unset environment variable would otherwise ship as an empty key.
    if (typeof arcoreApiKey !== 'string' || arcoreApiKey.trim() === '') {
      throw new Error('munim-xr: arcoreApiKey must be a non-empty string.')
    }
    if (keylessAuth) {
      throw new Error(
        'munim-xr: set either arcoreApiKey or arcoreKeylessAuth, not both.'
      )
    }
  }
  const cameraPermission =
    options.cameraPermission ??
    'Allow $(PRODUCT_NAME) to use the camera for augmented reality.'
  const arRequired = options.arRequired === true

  config = withInfoPlist(config, (configWithInfoPlist) => {
    configWithInfoPlist.modResults.NSCameraUsageDescription = cameraPermission
    if (geospatial) {
      configWithInfoPlist.modResults.NSLocationWhenInUseUsageDescription =
        options.locationPermission ??
        configWithInfoPlist.modResults.NSLocationWhenInUseUsageDescription ??
        'Allow $(PRODUCT_NAME) to use your location to place content in the real world.'
    }
    if (arRequired) {
      const capabilities = new Set(
        configWithInfoPlist.modResults.UIRequiredDeviceCapabilities ?? []
      )
      capabilities.add('arkit')
      configWithInfoPlist.modResults.UIRequiredDeviceCapabilities = [
        ...capabilities,
      ]
    }
    return configWithInfoPlist
  })

  config = withAndroidManifest(config, (configWithManifest) => {
    const manifest = configWithManifest.modResults.manifest
    // ensurePermission (not addPermission) so repeated prebuilds do not
    // declare the camera permission again.
    AndroidConfig.Permissions.ensurePermission(
      configWithManifest.modResults,
      'android.permission.CAMERA'
    )
    if (geospatial || keylessAuth || arcoreApiKey !== undefined) {
      AndroidConfig.Permissions.ensurePermission(
        configWithManifest.modResults,
        'android.permission.INTERNET'
      )
    }
    if (geospatial) {
      // Android 12+ ignores a request for the fine permission alone.
      for (const name of ['ACCESS_COARSE_LOCATION', 'ACCESS_FINE_LOCATION']) {
        AndroidConfig.Permissions.ensurePermission(
          configWithManifest.modResults,
          `android.permission.${name}`
        )
      }
    }

    manifest['uses-feature'] = manifest['uses-feature'] ?? []
    const arFeature = manifest['uses-feature'].find(
      (feature) => feature.$?.['android:name'] === 'android.hardware.camera.ar'
    )
    if (arFeature) {
      arFeature.$['android:required'] = String(arRequired)
    } else {
      manifest['uses-feature'].push({
        $: {
          'android:name': 'android.hardware.camera.ar',
          'android:required': String(arRequired),
        },
      })
    }

    const application = AndroidConfig.Manifest.getMainApplicationOrThrow(
      configWithManifest.modResults
    )
    application['meta-data'] = application['meta-data'] ?? []
    const arMetadata = application['meta-data'].find(
      (item) => item.$?.['android:name'] === 'com.google.ar.core'
    )
    // The library manifest declares this meta-data as "optional"; without
    // tools:replace, "required" here fails the Gradle manifest merge.
    AndroidConfig.Manifest.ensureToolsAvailable(configWithManifest.modResults)
    if (arMetadata) {
      arMetadata.$['android:value'] = arRequired ? 'required' : 'optional'
      arMetadata.$['tools:replace'] = 'android:value'
    } else {
      application['meta-data'].push({
        $: {
          'android:name': 'com.google.ar.core',
          'android:value': arRequired ? 'required' : 'optional',
          'tools:replace': 'android:value',
        },
      })
    }

    // Without the option, a key the app sets itself stays untouched.
    if (arcoreApiKey !== undefined) {
      setMetaData(application, API_KEY_METADATA, arcoreApiKey)
    }

    return configWithManifest
  })

  config = withGradleProperties(config, (configWithProperties) => {
    let properties = configWithProperties.modResults
    properties = setGradleFlag(properties, 'munimXrGeospatial', geospatial)
    properties = setGradleFlag(properties, 'munimXrKeylessAuth', keylessAuth)
    configWithProperties.modResults = properties
    return configWithProperties
  })

  return config
}

module.exports = withMunimXr
module.exports.default = withMunimXr
