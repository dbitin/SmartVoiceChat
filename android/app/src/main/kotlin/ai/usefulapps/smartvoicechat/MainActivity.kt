package ai.usefulapps.smartvoicechat

import android.content.Context
import android.media.AudioManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val voiceApplication get() = application as VoiceApplication

    override fun provideFlutterEngine(context: Context): FlutterEngine =
        voiceApplication.ensureEngine()

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onResume() {
        super.onResume()
        volumeControlStream = AudioManager.STREAM_MUSIC
        voiceApplication.host?.attach(this)
    }

    override fun onPause() {
        voiceApplication.host?.pause(this)
        super.onPause()
    }

    override fun onDestroy() {
        voiceApplication.host?.detach(this)
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == AndroidVoiceHost.PERMISSION_REQUEST) {
            voiceApplication.host?.permissionsReturned()
        }
    }
}
