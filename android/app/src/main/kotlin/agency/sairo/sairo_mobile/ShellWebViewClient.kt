package agency.sairo.sairo_mobile

import android.graphics.Bitmap
import android.net.http.SslError
import android.os.Message
import android.view.KeyEvent
import android.webkit.ClientCertRequest
import android.webkit.HttpAuthHandler
import android.webkit.RenderProcessGoneDetail
import android.webkit.SafeBrowsingResponse
import android.webkit.SslErrorHandler
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.annotation.RequiresApi

/**
 * webview_flutter의 처리는 그대로 넘기고 두 가지만 더한다.
 *
 * 1. 하위 프레임이 카드사 앱(intent: 등)을 열려는 이동. 플러그인은 이 이동을 처리하지 않아
 *    프레임이 오류 화면으로 바뀌고 앱도 열리지 않는다. 토스페이먼츠 문서도 이 문제를 경고한다.
 *    https://docs.tosspayments.com/guides/v2/webview
 * 2. 웹 화면 프로세스 종료. 처리하지 않으면 Android가 앱 전체를 끝낸다.
 */
class ShellWebViewClient(
    private val plugin: WebViewClient,
    private val onFrameNavigation: (String) -> Unit,
    private val onProcessGone: () -> Unit,
) : WebViewClient() {

    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
        if (!request.isForMainFrame && request.url.scheme?.lowercase() !in FRAME_SCHEMES) {
            onFrameNavigation(request.url.toString())
            return true
        }
        return plugin.shouldOverrideUrlLoading(view, request)
    }

    @RequiresApi(26)
    override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
        onProcessGone()
        return true
    }

    override fun onPageStarted(view: WebView, url: String, favicon: Bitmap?) =
        plugin.onPageStarted(view, url, favicon)

    override fun onPageFinished(view: WebView, url: String) = plugin.onPageFinished(view, url)

    override fun onPageCommitVisible(view: WebView, url: String) =
        plugin.onPageCommitVisible(view, url)

    override fun onLoadResource(view: WebView, url: String) = plugin.onLoadResource(view, url)

    override fun doUpdateVisitedHistory(view: WebView, url: String, isReload: Boolean) =
        plugin.doUpdateVisitedHistory(view, url, isReload)

    override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) =
        plugin.onReceivedError(view, request, error)

    override fun onReceivedHttpError(
        view: WebView,
        request: WebResourceRequest,
        errorResponse: WebResourceResponse,
    ) = plugin.onReceivedHttpError(view, request, errorResponse)

    override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) =
        plugin.onReceivedSslError(view, handler, error)

    override fun onReceivedClientCertRequest(view: WebView, request: ClientCertRequest) =
        plugin.onReceivedClientCertRequest(view, request)

    override fun onReceivedHttpAuthRequest(
        view: WebView,
        handler: HttpAuthHandler,
        host: String,
        realm: String,
    ) = plugin.onReceivedHttpAuthRequest(view, handler, host, realm)

    override fun onReceivedLoginRequest(view: WebView, realm: String, account: String?, args: String) =
        plugin.onReceivedLoginRequest(view, realm, account, args)

    override fun onFormResubmission(view: WebView, dontResend: Message, resend: Message) =
        plugin.onFormResubmission(view, dontResend, resend)

    override fun shouldInterceptRequest(
        view: WebView,
        request: WebResourceRequest,
    ): WebResourceResponse? = plugin.shouldInterceptRequest(view, request)

    @RequiresApi(27)
    override fun onSafeBrowsingHit(
        view: WebView,
        request: WebResourceRequest,
        threatType: Int,
        callback: SafeBrowsingResponse,
    ) = plugin.onSafeBrowsingHit(view, request, threatType, callback)

    override fun shouldOverrideKeyEvent(view: WebView, event: KeyEvent): Boolean =
        plugin.shouldOverrideKeyEvent(view, event)

    override fun onUnhandledKeyEvent(view: WebView, event: KeyEvent) =
        plugin.onUnhandledKeyEvent(view, event)

    override fun onScaleChanged(view: WebView, oldScale: Float, newScale: Float) =
        plugin.onScaleChanged(view, oldScale, newScale)

    private companion object {
        /** 프레임 안에서 그대로 열리는 스킴. 나머지는 다른 앱을 여는 주소로 보고 Dart가 판정한다. */
        val FRAME_SCHEMES = setOf("http", "https", "about", "data", "blob", "javascript")
    }
}
