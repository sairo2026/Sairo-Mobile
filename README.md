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

## 상태

- 2026-12-26 저장소 생성(빈 저장소). 앱 프로젝트는 아직 만들지 않았습니다.
- 기준 문서(회사 문서 저장소 `Sairo-docs`, 비공개): 결정로그 SD-113(모바일 앱 방향), SD-129(저장소 분리 원칙), 최종통합본 D01.

## 구조

- `lib/core/api_client.dart`: 쿠키 세션과 `X-XSRF-TOKEN` 처리, 쓰기 요청 헤더
- `lib/core/api_error.dart`: 서버 오류 본문 읽기, 쓰기 오류의 저장 여부 분류
- `lib/core/write_policy.dart`: `Idempotency-Key`와 자동 재시도 허용 범위
- `docs/api-contract.md`: 서버 API 연동 계약과 열린 질문

Android·iOS 플랫폼 폴더(`android/`, `ios/`)는 Flutter 개발 PC에서 `flutter create --platforms=android,ios .`로 만들어 별도 커밋으로 올립니다. 이번 커밋에는 포함되지 않았고, `flutter analyze`·`flutter test`는 CI에서만 실행했습니다.
