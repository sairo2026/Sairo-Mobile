package agency.sairo.sairo_mobile

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.print.PrintAttributes
import android.print.PrintManager
import android.provider.MediaStore
import android.provider.Settings
import android.webkit.CookieManager
import android.webkit.MimeTypeMap
import android.webkit.WebSettings
import android.webkit.WebStorage
import android.webkit.WebView
import androidx.core.content.FileProvider
import androidx.webkit.WebMessageCompat
import androidx.webkit.WebStorageCompat
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import java.io.File
import java.net.URISyntaxException
import java.util.concurrent.Executors

// internalDebug 소스 세트에서만 구현한다. 웹의 메시지 통로와는 분리한다.
internal interface ShellTestPlugin {
    fun register(engine: FlutterEngine, activeView: () -> WebView?)
}

/**
 * 웹 화면에 보안 설정과 메시지 통로를 붙이고, 파일 선택·저장·앱 실행처럼 웹이 할 수 없는 일을 맡는다.
 * 주소·메시지·파일 이름을 기록(log)하지 않는다.
 */
class ShellBridge(private val activity: Activity, private val engine: FlutterEngine) :
    MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val views = mutableMapOf<Long, WebView>()
    private var initialLink: String? = null
    private var started = false
    private var pendingPick: MethodChannel.Result? = null
    private var pendingCamera: Pair<File, Uri>? = null
    private var pendingSave: Pair<File, MethodChannel.Result>? = null

    private val shellDir: File
        get() = File(activity.cacheDir, "shell").apply { mkdirs() }

    init {
        channel.setMethodCallHandler(this)
        (activity.application as? ShellTestPlugin)?.register(engine) { views.values.singleOrNull() }
        val debuggable = activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0
        WebView.setWebContentsDebuggingEnabled(debuggable)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pendingPick?.success(emptyList<String>())
        pendingPick = null
        pendingSave?.second?.success(false)
        pendingSave = null
        views.clear()
        worker.shutdown()
    }

    // ---- 앱 링크 ----

    fun onLaunch(intent: Intent?) {
        initialLink = linkFrom(intent)
    }

    fun onNewLink(intent: Intent) {
        val link = linkFrom(intent) ?: return
        // 버전 확인 중이면 웹 화면이 준비된 뒤 처음 링크로 가져간다.
        if (started) channel.invokeMethod("link", mapOf("url" to link)) else initialLink = link
    }

    private fun linkFrom(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        // 최근 앱 목록에서 다시 열면 예전 링크가 그대로 온다. 이미 처리한 링크는 다시 열지 않는다.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return null
        return intent.dataString
    }

    // ---- 호출 ----

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "attach" -> attach(call, result)
            "detach" -> {
                views.remove(call.viewId())
                result.success(null)
            }
            "clearWebData" -> clearWebData(result)
            "temporaryDirectory" -> result.success(shellDir.path)
            "clearTemporaryFiles" -> {
                if (File(activity.cacheDir, "shell").deleteRecursively()) {
                    result.success(null)
                } else {
                    result.error("clear_failed", null, null)
                }
            }
            "saveFile" -> saveFile(call, result)
            "shareFile" -> shareFile(call, result)
            "pickFiles" -> pickFiles(call, result)
            "openIntent" -> result.success(openIntent(call.argument<String>("url").orEmpty()))
            "openSettings" -> {
                activity.startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", activity.packageName, null),
                    ),
                )
                result.success(null)
            }
            "printPage" -> printPage(call, result)
            "takeInitialLink" -> {
                started = true
                result.success(initialLink)
                initialLink = null
            }
            else -> result.notImplemented()
        }
    }

    private fun MethodCall.viewId(): Long = (argument<Number>("viewId") ?: -1).toLong()

    private fun attach(call: MethodCall, result: MethodChannel.Result) {
        val id = call.viewId()
        val webView = WebViewFlutterAndroidExternalApi.getWebView(engine, id)
        val origin = call.argument<String>("origin")
        val script = call.argument<String>("script")
        val bridgeName = call.argument<String>("bridgeName")
        if (webView == null || origin == null || script == null || bridgeName == null) {
            result.error("attach_failed", null, null)
            return
        }
        webView.settings.apply {
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setGeolocationEnabled(false)
        }
        CookieManager.getInstance().setAcceptCookie(true)
        // 플러그인의 내려받기 처리는 같은 주소를 다시 열기만 한다. 앱이 직접 받도록 바꾼다.
        webView.setDownloadListener { url, _, _, _, _ ->
            channel.invokeMethod("download", mapOf("viewId" to id, "url" to url))
        }
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        ) {
            result.success(false)
            return
        }
        if (WebViewFeature.isFeatureSupported(WebViewFeature.GET_WEB_VIEW_CLIENT)) {
            val plugin = WebViewCompat.getWebViewClient(webView)
            webView.webViewClient = ShellWebViewClient(
                plugin,
                onFrameNavigation = { url ->
                    channel.invokeMethod("frameNavigation", mapOf("viewId" to id, "url" to url))
                },
                onProcessGone = {
                    views.remove(id)
                    channel.invokeMethod("processGone", mapOf("viewId" to id))
                },
            )
        }
        val origins = setOf(origin)
        WebViewCompat.addWebMessageListener(webView, bridgeName, origins) { _, message, source, isMainFrame, _ ->
            if (!isMainFrame || source.toString() != origin) return@addWebMessageListener
            if (message.type != WebMessageCompat.TYPE_STRING) return@addWebMessageListener
            val data = message.data ?: return@addWebMessageListener
            if (data.length > MAX_MESSAGE) return@addWebMessageListener
            channel.invokeMethod(
                "message",
                mapOf(
                    "viewId" to id,
                    "data" to data,
                    "origin" to source.toString(),
                    "isMainFrame" to isMainFrame,
                ),
            )
        }
        WebViewCompat.addDocumentStartJavaScript(webView, script, origins)
        views[id] = webView
        result.success(true)
    }

    private fun clearWebData(result: MethodChannel.Result) {
        // HTTP 캐시는 앱 전체가 함께 쓰지만 WebView를 통해서만 지울 수 있다.
        WebView(activity).apply {
            clearCache(true)
            destroy()
        }
        WebStorage.getInstance().deleteAllData()
        CookieManager.getInstance().removeAllCookies {
            CookieManager.getInstance().flush()
            if (WebViewFeature.isFeatureSupported(WebViewFeature.DELETE_BROWSING_DATA)) {
                // 서비스 워커와 캐시 저장소까지 지운다.
                WebStorageCompat.deleteBrowsingData(WebStorage.getInstance()) {
                    result.success(null)
                }
            } else {
                result.success(null)
            }
        }
    }

    private fun printPage(call: MethodCall, result: MethodChannel.Result) {
        val webView = views[call.viewId()]
        val printer = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
        if (webView == null || printer == null) {
            result.error("print_failed", null, null)
            return
        }
        printer.print(PRINT_JOB, webView.createPrintDocumentAdapter(PRINT_JOB), PrintAttributes.Builder().build())
        result.success(null)
    }

    // ---- 다른 앱 ----

    /** Dart가 허용 목록으로 판정한 intent 주소만 온다. 특정 화면 지정과 권한 전달은 여기서 다시 없앤다. */
    private fun openIntent(url: String): Boolean {
        val intent = try {
            Intent.parseUri(url, Intent.URI_INTENT_SCHEME)
        } catch (_: URISyntaxException) {
            return false
        }
        // 로그인용 앱만 허용한다. 해석된 패키지와 스킴도 여기서 다시 확인한다.
        val app = "com.kakao.talk"
        val scheme = intent.scheme?.lowercase()
        if (intent.`package` != null && intent.`package` != app) return false
        if (scheme == null && intent.`package` != app) return false
        if (scheme != null && scheme !in setOf("kakaotalk", "kakaolink", "kakaokompassauth")) return false
        intent.setPackage(app)
        intent.component = null
        intent.selector = null
        intent.clipData = null
        intent.flags = Intent.FLAG_ACTIVITY_NEW_TASK
        intent.addCategory(Intent.CATEGORY_BROWSABLE)
        intent.removeExtra("browser_fallback_url")
        return try {
            activity.startActivity(intent)
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    // ---- 파일 저장·공유 ----

    /** 앱 임시 폴더 안의 파일만 다룬다. */
    private fun ownFile(path: String?): File? {
        val file = File(path ?: return null).canonicalFile
        return file.takeIf { it.isFile && it.path.startsWith(shellDir.canonicalPath + File.separator) }
    }

    private fun uriFor(file: File): Uri =
        FileProvider.getUriForFile(activity, "${activity.packageName}.shellfiles", file)

    private fun saveFile(call: MethodCall, result: MethodChannel.Result) {
        val file = ownFile(call.argument("path"))
        if (file == null || pendingSave != null) {
            result.error("save_failed", null, null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(call.argument<String>("mime") ?: "application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name") ?: file.name)
        pendingSave = file to result
        start(intent, REQUEST_SAVE) {
            pendingSave = null
            result.error("save_failed", null, null)
        }
    }

    private fun finishSave(target: Uri?) {
        val (file, result) = pendingSave ?: return
        pendingSave = null
        if (target == null) {
            result.success(false)
            return
        }
        worker.execute {
            val copied = runCatching {
                activity.contentResolver.openOutputStream(target, "w")!!.use { output ->
                    file.inputStream().use { it.copyTo(output) }
                }
            }.isSuccess
            if (copied) file.delete()
            main.post {
                if (copied) result.success(true) else result.error("save_failed", null, null)
            }
        }
    }

    private fun shareFile(call: MethodCall, result: MethodChannel.Result) {
        val file = ownFile(call.argument("path"))
        if (file == null) {
            result.error("share_failed", null, null)
            return
        }
        val send = Intent(Intent.ACTION_SEND)
            .setType(call.argument<String>("mime") ?: "application/octet-stream")
            .putExtra(Intent.EXTRA_STREAM, uriFor(file))
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = android.content.ClipData.newRawUri(null, uriFor(file))
        activity.startActivity(Intent.createChooser(send, null))
        result.success(null)
    }

    // ---- 파일 선택 ----

    private fun pickFiles(call: MethodCall, result: MethodChannel.Result) {
        if (pendingPick != null) {
            result.error("busy", null, null)
            return
        }
        val accept = call.argument<List<String>>("accept").orEmpty()
        val multiple = call.argument<Boolean>("multiple") == true
        val types = mimeTypes(accept)
        val camera = if (types.isEmpty() || types.any { it.startsWith("image/") }) cameraIntent() else null
        val intent = if (call.argument<Boolean>("capture") == true && camera != null) {
            camera
        } else {
            val documents = Intent(Intent.ACTION_GET_CONTENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType(types.singleOrNull() ?: "*/*")
                .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            if (types.size > 1) documents.putExtra(Intent.EXTRA_MIME_TYPES, types.toTypedArray())
            Intent.createChooser(documents, null).apply {
                if (camera != null) putExtra(Intent.EXTRA_INITIAL_INTENTS, arrayOf(camera))
            }
        }
        pendingPick = result
        start(intent, REQUEST_PICK) {
            pendingPick = null
            pendingCamera = null
            result.error("pick_failed", null, null)
        }
    }

    /** 카메라 앱에 촬영을 맡긴다. 앱이 카메라 권한을 갖지 않으므로 권한 거절 상태가 생기지 않는다. */
    private fun cameraIntent(): Intent? {
        if (!activity.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) return null
        val intent = Intent(MediaStore.ACTION_IMAGE_CAPTURE)
        if (intent.resolveActivity(activity.packageManager) == null) return null
        val folder = File(shellDir, "camera").apply { mkdirs() }
        val file = File.createTempFile("photo-", ".jpg", folder)
        val uri = uriFor(file)
        pendingCamera = file to uri
        return intent
            .putExtra(MediaStore.EXTRA_OUTPUT, uri)
            .addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            .apply { clipData = android.content.ClipData.newRawUri(null, uri) }
    }

    /** 확장자와 형식을 섞어 쓴 accept 값을 MIME 형식으로 바꾼다. 모르는 값이 있으면 제한하지 않는다. */
    private fun mimeTypes(accept: List<String>): Set<String> {
        val types = linkedSetOf<String>()
        for (token in accept.flatMap { it.split(',') }.map { it.trim().lowercase() }) {
            when {
                token.isEmpty() -> continue
                token == ".csv" || token == "text/csv" -> types += CSV_TYPES
                token.startsWith(".") ->
                    types += MimeTypeMap.getSingleton().getMimeTypeFromExtension(token.drop(1)) ?: return emptySet()
                token.contains('/') -> types += token
                else -> return emptySet()
            }
        }
        return types
    }

    private fun finishPick(resultCode: Int, data: Intent?) {
        val result = pendingPick ?: return
        val camera = pendingCamera
        pendingPick = null
        pendingCamera = null
        val picked = mutableListOf<String>()
        if (resultCode == Activity.RESULT_OK) {
            val clip = data?.clipData
            if (clip != null) {
                for (index in 0 until clip.itemCount) clip.getItemAt(index).uri?.let { picked += it.toString() }
            } else {
                data?.data?.let { picked += it.toString() }
            }
            if (picked.isEmpty() && camera != null && camera.first.length() > 0) {
                picked += camera.second.toString()
            }
        }
        // 다른 앱이 이 앱의 비공개 파일을 고른 것처럼 돌려주지 못하게 content 주소만 받는다.
        val usable = picked.filter {
            val uri = Uri.parse(it)
            uri.scheme == "content" &&
                (uri.authority != "${activity.packageName}.shellfiles" || it == camera?.second.toString())
        }
        if (camera != null && usable.none { it == camera.second.toString() }) camera.first.delete()
        result.success(usable)
    }

    private fun start(intent: Intent, code: Int, onFailure: () -> Unit) {
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(intent, code)
        } catch (_: ActivityNotFoundException) {
            onFailure()
        } catch (_: SecurityException) {
            onFailure()
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            REQUEST_PICK -> finishPick(resultCode, data)
            REQUEST_SAVE -> finishSave(if (resultCode == Activity.RESULT_OK) data?.data else null)
            else -> return false
        }
        return true
    }

    private companion object {
        const val CHANNEL = "agency.sairo.shell"
        const val MAX_MESSAGE = 400_000
        const val PRINT_JOB = "사이로"
        const val REQUEST_PICK = 0x5A01
        const val REQUEST_SAVE = 0x5A02
        val CSV_TYPES = listOf(
            "text/csv",
            "text/comma-separated-values",
            "application/csv",
            "application/vnd.ms-excel",
            "text/plain",
        )
    }
}
