# 웹 화면을 여는 앱: 기능 대조와 운영 기준

2026-12-29 작성. 웹은 `Sairo-FE` main `6eac78ab`, 앱은 `Sairo-Mobile` main `e95d13d`의 코드를 비교했습니다. 표의 "코드로 확인"은 화면과 경로가 있다는 뜻이며, 실제 계정으로 같은 결과가 나오는지 시험했다는 뜻이 아닙니다.

## 구성

- 앱의 기본 화면은 승인된 웹을 여는 WebView입니다. 정식 앱은 `https://app.sairo.agency`만 엽니다. 이 주소는 `lib/shell/app_environment.dart`에 고정되어 있고 빌드 인자로 바꿀 수 없습니다.
- 기존 네이티브 화면은 지우지 않았습니다. `--dart-define=APP_ENTRY=native`와 `API_BASE_URL`을 넣으면 이전 화면으로 시작합니다.
- 두 화면은 로그인 정보를 공유하지 않습니다. 네이티브 화면에서 로그인한 상태가 웹으로 넘어가지 않습니다.

## 기존 기능과 웹 기능

| 기존 네이티브 기능 | 웹 | 결정 | 네이티브 코드를 지우기 전에 확인할 것 |
|---|---|---|---|
| 이메일 로그인·세션 복귀 | `/login`, 세션 쿠키 | 웹으로 대체 | 실제 기기에서 앱을 강제 종료한 뒤 로그인 유지, 만료 뒤 재로그인 |
| 이메일 가입·비밀번호 재설정 | `/signup`, `/password/*` | 웹으로 대체 | 메일 링크가 앱으로 열리는지(앱 링크 등록 뒤), 메일 앱 내장 브라우저에서 열 때의 동작 |
| 카카오 로그인 | 네이티브에 없음, 웹에 있음 | 웹 사용 | 카카오톡 설치·미설치 기기에서 로그인과 취소 |
| 홈·오늘 일정·달력 | `/home` | 웹으로 대체, 네이티브 유지 | 같은 계정·같은 날짜의 일정 건수와 시각, 권한별로 보이는 범위 |
| 고객 목록·검색·상세·등록·수정 | `/customers/*` | 웹으로 대체, 네이티브 유지 | 한글 입력 중 검색, 두 기기에서 동시에 수정할 때의 충돌 안내 |
| 고객에게 전화 | 웹의 전화 링크(`tel:`) | 웹 링크를 앱이 기기 전화 앱으로 연결 | 실제 기기에서 번호가 채워지고 자동으로 걸리지 않는지 |
| 매물 목록·검색·상세·등록·수정, 주소·건축물 조회 | `/properties/*` | 웹으로 대체, 네이티브 유지 | 임시저장, 주소 선택 뒤 건축물 조회 결과 |
| 매물 사진 보기·추가 | 매물 상세의 사진 영역 | 웹으로 대체, 네이티브 유지 | 여러 장 선택, 촬영, HEIC 사진, 큰 사진, 업로드 중 화면 전환 |
| 업무 생성·담당자·공동 담당·회수·완료 | `/tasks` | 웹으로 대체, 네이티브 유지 | 배정 회수와 공동 담당이 웹에서도 같은 조건으로 보이는지 |
| 방문 조율 조회 | `/coordinations/*` | 웹으로 대체(웹 기능이 더 많음) | 권한별 표시 |
| 알림함 | `/notifications` | 웹으로 대체 | 읽음 처리. 푸시 알림은 두 화면 모두 없음 |
| 계약 검색·상세 | `/contracts/*` | 웹으로 대체(웹 기능이 더 많음) | 서류 열기(저장소 주소는 기본 브라우저로 열림) |
| 구독 상태 조회 | `/billing/*` | 웹으로 대체 | 카드 등록과 결제는 아래 "토스" 참고 |
| 내 개인정보 요청 | `/privacy-requests/*` | 웹으로 대체 | 없음 |
| 사무소 참여·직원 참여 관리 | `/office/*`, `/members/*` | 웹으로 대체 | 승인 직후 화면 갱신 |
| 필수 업데이트 안내 | 웹에 없음 | **네이티브 유지**(웹 화면 앞에서 확인) | 지우지 않음 |
| 파일 저장·공유, 인쇄, 앱 실행 | 웹만으로는 앱 안에서 동작하지 않음 | **네이티브로 새로 제공** | 지우지 않음 |

네이티브 코드는 위 확인을 실제 기기에서 마치고, 정식 앱에서 문제가 없다고 결정한 뒤 별도 PR로 지웁니다.

## 빌드 설정

| | 정식 `production` | 시험 `internal` |
|---|---|---|
| Android 앱 ID | `agency.sairo.sairo_mobile` | `agency.sairo.sairo_mobile.internal` |
| iOS 번들 ID | `agency.sairo.sairoMobile` | `agency.sairo.sairoMobile.internal` |
| 이름 | 사이로 | 사이로 시험 |
| 웹 주소 | 코드에 고정 | `WEB_ORIGIN` 필수. 운영 호스트를 넣으면 시작하지 않음 |
| 앱 링크 | `app.sairo.agency` | 없음 |
| 서명 | 업로드 키 필요(없으면 빌드 중단) | Android는 디버그 서명 |

- `API_BASE_URL`은 웹 화면에서는 앱 버전 정책 조회에만 씁니다. 넣지 않으면 웹 주소의 `/api`를 씁니다. 정식 앱의 별도 API는 `https://api.sairo.agency`만 허용합니다. 시험 빌드의 웹과 API에는 `https://trial.sairo.agency`만 허용하며 운영 서버 설정을 거절합니다. 시험 도메인의 실제 격리 여부는 연결 전에 별도 확인합니다.
- 같은 기기의 평문 주소(`http://localhost`, `http://127.0.0.1`)는 `internal`의 디버그 빌드에서만 열립니다. 정식 flavor와 모든 릴리스 빌드는 거부합니다.
- 정식 flavor라도 디버그·프로파일 빌드는 시험 빌드로 취급해 운영 주소를 거부합니다.
- 서명 없는 확인용 빌드는 `ORG_GRADLE_PROJECT_sairoUnsignedRelease=true`를 넣었을 때만 만들어집니다. 설치하거나 스토어에 올릴 수 없습니다.

```
flutter build appbundle --release --flavor production
flutter build ipa --release --flavor production
flutter build apk --release --flavor internal --dart-define=WEB_ORIGIN=https://<시험 주소>
```

## 주소 처리

| 주소 | 처리 |
|---|---|
| 승인된 웹 출처(스킴·호스트·포트가 모두 같음) | 앱 안에서 엶 |
| `kauth.kakao.com`, `accounts.kakao.com`, `*.tosspayments.com`(안내·관리 사이트 제외) | 앱 안에서 열되 앱 기능은 연결하지 않음 |
| 그 밖의 HTTPS | 기본 브라우저 |
| 동일 원점의 로컬 시험 이외 HTTP | 차단 |
| 전화·문자·메일·스토어 | 해당 앱 |
| 카카오·토스·카드사·은행 앱 | `lib/shell/app_schemes.dart` 목록에 있을 때만. 없으면 대체 주소, 그다음 스토어 안내 |
| `file:`, `content:`, `javascript:`, 목록에 없는 스킴 | 열지 않음 |

### 카드 결제 중의 이동

토스 결제창은 카드사 화면으로 이동할 수 있습니다. 토스는 카드사 주소 목록을 공개하지 않고, 공식 WebView 예제는 http(s) 이동을 모두 WebView 안에서 엽니다. 그래서 결제하는 동안에만 범위를 넓힙니다.

- 시작: 사이로의 `/billing` 화면에서 최상위 화면이 토스 결제창으로 이동할 때만 시작합니다.
- 허용: 최상위 화면의 `https`(443 포트, 도메인 이름) 이동만 앱 안에서 잇습니다. 평문, IP 주소, 사이로의 다른 하위 도메인, 스토어, 목록에 없는 앱 주소의 처리는 그대로입니다.
- 끝: 결과와 관계없이 사이로 화면으로 돌아오거나 15분이 지나거나 WebView를 새로 만들면 끝나고, 위 표의 규칙으로 돌아갑니다.
- 앱 통로는 이 동안에도 승인된 출처의 최상위 화면에서만 동작합니다. Android는 다른 출처에 통로를 만들지 않습니다. iOS는 WKWebView 특성상 통로 이름이 다른 화면에서도 보이지만, 네이티브가 보낸 화면의 출처와 최상위 여부를 확인해 버립니다.
- 사이로 밖의 화면이 앱 안에 열려 있으면 실제 호스트와 `사이로로 돌아가기` 단추를 위에 보여 줍니다. 앱에는 주소창이 없기 때문입니다.
- 결제 성공 여부는 앱이 판단하지 않습니다. 돌아온 웹 화면이 서버에 확인합니다.

인증서 오류는 항상 중단하며 계속 진행하는 선택지를 주지 않습니다. 평문 연결과 혼합 콘텐츠는 막습니다. 릴리스 빌드에서는 WebView 원격 디버깅이 꺼집니다.

## 웹과 앱 사이의 통로

승인된 출처의 최상위 문서만 앱에 메시지를 보낼 수 있습니다. Android는 `WebViewCompat.addWebMessageListener`의 출처 목록, iOS는 `WKScriptMessage.frameInfo`로 보낸 문서를 확인하고, Dart에서 출처·이름·인자·길이를 다시 확인합니다. 토큰과 계정 정보는 주고받지 않습니다.

| 이름 | 내용 |
|---|---|
| `ready` | 이전에 로그인한 기록이 있는지(참·거짓) |
| `session` | `signed-in` 또는 `signed-out` |
| `window.open`, `print`, `settings.open` | 새 창, 인쇄, 앱 설정 열기 |
| `download.*` | 파일을 나눠 전달. 파일당 50MB, 동시에 2개까지 |

## 로그인과 계정 자료

- 쿠키는 WebView가 관리하고 앱을 다시 켜도 유지됩니다.
- 웹이 `sairo-session` 채널로 로그아웃을 알리면 앱은 화면을 가린 뒤 푸시 등록, 쿠키, 저장소, 캐시, 서비스 워커, 받은 파일, 최근 메뉴 기록을 지우고 새 WebView에서 로그인 화면을 엽니다. 하나라도 지우지 못하면 웹을 다시 열지 않고 재시도를 요구합니다.
- 로그아웃 없이 다른 계정으로 로그인하면 방문 기록과 메모리에 남은 화면, 캐시, 받은 파일을 버리고 새 WebView를 만듭니다. 새 계정의 쿠키는 남깁니다.
- 앱이 기기에 저장하는 것은 메뉴 이름(예: `customers`)과 시각뿐입니다. 30분 안에 다시 켜면 그 메뉴를 엽니다. 고객·매물 번호는 저장하지 않습니다.
- 운영자(`/ops`) 로그아웃도 같은 신호를 쓰므로 같은 앱 안의 중개사 로그인도 함께 지워집니다.

## 카카오·토스 공식 문서

- 카카오: WebView에서 카카오 로그인을 쓸 수 있으며, 앱이 `intent:` 주소와 대체 주소, 새 창, `com.kakao.talk` 패키지 조회를 처리해야 합니다. https://developers.kakao.com/docs/ko/javascript/hybrid (2026-12-29 확인)
- 토스페이먼츠: WebView에서 결제창을 쓸 수 있으며, 앱이 카드사·은행 앱 주소를 처리해야 합니다. https://docs.tosspayments.com/guides/v2/webview (2026-12-29 확인)
- 같은 문서는 `webview_flutter_android` 3.16.0 이후 버전에서 일부 카드 앱이 열리지 않는다고 경고합니다. 이 플러그인이 하위 프레임의 앱 실행 주소를 처리하지 않기 때문입니다. 버전을 낮추지 않고 `ShellWebViewClient.kt`가 하위 프레임의 앱 주소를 받아 같은 목록으로 판정합니다.
- 토스 SDK의 카드 등록창은 모바일에서 현재 창을 이동시키는 방식(`windowTarget: self`)만 지원합니다. https://docs.tosspayments.com/sdk/v2/js/payment (2026-12-29 확인)
- 앱은 카카오·토스에서 돌아온 주소를 화면 이동으로만 처리합니다. 로그인 여부와 결제 성공은 서버 응답으로만 판단합니다.

## 앱 링크에 필요한 웹 파일

2026-12-29에 두 주소 모두 404였습니다. `Sairo-FE`가 리다이렉트와 로그인 없이 `application/json`으로 제공해야 합니다.

`https://app.sairo.agency/.well-known/assetlinks.json`

```json
[
  {
    "relation": ["delegate_permission/common.handle_all_urls"],
    "target": {
      "namespace": "android_app",
      "package_name": "agency.sairo.sairo_mobile",
      "sha256_cert_fingerprints": ["<Play 앱 서명 키의 SHA-256 지문>"]
    }
  }
]
```

`https://app.sairo.agency/.well-known/apple-app-site-association`

```json
{
  "applinks": {
    "details": [
      {
        "appIDs": ["<Apple Team ID>.agency.sairo.sairoMobile"],
        "components": [
          { "/": "/home" },
          { "/": "/login" },
          { "/": "/signup/verify-email" },
          { "/": "/password/reset" },
          { "/": "/customers*" },
          { "/": "/properties*" },
          { "/": "/coordinations*" },
          { "/": "/contracts*" },
          { "/": "/tasks*" },
          { "/": "/notifications*" }
        ]
      }
    ]
  }
}
```

- 없는 값: Play Console의 "앱 서명 키 인증서" SHA-256 지문(업로드 키 지문이 아님), Apple Developer의 Team ID.
- 고객이 받는 방문 링크(`/visit/*`, `/visit-responses/*`)와 승인자 링크(`/approver/*`)는 앱으로 열지 않습니다. 받는 사람이 중개사가 아니기 때문입니다.

## 웹에서 바꿀 것

1. 위 두 파일을 제공합니다.
2. 앱 안에서는 설치 안내(`/install` 화면과 첫 화면의 설치 링크)를 숨깁니다. 구분 방법은 두 가지입니다.
   - 서버: 사용자 에이전트 끝의 `SairoApp/<버전> (android|ios; shell/1)`
   - 브라우저: `window.__SAIRO_APP__`(`platform`, `version`, `shell`). 문서 스크립트보다 먼저 정의됩니다.
   - 이 값은 화면 표시에만 씁니다. 누구나 흉내 낼 수 있어 권한 판단에 쓰면 안 됩니다.
3. `sairo-session` 채널의 `{type: 'signed-in' | 'signed-out'}` 형식과 `sairo:session-principal:member` 저장소 이름을 바꾸려면 앱도 함께 바꿔야 합니다. 바뀌면 앱이 로그아웃을 알지 못합니다.

## 푸시 알림 계약

서버 저장소 `main`의 `54f12afb` 기준입니다(2026-12-29 확인). 앱에는 연결 지점(`lib/shell/push_gateway.dart`)만 있습니다.

| 필요한 것 | 서버 상태 |
|---|---|
| 기기 등록 | 있음. `POST /api/devices` `{platform, token, appBuild, appVersion?, deviceLabel?}`. 신규 201, 갱신 200. 승인된 소속과 유효한 세션이 필요하고 같은 토큰은 마지막에 등록한 계정으로 옮겨짐 |
| 등록 기능 스위치 | 있음. `SAIRO_MOBILE_DEVICE_REGISTRATION_ENABLED` 기본값 `false`. 꺼져 있으면 `FEATURE_NOT_OPEN` |
| 내 기기 목록·삭제 | 있음. `GET /api/devices`(토큰 제외), `DELETE /api/devices/{deviceId}` |
| 토큰으로 해지 | 있음. `POST /api/devices/unregister` `{token}`. 로그인한 세션이 있어야 함 |
| 탈퇴·비밀번호 재설정·전체 세션 종료·사무소 나가기 때 삭제 | 있음 |
| **일반 로그아웃 때 삭제** | **없음**. `/api/auth/logout`은 세션만 끝냄 |
| **FCM·APNs 발송** | **없음**. `NotificationChannelSender` 포트에는 운영에서 쓰지 않는 대역만 있음 |
| **발송 재시도와 무효 토큰 삭제** | **없음**. 재시도 저장소는 이메일만 씀 |
| **알림을 눌렀을 때의 이동 경로** | **없음**. 알림함 응답에는 `targetType`, `targetId`가 있지만 발송 포트의 `Delivery`에는 없음 |
| **푸시 수신 설정** | **없음**. 현재 설정은 방문 알림·보안·마케팅 구분이며 푸시만 끄는 값은 없음 |

추가할 최소 계약 제안:

1. 기기 등록에 세션을 연결하고, 로그아웃과 세션 만료 때 그 기기를 서버가 지웁니다. 앱은 웹의 로그아웃이 끝난 뒤에야 알 수 있어 그때는 토큰 해지 API를 부를 세션이 없습니다. 앱도 기기의 푸시 토큰을 폐기하지만 연결이 끊겨 있으면 실패할 수 있습니다.
2. `Delivery`에 `targetType`, `targetId`를 더하고, 보낼 자료는 `{"notificationId": "123", "path": "/coordinations/45"}`로 정합니다. `path`는 `/`로 시작하는 웹 경로만 담습니다. 출처, 토큰, 이름, 연락처, 주소는 담지 않습니다. 경로 규칙은 웹의 `notificationLink`와 같아야 합니다.
3. 앱은 `path`를 승인된 웹 출처에 붙여서만 열고 형식이 다르면 무시합니다. 볼 권한은 웹과 서버가 다시 확인합니다.
4. 잠금 화면에 보이는 문구에는 고객 정보와 매물 주소를 넣지 않습니다.
5. 공급자가 무효라고 답한 토큰은 지우고, 일시적인 실패만 다시 보냅니다.
6. 등록 요청은 앱의 네이티브 코드가 WebView의 로그인 쿠키로 보냅니다. 푸시 토큰을 웹 화면이나 앱 통로로 넘기지 않습니다.

이 밖에 Firebase 프로젝트와 Android 설정 파일, APNs 키, iOS 푸시 권한(entitlement)이 필요합니다. 만들지 않았습니다.

## 알려진 제한

- 푸시 알림은 오지 않습니다.
- 카드사 화면이 평문 `http`로 이동하면 차단합니다. 443 외 포트의 HTTPS 화면은 기본 브라우저로 열려 카드 등록이 끊길 수 있습니다. 실기기 확인은 카드 소유자가 진행합니다.
- 결제 흐름이 열려 있는 동안에는 결제창에서 이어진 화면이 어떤 https 사이트로도 이동할 수 있습니다. 위에 보이는 호스트로 확인할 수 있습니다.
- 저장소 임시 주소로 제공되는 계약 서류와 내보내기 파일은 기본 브라우저에서 열립니다.
- iOS의 WKWebView에서는 웹의 서비스 워커 오프라인 화면이 동작하지 않습니다. 앱의 연결 실패 화면이 대신합니다.
- WebView 프로세스가 종료되면 보던 화면을 새 WebView에서 한 번 다시 엽니다. 입력 중이던 내용은 남지 않습니다. 1분 안에 되풀이되면 안내 화면을 보여 줍니다.
- 최신 보안 기능을 지원하지 않는 오래된 Android WebView에서는 웹을 열지 않고 업데이트를 안내합니다.

## 실제 웹으로 하는 시험

CI는 공개 저장소 `sairo2026/Sairo-FE`의 고정 커밋(`.github/workflows/ci.yml`의 `WEB_COMMIT`)을 운영과 같은 방식으로 빌드해 러너 안에서 띄우고, Android 에뮬레이터와 iOS 시뮬레이터의 앱으로 엽니다(`integration_test/web_app_test.dart`). 운영 주소와 실제 계정은 쓰지 않습니다.

- API는 `tool/web_mock_server.mjs`가 웹 저장소의 모의 응답으로 대신합니다. 웹의 기본 모의 모드는 서비스 워커를 쓰는데 iOS WKWebView에서 동작하지 않기 때문입니다. 실제 서버의 동작을 확인하는 시험은 아닙니다.
- Android는 기기의 실제 터치와 뒤로 가기 단추로 조작합니다. iOS는 터치 대신 화면 안의 스크립트로 누르고, 뒤로 가기는 앱의 처리 함수를 직접 부릅니다.
- 합성 화면은 일회용 실행기에서 캡처와 파일 형식만 확인합니다. 화면과 서버 기록은 결과에 올리지 않습니다. 실기기 증거는 보호된 저장소에서 별도로 관리합니다.
- 웹이 바뀌면 `WEB_COMMIT`을 새 커밋으로 올려 다시 확인합니다.

## 자동 시험으로 확인할 수 없는 것

실제 기기, 서명 또는 계정이 있어야 합니다.

- 카카오톡·토스·카드사 앱으로 이동하고 돌아오는 동작, 실제 카드 등록
- 촬영과 사진 선택(여러 장·HEIC), 카메라 권한 거절 뒤 다시 허용(iOS)
- 저장 창·공유 창에서 다른 앱으로 넘긴 파일이 열리는지
- 한글 키보드가 입력칸을 가리지 않는지, 노치·폴더블·회전
- 앱 링크 자동 연결(위 두 파일과 정식 서명 필요)
- 앱을 강제 종료하거나 기기를 다시 켠 뒤 로그인 유지
- 스토어 서명, TestFlight, 심사
