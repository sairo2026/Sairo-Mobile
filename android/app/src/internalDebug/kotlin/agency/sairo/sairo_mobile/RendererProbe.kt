package agency.sairo.sairo_mobile

import android.app.Application
import android.os.Build
import android.webkit.WebView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** 내부 디버그 시험의 최상위 localhost 화면 하나만 대상으로 한다. */
internal class RendererProbe : Application(), ShellTestPlugin {
    override fun register(engine: FlutterEngine, activeView: () -> WebView?) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "agency.sairo.shell.test")
            .setMethodCallHandler { call, result ->
                if (call.method != "terminateLocalRenderer") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val view = activeView()
                if (Build.VERSION.SDK_INT < 29 || view == null ||
                    view.url?.startsWith("http://localhost:3000/") != true
                ) {
                    result.error("no_local_renderer", null, null)
                    return@setMethodCallHandler
                }
                result.success(view.webViewRenderProcess?.terminate() == true)
            }
    }
}
