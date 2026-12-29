# Sairo-Mobile

사이로(SAIRO) 모바일 앱 저장소입니다. **Flutter**로 Android와 iOS를 함께 만듭니다(프레임워크는 다시 검토하지 않습니다, 2026-12-23 결정).

## 원칙

- **웹과 섞지 않습니다.** 모바일 코드는 이 저장소에서만 작업하고 올립니다. `Sairo-FE`(웹)와 `Sairo-BE`(서버)에는 모바일 작업을 넣지 않습니다.
- **서버는 기존 API를 그대로 씁니다.** 모바일에 꼭 필요한 서버 변경이 있으면 서버 저장소(`Sairo-BE`)에서 서버 담당이 별도로 처리하고, 이 저장소에는 서버 코드를 두지 않습니다.
- **모바일 전용 서버·웹이 정말 필요해지면** 이 저장소에 섞지 말고 별도 저장소(`Sairo-Mobile-BE`, `Sairo-Mobile-FE`)를 만듭니다.
- **화면은 Figma 최종본이 기준**입니다. Figma 파일 키와 링크는 코드·문서·이슈·PR 어디에도 쓰지 않습니다.
- **회사 사람 누구나 점검할 수 있게** 코드를 작은 단위로 자주 올리고, 모든 변경은 브랜치와 PR로 합니다.

## 넣지 않는 것

- 비밀번호, API 키, 토큰, 서명용 키 저장소(keystore)·인증서·프로비저닝 파일, 결제 키, 서버 주소·계정 ID
- 실제 고객·중개사무소 정보(이름·연락처·매물·손님). 시험에는 합성 데이터만 씁니다.
- 스토어 계정 정보

## 앱의 시작 화면

앱은 승인된 웹(`https://app.sairo.agency`)을 여는 WebView로 시작합니다. 아래 상태에 적은 기존 네이티브 화면은 `--dart-define=APP_ENTRY=native`로 빌드할 때만 열립니다. 기능 대조, 주소·보안 기준, 웹에서 준비할 것은 [웹 화면을 여는 앱](docs/webview-inventory.md)에 있습니다.

## 상태

- 2026-12-28 이메일 로그인, 세션 복귀, 홈·일정, 고객·매물 검색과 등록·수정, 매물 사진 보기·추가, 수동 업무 생성·담당자 변경·조회와 완료 처리, 지원 서버의 배정 회수·공동 담당·공유 업무 맡기, 방문 조율 조회, 알림함, 계약 검색과 상세, 대표 구독 상태와 내 개인정보 요청 내역을 제공합니다. Android·iOS 스토어 출시는 검증되지 않았습니다.
- 기준 문서(회사 문서 저장소 `Sairo-docs`, 비공개): 결정로그 SD-113(모바일 앱 방향), SD-129(저장소 분리 원칙), 최종통합본 D01.

## 서버 API 계층

- `lib/core/api_client.dart`: 쿠키 세션과 `X-XSRF-TOKEN` 처리, 쓰기 요청 헤더
- `lib/core/api_error.dart`: 서버 오류 본문 읽기, 쓰기 오류의 저장 여부 분류
- `lib/core/write_policy.dart`: `Idempotency-Key`와 자동 재시도 허용 범위
- `docs/api-contract.md`: 서버 API 연동 계약과 열린 질문

## 기기 빌드와 서명

- 스토어용은 `--flavor production`, 시험용은 `--flavor internal`로 빌드합니다. 시험용에는 `--dart-define=WEB_ORIGIN=...`이 필요하고 운영 주소는 넣을 수 없습니다. 기존 네이티브 화면에는 승인된 HTTPS 서버 주소를 `--dart-define=API_BASE_URL=...`로 지정합니다. [Android 시험 설치 방법](docs/android-test.md)에서 비공개 설치 자료와 정식 배포 조건을 확인하세요.
- Android 업로드 키는 저장소 밖에서 관리하고 서명 PC의 `android/key.properties`에 `storeFile`(절대 경로), `keyAlias`, `storePassword`, `keyPassword`를 설정합니다. 키 파일과 설정을 커밋하거나 CI 로그에 출력하지 않습니다. 설정 누락과 기본 디버그 키를 감지하면 릴리스 빌드가 중단됩니다.
- 서명 PC에서 `flutter build appbundle --release --flavor production`을 실행합니다. 배포 전 등록된 업로드 인증서와 서명 인증서를 대조하고 실제 설치·로그인·네트워크 복귀를 확인합니다.
- iOS는 Xcode가 있는 macOS에서 `flutter build ios --release --no-codesign --flavor production`으로 컴파일을 확인한 뒤 승인된 Team·번들 ID·프로비저닝 프로파일을 대조하고 `flutter build ipa --release --flavor production`을 실행합니다. 서명 없는 빌드는 제출할 수 없습니다.
