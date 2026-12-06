package app.velvet

import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import app.velvet.echo.EchoBridge
import app.velvet.resonance.ResonanceBridge

/**
 * Single activity hosting the Flutter UI. FlutterFragmentActivity is required
 * by the biometric prompt. Privacy defaults: the recents preview is hidden
 * until the Dart side applies the user's stored preference.
 */
@androidx.annotation.OptIn(markerClass = [androidx.media3.common.util.UnstableApi::class])
class MainActivity : FlutterFragmentActivity() {
    private var bridge: PlatformBridge? = null
    private var resonance: ResonanceBridge? = null
    private var echo: EchoBridge? = null
    private var secureWindow = false
    private var recentsHidden = true

    override fun onCreate(savedInstanceState: Bundle?) {
        // Activity-result launchers must be registered before the activity is started.
        bridge = PlatformBridge(this)
        resonance = ResonanceBridge(this)
        echo = EchoBridge(this)
        super.onCreate(savedInstanceState)
        applyWindowPrivacy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        bridge?.attach(flutterEngine)
        resonance?.attach(flutterEngine.dartExecutor.binaryMessenger)
        echo?.attach(flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun onStart() {
        super.onStart()
        resonance?.setVisible(true)
        VelvetCore.get(this).onUiVisibilityChanged(true)
    }

    override fun onStop() {
        resonance?.setVisible(false)
        VelvetCore.get(this).onUiVisibilityChanged(false)
        super.onStop()
    }

    override fun onDestroy() {
        bridge?.detach()
        bridge = null
        resonance?.detach()
        resonance = null
        echo?.detach()
        echo = null
        super.onDestroy()
    }

    /** Blocks screenshots and screen recording of Velvet. */
    fun setSecureWindow(enabled: Boolean) {
        secureWindow = enabled
        applyWindowPrivacy()
    }

    /** Hides Velvet's content in the recent-apps overview. */
    fun setRecentsHidden(enabled: Boolean) {
        recentsHidden = enabled
        applyWindowPrivacy()
    }

    private fun applyWindowPrivacy() {
        // Before Android 13 the only way to hide the recents preview is FLAG_SECURE.
        val needSecureFlag = secureWindow || (recentsHidden && Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU)
        if (needSecureFlag) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            setRecentsScreenshotEnabled(!recentsHidden)
        }
    }
}
