package ai.usefulapps.smartvoicechat

import android.app.Application
import android.content.Intent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor

class VoiceApplication : Application() {
    private var engine: FlutterEngine? = null
    var host: AndroidVoiceHost? = null
        private set

    fun ensureEngine(): FlutterEngine {
        engine?.let { return it }
        val created = FlutterEngine(this)
        engine = created
        host = AndroidVoiceHost(this, created.dartExecutor.binaryMessenger)
        FlutterEngineCache.getInstance().put(ENGINE_ID, created)
        created.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint.createDefault(),
        )
        return created
    }

    fun emergencyStop() {
        val oldHost = host
        oldHost?.finishActivity()
        oldHost?.dispose()
        host = null
        stopService(Intent(this, VoiceService::class.java))
        FlutterEngineCache.getInstance().remove(ENGINE_ID)
        engine?.destroy()
        engine = null
    }

    companion object {
        const val ENGINE_ID = "smartvoicechat-runtime"
    }
}
