import 'dart:convert';

import 'bridge_message.dart';

/// 네이티브가 승인된 출처의 최상위 문서에만 넣는 통로 이름.
const bridgeObjectName = 'SairoShellNative';

/// 웹이 앱 안에서 열렸는지 구분하는 사용자 에이전트 꼬리표.
String shellUserAgentSuffix({
  required String platform,
  required String version,
}) => 'SairoApp/$version ($platform; shell/${BridgeMessage.version})';

/// 승인된 출처의 최상위 문서가 시작될 때 실행하는 스크립트.
///
/// 하는 일: 로그인·로그아웃 알림 전달, 파일 내려받기, 새 창·인쇄 요청 전달, 뒤로 가기 때 대화상자 닫기.
/// 입력값·쿠키·저장소의 내용은 읽어 보내지 않는다.
String buildShellScript({
  required Uri webOrigin,
  required String platform,
  required String version,
}) {
  final config = jsonEncode({
    'origin': webOrigin.origin,
    'bridge': bridgeObjectName,
    'v': BridgeMessage.version,
    'maxBytes': BridgeMessage.maxFileBytes,
    'app': {
      'platform': platform,
      'version': version,
      'shell': BridgeMessage.version,
    },
  });
  return '($_source)($config);';
}

const _source = r'''
function (config) {
  'use strict';
  if (window.top !== window || window.location.origin !== config.origin) return;
  if (window.__sairoShell) return;

  function channel() {
    if (window[config.bridge]) return window[config.bridge];
    var handlers = window.webkit && window.webkit.messageHandlers;
    return handlers ? handlers[config.bridge] : null;
  }
  function post(name, args) {
    var target = channel();
    if (!target) return false;
    target.postMessage(JSON.stringify({ v: config.v, name: name, args: args || {} }));
    return true;
  }

  Object.defineProperty(window, '__SAIRO_APP__', { value: Object.freeze(config.app) });

  // 웹이 만든 임시 파일 주소와 원본을 짝지어 둔다. 웹이 주소를 해제하면 함께 버린다.
  var blobs = new Map();
  var createUrl = URL.createObjectURL.bind(URL);
  var revokeUrl = URL.revokeObjectURL.bind(URL);
  URL.createObjectURL = function (object) {
    var url = createUrl(object);
    if (object instanceof Blob) blobs.set(url, object);
    return url;
  };
  URL.revokeObjectURL = function (url) {
    blobs.delete(String(url));
    revokeUrl(url);
  };

  var CHUNK = 240000;
  var serial = 0;

  function fail(reason, id) {
    post('download.error', id ? { reason: reason, id: id } : { reason: reason });
  }
  function send(blob, name) {
    if (blob.size > config.maxBytes) return fail('tooLarge');
    serial += 1;
    var id = 'd' + Date.now().toString(36) + serial.toString(36);
    post('download.begin', {
      id: id,
      name: String(name || '').slice(0, 512),
      mime: String(blob.type || '').slice(0, 128),
      size: blob.size,
    });
    var offset = 0;
    var seq = 0;
    function next() {
      if (offset >= blob.size) {
        post('download.end', { id: id });
        return;
      }
      var reader = new FileReader();
      reader.onerror = reader.onabort = function () { fail('read', id); };
      reader.onload = function () {
        var text = String(reader.result);
        post('download.chunk', { id: id, seq: seq, data: text.slice(text.indexOf(',') + 1) });
        seq += 1;
        offset += CHUNK;
        next();
      };
      try { reader.readAsDataURL(blob.slice(offset, offset + CHUNK)); }
      catch (e) { fail('read', id); }
    }
    next();
  }
  // Content-Length가 없거나 압축된 응답도 크기 한도를 읽는 중에 적용한다.
  async function sendResponse(response, name) {
    var length = response.headers.get('content-length');
    if (Number(length) > config.maxBytes) {
      fail('tooLarge');
      if (response.body) await response.body.cancel().catch(function () {});
      return;
    }
    if (!response.body || !response.body.getReader) {
      if (length === null || response.headers.has('content-encoding')) return fail('read');
      return send(await response.blob(), name);
    }
    var reader = response.body.getReader();
    var parts = [], total = 0;
    try {
      for (;;) {
        var chunk = await reader.read();
        if (chunk.done) break;
        total += chunk.value.byteLength;
        if (total > config.maxBytes) {
          fail('tooLarge');
          await reader.cancel().catch(function () {});
          return;
        }
        parts.push(chunk.value);
      }
    } finally {
      reader.releaseLock();
    }
    send(new Blob(parts, { type: response.headers.get('content-type') || '' }), name);
  }
  function fromDataUrl(url) {
    var comma = url.indexOf(',');
    if (comma < 0) return null;
    var head = url.slice(5, comma);
    var body = decodeURIComponent(url.slice(comma + 1));
    if (!/;base64$/i.test(head)) return new Blob([body], { type: head });
    var binary = atob(body);
    var bytes = new Uint8Array(binary.length);
    for (var i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
    return new Blob([bytes], { type: head.replace(/;base64$/i, '') });
  }
  function nameFrom(header) {
    if (!header) return '';
    var extended = /filename\*\s*=\s*(?:UTF-8|utf-8)''([^;]+)/.exec(header);
    if (extended) {
      try { return decodeURIComponent(extended[1].trim()); } catch (e) { /* 아래 값을 쓴다 */ }
    }
    var plain = /filename\s*=\s*(?:"([^"]*)"|([^;]+))/.exec(header);
    return plain ? (plain[1] || plain[2] || '').trim() : '';
  }
  // 앱이 처리한 주소면 true를 돌려준다. 다른 출처의 파일은 앱이 받지 않는다.
  function save(href, name) {
    try {
      if (href.indexOf('blob:') === 0) {
        var kept = blobs.get(href.split('#')[0]);
        if (!kept) { fail('missing'); return true; }
        send(kept, name || kept.name);
        return true;
      }
      if (href.indexOf('data:') === 0) {
        var made = fromDataUrl(href);
        if (made) send(made, name); else fail('read');
        return true;
      }
      var url = new URL(href, window.location.href);
      if (url.origin !== config.origin) return false;
      fetch(url.href, { credentials: 'same-origin', cache: 'no-store' })
        .then(function (response) {
          if (!response.ok) throw new Error('status');
          var fileName = name || nameFrom(response.headers.get('content-disposition')) ||
            decodeURIComponent(url.pathname.split('/').pop() || '');
          return sendResponse(response, fileName);
        })
        .catch(function () { fail('network'); });
      return true;
    } catch (e) {
      fail('read');
      return true;
    }
  }

  function handleAnchor(anchor) {
    var href = anchor.href;
    if (!href) return false;
    if (anchor.hasAttribute('download')) return save(href, anchor.getAttribute('download'));
    var frame = (anchor.getAttribute('target') || '').toLowerCase();
    if (!frame || frame === '_self' || frame === '_top' || frame === '_parent') return false;
    if (href.indexOf('blob:') === 0) return save(href, '');
    if (!/^https?:/i.test(href)) return false;
    return post('window.open', { url: href });
  }
  window.addEventListener('click', function (event) {
    if (event.button !== 0) return;
    var path = event.composedPath ? event.composedPath() : [event.target];
    for (var i = 0; i < path.length; i += 1) {
      var node = path[i];
      if (node instanceof HTMLAnchorElement) {
        if (handleAnchor(node)) event.preventDefault();
        return;
      }
    }
  }, true);
  // 화면에 붙이지 않은 링크를 코드로 누르는 경우(PDF 내려받기)는 위 이벤트가 오지 않는다.
  var clickAnchor = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (!this.isConnected && handleAnchor(this)) return;
    clickAnchor.call(this);
  };

  var openWindow = window.open.bind(window);
  window.open = function (url, target, features) {
    var text = url === undefined || url === null ? '' : String(url);
    if (!text || /^about:/i.test(text)) return openWindow(url, target, features);
    var absolute;
    try { absolute = new URL(text, window.location.href).href; } catch (e) { return null; }
    if (absolute.indexOf('blob:') === 0) { save(absolute, ''); return null; }
    if (!/^https?:/i.test(absolute)) return openWindow(url, target, features);
    post('window.open', { url: absolute });
    return null;
  };
  window.print = function () { post('print'); };

  var lastDialog = null;
  function closeDialog() {
    var found = document.querySelectorAll('dialog[open],[role="dialog"],[role="alertdialog"]');
    var open = [];
    for (var i = 0; i < found.length; i += 1) {
      if (found[i].getClientRects().length > 0) open.push(found[i]);
    }
    if (open.length === 0) { lastDialog = null; return false; }
    var top = open[open.length - 1];
    var active = document.activeElement;
    var event = new KeyboardEvent('keydown', {
      key: 'Escape', code: 'Escape', bubbles: true, cancelable: true,
    });
    (active && top.contains(active) ? active : top).dispatchEvent(event);
    if (event.defaultPrevented) return true;
    if (lastDialog === top) { lastDialog = null; return false; }
    lastDialog = top;
    return true;
  }

  // 현재 문서가 바로 닫히면 다른 문서의 비동기 수신을 기다릴 수 없다.
  var sessionChannelName = 'sairo-session';
  var sessionStorageKey = 'sairo:session-change';
  var storageOnlyKey = sessionStorageKey + ':storage-only';
  var receiverReady = false;
  function acceptedSessionKey(key) {
    // 보낸 창이 채널 전송에 성공해도 받는 창이 채널을 열지 못한 경우가 있다.
    return key === sessionStorageKey || (!receiverReady && key === storageOnlyKey);
  }
  var sentLogout = false;
  var localChange = null;
  function sessionEvent(message) {
    if (!message || message.scope !== 'member' || sentLogout) return false;
    if (message.type === 'signed-out') {
      sentLogout = post('session', { type: 'signed-out' });
      return sentLogout;
    }
    return message.type === 'signed-in' && post('session', { type: 'signed-in' });
  }
  function localSession(type) {
    if (type !== 'signed-in' && type !== 'signed-out') return false;
    // 새 웹의 직접 호출과 구 웹 호환 저장소 쓰기는 같은 동기 실행 중 한 번만 전달한다.
    if (localChange === type) return true;
    if (!sessionEvent({ scope: 'member', type: type })) return false;
    localChange = type;
    Promise.resolve().then(function () { localChange = null; });
    return true;
  }
  function storedSession(value, local) {
    if (typeof value !== 'string' || !value || value.length > 512) return;
    var message = JSON.parse(value);
    if (!message || message.scope !== 'member' || Object.keys(message).length !== 4 ||
        typeof message.source !== 'string' || !/^[a-zA-Z0-9._-]{1,128}$/.test(message.source) ||
        !Number.isSafeInteger(message.at) || message.at <= 0) return;
    if (local) localSession(message.type);
    else sessionEvent(message);
  }
  window.addEventListener('storage', function (event) {
    if (!event.isTrusted || !acceptedSessionKey(event.key)) return;
    try {
      if (event.storageArea !== window.localStorage || new URL(event.url).origin !== config.origin) return;
      storedSession(event.newValue, false);
    } catch (_) { /* 접근할 수 없는 저장소나 잘못된 형식은 무시한다. */ }
  });

  if (typeof BroadcastChannel === 'function') {
    try {
      var Receiver = window.BroadcastChannel;
      var listener = new Receiver(sessionChannelName);
      listener.onmessage = function (event) {
        if (event.isTrusted) sessionEvent(event.data);
      };
      receiverReady = true;
      // 원래 전송이 성공한 뒤 알린다. 다른 채널과 다른 탭의 처리는 그대로 둔다.
      window.BroadcastChannel = new Proxy(Receiver, {
        construct: function (Target, args, NewTarget) {
          var sender = Reflect.construct(Target, args, NewTarget);
          if (sender.name !== sessionChannelName) return sender;
          var publish = sender.postMessage;
          Object.defineProperty(sender, 'postMessage', {
            configurable: true,
            writable: true,
            value: function (message) {
              var result = Reflect.apply(publish, this, arguments);
              if (this === sender && message && message.type === 'signed-out') {
                try { sessionEvent(message); } catch (_) { /* 비동기 수신이 남아 있다 */ }
              }
              return result;
            }
          });
          return sender;
        }
      });
    } catch (_) { /* 채널 생성이 거부돼도 직접 호출 통로를 제공한다. */ }
  }
  if (!receiverReady && window.Storage) {
    // 같은 문서에는 저장소 이벤트가 오지 않는다. 세션 알림 키 이외에는 관여하지 않는다.
    try {
      var storage = window.localStorage;
      var put = window.Storage.prototype.setItem;
      Object.defineProperty(window.Storage.prototype, 'setItem', {
        value: function (key, value) {
          var result = Reflect.apply(put, this, arguments);
          if (this === storage && acceptedSessionKey(key)) {
            try { storedSession(value, true); } catch (_) { /* 원래 쓰기 결과를 유지한다. */ }
          }
          return result;
        }
      });
    } catch (_) { /* 저장소를 쓸 수 없는 환경은 직접 호출만 사용한다. */ }
  }

  Object.defineProperty(window, '__sairoShell', {
    value: Object.freeze({
      save: save,
      closeDialog: closeDialog,
      openSettings: function () { return post('settings.open'); },
      sessionConfirmed: function () {
        if (this !== window.__sairoShell || arguments.length !== 0 || sentLogout) return false;
        return post('session.confirmed');
      },
      sessionExpired: function () {
        if (this !== window.__sairoShell || arguments.length !== 0 || sentLogout) return false;
        return post('session.expired');
      },
      sessionChanged: function (type) {
        if (this !== window.__sairoShell || arguments.length !== 1) return false;
        return localSession(type);
      },
    }),
  });

  var hasPrincipal = false;
  try {
    hasPrincipal = window.localStorage.getItem('sairo:session-principal:member') !== null;
  } catch (e) { /* 저장소가 막혀 있으면 기억한 계정도 없다 */ }
  post('ready', { hasPrincipal: hasPrincipal });
}''';
