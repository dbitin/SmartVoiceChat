package ai.usefulapps.smartvoicechat

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

class AndroidVoiceHost(
    private val application: VoiceApplication,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL)
    private val audio = application.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private var activity = WeakReference<MainActivity>(null)
    private var foreground = false
    private var pendingPrepare: MethodChannel.Result? = null
    private var permissionsResolved = false
    private var pendingStart: MethodChannel.Result? = null
    private var pendingEnd: MethodChannel.Result? = null
    private var focusRequest: AudioFocusRequest? = null
    private var hasFocus = false
    private var prepared = false
    val canStartService get() = pendingStart != null
    var active = false
        private set
    var muted = false
        private set
    var connected = false
        private set

    private val focusListener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change < 0 && active) emit("interrupted")
    }
    private val devices = object : AudioDeviceCallback() {
        override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) {
            if (active && removed.any {
                it.type == AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP ||
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_WIRED_HEADPHONES ||
                    it.type == AudioDeviceInfo.TYPE_USB_HEADSET ||
                    it.type == AudioDeviceInfo.TYPE_BLE_HEADSET
            }) emit("interrupted")
        }
    }

    init {
        channel.setMethodCallHandler(this)
        audio.registerAudioDeviceCallback(devices, Handler(Looper.getMainLooper()))
    }

    fun attach(value: MainActivity) {
        activity = WeakReference(value)
        foreground = true
        if (permissionsResolved) finishPermissions()
    }

    fun pause(value: MainActivity) {
        if (activity.get() === value) foreground = false
    }

    fun detach(value: MainActivity) {
        if (activity.get() === value) {
            foreground = false
            activity.clear()
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> result.success(null)
            "prepare" -> prepare(result)
            "begin" -> begin(result)
            "connected" -> {
                connected = true
                VoiceService.refresh(application)
                result.success(null)
            }
            "setMuted" -> {
                val value = call.arguments as? Boolean
                if (value == null) {
                    result.error("invalid_args", "Expected microphone state.", null)
                } else {
                    muted = value
                    VoiceService.refresh(application)
                    result.success(null)
                }
            }
            "end" -> {
                end(result)
            }
            "completeWindowClose" -> result.success(null)
            "openSystemSettings" -> {
                application.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                        .setData(Uri.fromParts("package", application.packageName, null))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun granted(permission: String): Boolean =
        application.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    private fun prepare(result: MethodChannel.Result) {
        val current = activity.get()
        if (!foreground || current == null) {
            result.error("foreground_required", "Open the app to start voice.", null)
            return
        }
        if (pendingPrepare != null) {
            result.error("busy", "Permission setup is already running.", null)
            return
        }
        val permissions = mutableListOf<String>()
        if (!granted(Manifest.permission.RECORD_AUDIO)) {
            permissions.add(Manifest.permission.RECORD_AUDIO)
        }
        if (Build.VERSION.SDK_INT >= 33 && !granted(Manifest.permission.POST_NOTIFICATIONS)) {
            permissions.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (Build.VERSION.SDK_INT >= 31 && !granted(Manifest.permission.BLUETOOTH_CONNECT)) {
            permissions.add(Manifest.permission.BLUETOOTH_CONNECT)
        }
        pendingPrepare = result
        if (permissions.isEmpty()) {
            permissionsResolved = true
            finishPermissions()
        } else {
            permissionsResolved = false
            current.requestPermissions(permissions.toTypedArray(), PERMISSION_REQUEST)
        }
    }

    fun permissionsReturned() {
        permissionsResolved = true
        if (foreground) finishPermissions()
    }

    private fun finishPermissions() {
        val result = pendingPrepare ?: return
        pendingPrepare = null
        permissionsResolved = false
        if (!granted(Manifest.permission.RECORD_AUDIO)) {
            result.error("microphone_required", "Microphone permission is required.", null)
        } else if (!VoiceService.notificationsAvailable(application)) {
            result.error("notifications_required", "Background controls need notifications.", null)
        } else {
            if (Build.VERSION.SDK_INT >= 31 && !granted(Manifest.permission.BLUETOOTH_CONNECT)) {
                emit("bluetoothUnavailable")
            }
            prepared = true
            result.success(null)
        }
    }

    @Suppress("DEPRECATION")
    private fun acquireFocus(): Boolean {
        val status = if (Build.VERSION.SDK_INT >= 26) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setOnAudioFocusChangeListener(focusListener)
                .build()
            focusRequest = request
            audio.requestAudioFocus(request)
        } else {
            audio.requestAudioFocus(
                focusListener,
                AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT,
            )
        }
        hasFocus = status == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        return hasFocus
    }

    private fun begin(result: MethodChannel.Result) {
        if (!foreground || activity.get() == null) {
            result.error("foreground_required", "Open the app to start voice.", null)
            return
        }
        if (!granted(Manifest.permission.RECORD_AUDIO)) {
            result.error("microphone_required", "Microphone permission is required.", null)
            return
        }
        if (active || pendingStart != null || pendingEnd != null) {
            result.error("busy", "A background voice host is already running.", null)
            return
        }
        if (!acquireFocus()) {
            result.error("audio_focus", "Another audio session has priority.", null)
            return
        }
        pendingStart = result
        try {
            val intent = Intent(application, VoiceService::class.java).setAction(VoiceService.START)
            if (Build.VERSION.SDK_INT >= 26) {
                application.startForegroundService(intent)
            } else {
                application.startService(intent)
            }
        } catch (error: SecurityException) {
            startFailed()
        } catch (error: IllegalStateException) {
            startFailed()
        }
    }

    fun serviceStarted() {
        if (pendingStart == null) {
            application.stopService(Intent(application, VoiceService::class.java))
            return
        }
        active = true
        connected = false
        muted = false
        pendingStart?.success(null)
        pendingStart = null
    }

    fun startFailed() {
        pendingStart?.error("audio_service", "Background voice could not start.", null)
        pendingStart = null
        releaseFocus()
    }

    fun serviceStopped() {
        val unexpected = active
        active = false
        releaseFocus()
        pendingEnd?.success(null)
        pendingEnd = null
        if (unexpected) emit("hostLost")
    }

    @Suppress("DEPRECATION")
    private fun releaseFocus() {
        if (hasFocus) {
            if (Build.VERSION.SDK_INT >= 26) {
                focusRequest?.let { audio.abandonAudioFocusRequest(it) }
            } else {
                audio.abandonAudioFocus(focusListener)
            }
        }
        hasFocus = false
        focusRequest = null
    }

    private fun end(result: MethodChannel.Result? = null) {
        if (pendingEnd != null) {
            result?.error("busy", "The previous audio service is still stopping.", null)
            return
        }
        val resetMode = prepared || active || hasFocus
        active = false
        prepared = false
        connected = false
        pendingPrepare?.error("cancelled", "Voice setup was cancelled.", null)
        pendingPrepare = null
        pendingStart?.error("cancelled", "Voice setup was cancelled.", null)
        pendingStart = null
        permissionsResolved = false
        releaseFocus()
        if (resetMode) audio.mode = AudioManager.MODE_NORMAL
        pendingEnd = result
        if (!application.stopService(Intent(application, VoiceService::class.java))) {
            pendingEnd?.success(null)
            pendingEnd = null
        }
    }

    fun emit(event: String) {
        channel.invokeMethod("event", event)
    }

    fun finishActivity() {
        activity.get()?.finishAndRemoveTask()
    }

    fun dispose() {
        end()
        audio.unregisterAudioDeviceCallback(devices)
        channel.setMethodCallHandler(null)
        activity.clear()
    }

    companion object {
        const val PERMISSION_REQUEST = 5371
        const val CHANNEL = "ai.usefulapps.smartvoicechat/background_audio"
    }
}
