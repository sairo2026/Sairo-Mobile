# 서버 API 연동 계약(모바일 관점)

이메일 인증과 사무소 참여는 기존 서버 `cbdd0097`, 버전 정책과 협업 확장은 `09a22009`의 계약과 대조했습니다. 운영 노출은 서버의 개방 상태와 권한에 따릅니다. 익명 공개 조회와 합성 응답 시험만으로 실제 가입·승인·결제 완료를 판단할 수 없습니다.

## 앱 시작과 인증

- 설치된 앱의 빌드 번호와 플랫폼으로 `GET /api/public/app-version-policy`를 조회합니다. 최초 조회가 불가능한 기존 서버에서는 로그인으로 진행합니다. 유효한 응답에서 확인한 최소 빌드만 서버와 플랫폼별로 기기에 기록합니다. 필수 업데이트는 지원 빌드로 이동하거나 서버에서 정책을 변경해야 해제됩니다. 앱 저장소를 비우면 기록이 사라지므로 서버에서도 호환성을 관리해야 합니다.
- Android 스토어는 정식 앱 ID가 일치해야 열립니다. iOS 스토어 이동은 빌드 설정 `IOS_APP_STORE_ID`와 응답의 앱 번호가 일치할 때만 제공합니다.
- 메일 가입은 `GET /api/public/launch-availability`, `GET /api/terms?context=SIGNUP`, `GET /api/legal-notices/catalog`와 대조합니다. 휴대폰 인증은 서버에서 요구할 때만 진행합니다. 링크를 웹에서 처리한 뒤 앱에 로그인하거나 요청한 앱 화면에서 계속합니다. 복구 링크와 가입 링크를 구분합니다. 가입 결과를 받지 못하면 새 요청보다 로그인 상태부터 확인합니다.
- 로그인은 메모리 쿠키와 XSRF를 사용합니다. 카카오 앱 로그인은 서버의 복귀 주소 설정과 앱 연결 시험이 남아 있습니다.

## 사무소와 접근 상태

- 대표의 사무소 신규 등록과 증빙은 웹에서 진행합니다. 사무소 참여는 `GET /api/offices/search`로 승인된 후보를 확인한 뒤 신청합니다. 기존 내역은 `GET /api/memberships/me`에서 확인합니다.
- 활성 대표가 더보기에서 직원 참여를 관리합니다. 승인 전에는 정원과 고지를 확인합니다. 신청·승인 등의 결과를 받지 못한 경우 해당 내역을 조회하고 같은 요청을 자동으로 보내지 않습니다. 앱을 완전히 종료한 경우 다시 로그인해 내역부터 확인합니다.
- 승인·정지·미납 해소 후 홈에서 **접근 상태 새로 확인**을 누르면 서버가 반환한 계정과 사무소 권한으로 다시 판정합니다. 기존 이용자 고지를 나중으로 미룬 경우에는 확인을 기록하지 않습니다.

## 로그인·세션(앱 구현 기준)

서버 저장소 main 코드 점검 기준이며 실서버 호출은 하지 않았습니다.

- `POST /api/auth/login` `{email, password}` → 200 `{accessCondition, officeId, role, roleGroup, ...}`. 응답에 이름·사무소 이름은 없어서 로그인 뒤 `GET /api/auth/context`(사무소 이름·역할 묶음 `roleGroup`)와 `GET /api/me`(`displayName`)를 함께 읽습니다. 세션 쿠키는 이 응답의 `Set-Cookie`로 내려옵니다.
- 실패: 401 `INVALID_CREDENTIALS`(본문에 `failedAttempts`·`remainingAttempts`·`maxAttempts`·`lockMinutes`), 429 `LOGIN_LOCKED`(`retryAfterSeconds`). 5회 실패하면 잠깁니다.
- `POST /api/auth/logout` → 204(세션 없으면 401).
- XSRF 쿠키는 서버가 `/api` 요청을 한 번 받아야 내려줍니다. 앱은 쓰기 요청 전에 쿠키가 없으면 공개 조회(`GET /api/terms?context=SIGNUP`, 웹과 같음)로 먼저 받습니다. 헤더 없이 쓰면 403 `FORBIDDEN`입니다.
- **세션 만료는 401 + `code == UNAUTHENTICATED`만**입니다. 같은 401인 `INVALID_CREDENTIALS`·`STEP_UP_REQUIRED`는 만료가 아닙니다(`ApiError.isSessionExpired`).
- `accessCondition` 8가지: `PRE_VERIFICATION`, `OFFICE_UNDER_REVIEW`, `VERIFIED_UNPAID`, `ACTIVE`, `PAYMENT_OVERDUE`, `AUTH_REVOKED`, `REMOVED`, `RETURN_EXPIRED`(서버 `AccessContextService`·`AuthContextIntegrationTest` 기준).
  - **`PAYMENT_OVERDUE`는 두 경우를 함께 뜻합니다**: 구독 `PAST_DUE_RESTRICTED`(미납 제한)와 구독 `ENDED` 후 반환 기간(종료 후 30일). **반환 기간일 때만 `returnPeriodEndsAt`(종료 시각, 서버가 OffsetDateTime으로 내림)이 함께 옵니다.** 미납 제한이면 이 필드가 없습니다. 앱은 이 필드로 둘을 가르고, 서버가 종료 **시각**부터 `RETURN_EXPIRED`로 판정하므로 KST 날짜와 시각(예: 2027년 1월 26일 00:30)까지 표기합니다. 키가 없거나 null일 때만 "반환 기간 아님"이고, 값이 있는데 시각 문자열이 아니거나 해석할 수 없으면(시간대 표기 없음 포함) 계약 오류로 처리합니다.
  - `RETURN_EXPIRED`는 반환 기간이 끝난 뒤이며 `returnPeriodEndsAt`이 없습니다.
  - `ACTIVE`에는 미납 유예(`PAST_DUE_GRACE`) 중인 계정도 포함되고 이때 `graceUntil`이 옵니다(앱은 아직 표시하지 않음).
  - `AUTH_REVOKED`의 `restrictionReason`: `REVOKED`(사업자 인증 회수) / `REVERIFICATION_SUSPENDED`(재인증 중단). `REMOVED`의 `removalReason`: `RESIGNED` / `REMOVED` / `SUSPENDED`.
  - **`roleGroup`**: 소속이 없는 상태(`PRE_VERIFICATION`, `OFFICE_UNDER_REVIEW`, `REMOVED`)는 `role`이 없어 `roleGroup`·`officeId`·`officeName`이 null입니다. 승인된 소속이 있는 상태(`ACTIVE`, `VERIFIED_UNPAID`, `PAYMENT_OVERDUE`, `AUTH_REVOKED`, `RETURN_EXPIRED`)는 `OWNER` 또는 `STAFF`입니다(`AccessContextService`, `RoleGroup.of`). `OFFICE_UNDER_REVIEW`는 `PENDING_REVIEW`와 `SUPPLEMENT_REQUESTED` 모두 이 상태이고 신청자 본인이라 역할 없이(null) 옵니다.
  - 앱은 이 상태별로 홈 안내를 달리하고, 웹에서 실제로 할 수 있는 일이 있는 상태에만 "웹에서 이용할 수 있다"는 안내를 붙입니다(접근이 끝난 `REMOVED`·`RETURN_EXPIRED`에는 붙이지 않음).
- 세션 쿠키는 메모리에만 두므로 앱을 완전히 닫았다 열면 다시 로그인합니다(쿠키를 기기에 저장하는 방식은 보안 저장소 검토 뒤 별도 PR).

## 목록·상세 읽기(앱 구현 기준, 서버 `cbdd0097` 코드 점검)

실서버 호출은 하지 않았습니다. 모두 읽기 전용이며, 앱은 형식이 계약과 다르면(필수 필드 누락·잘못된 타입·존재하지 않는 날짜) 계약 오류로 처리하고 서버 `message`는 보이지 않습니다. 선택 필드는 키가 없거나 null일 때만 "없음"입니다.

- `GET /api/home?todayVisitLimit=20`(직원 이상 전체): `todayScheduledVisits`(최대 limit건), `todayScheduledVisitCount`(전체 건수), `openTasks`. `openTasks`는 **오늘까지 마감인 미완료 업무만, 서버가 100건에서 자른 목록**이라 길이가 전체 건수가 아닙니다. 앱은 100건이면 "100건 이상"으로 표기합니다.
- `POST /api/customers/slice`, `POST /api/properties/slice`(**대표·소속공인중개사만**, 중개보조원은 403): 본문 `{criteria:{keyword?}, size, cursor?}`. `criteria`는 필수이고 `cursor`를 보낼 때는 `page`를 보내면 400입니다. 응답 `{items, hasNext, nextCursor, ...}`에서 `hasNext`와 `nextCursor`가 서로 맞지 않으면 계약 오류로 봅니다. 검색어는 URL이 아니라 본문으로만 보냅니다. 미납 제한(`PAYMENT_OVERDUE`)에서도 두 POST는 막히지 않습니다(`OfficeWriteRestrictionInterceptor`).
- `GET /api/customers/{id}`, `GET /api/properties/{id}`: 상세. 고객은 `status`(`ACTIVE`·`ARCHIVED`·`MERGED`)와 `mergedIntoCustomerId`를 읽습니다. 매물 사진은 사무소·매물 번호와 저장 경로가 일치하는 임시 주소만 읽습니다. 만료 시 상세를 다시 조회합니다. 사진 추가는 `POST /api/properties/{id}/photos`에 `file` 한 장을 전송하고 201 응답의 사무소·사진 번호를 검증합니다. 응답을 확인하지 못하면 자동 재전송하지 않습니다.
- 고객·매물 목록의 모든 페이지에서 각 행의 `officeId`와 현재 사무소가 일치해야 합니다. 검색 입력을 바꾸면 이전 응답과 커서를 즉시 폐기합니다. 매물의 **거래 가능**은 `criteria.searchScope=AVAILABLE`, **임시저장만**은 `criteria.registrationStage=DRAFT`입니다. 두 범위 중 하나를 선택하거나 전체 매물로 되돌릴 수 있습니다.
- `GET /api/tasks`(직원 이상 전체): 쪽 번호 방식(`page` 0부터, `size` 25). 중개보조원은 서버가 본인 업무만 주며 다른 담당자를 보내면 403이라 앱은 담당자 조건을 보내지 않습니다. 업무 한 건을 읽는 경로가 없어 상세는 목록 항목으로 보입니다.
- `GET /api/visit-coordinations`는 사무소가 있는 업무 열람 가능 세션에서 상태별로 25건씩 요청합니다. 진행 중은 시간 수집·조율 가능·최종 확인 필요·신청 중·재조율 필요, 확정은 일정 확정, 종료는 방문 완료·미완료·취소입니다. 중개보조원의 담당 범위는 서버가 적용합니다.
- `GET /api/visit-coordinations/{coordinationId}`에서 고객 가능 시간, 회신 시각, 후보별 신청 가능 시간, 거래 종료 여부, 일정과 재조율 상태를 읽습니다. 사무소나 상세 번호가 다르면 데이터를 표시하지 않습니다. 조율 생성·링크 발급·확정·변경은 이 탭에서 제공하지 않습니다.
- `GET /api/memberships/me`: "내 업무"의 `assigneeMembershipId`를 얻는 데 씁니다. 이 응답은 사용자의 최신 소속 기록이라, 앱은 `status == APPROVED`이고 `officeId`·`role`이 로그인 세션과 같을 때만 번호를 쓰고 아니면 계약 오류로 처리합니다(담당자 조건 없는 목록으로 대신하지 않음).
- `GET /api/auth/context`의 `role`(`OWNER`·`AGENT`·`DEPUTY`)·`officeId`·`reconsentRequired`로 하단 탭을 정합니다. 약관 재동의가 필요하면 업무 데이터를 열지 않습니다. 모르는 `role`은 권한을 넓히지 않고 홈·더보기만 둡니다.
- **약관 재동의 필요 계정**: 서버(`ReconsentInterceptor`)는 `GET /api/auth/context`·`GET /api/me/session`·로그아웃 등 일부 경로만 열어 두고 나머지(`GET /api/me` 포함)는 403 `RECONSENT_REQUIRED`로 막습니다. 앱은 `/api/me`가 이 오류이면서 `/api/auth/context`가 `reconsentRequired: true`일 때만 context 정보로 세션을 만들고(계정 번호·이름은 알 수 없음) 업무 탭은 열지 않습니다. 그 밖의 `/api/me` 오류는 세션 조회 실패로 처리합니다.
- **빈 문자열**: 서버는 선택 텍스트(고객 메모·이메일·연락처, 매물 상세 주소·설명·메모·관리비 항목, 업무 메모)를 1자 이상으로만 받아 저장하므로(`CustomerInput.optionalText`, `PropertyInputParser`, `TaskService.memo`) 앱은 빈 문자열·공백 문자열을 "없음"이 아니라 계약 오류로 봅니다. 이어 읽기 표지도 `hasNext`가 true이면 비어 있지 않은 문자열, false이면 null이어야 합니다.
- **세션 세대**: 앱은 로그인·로그아웃 때마다 세션 세대 번호를 올리고 진행 중인 요청을 취소하며, 이전 세대 요청의 늦은 401은 새 세션을 만료시키지 않습니다. 같은 계정이어도 사무소·역할·접근 상태·약관 재동의 여부가 달라지면 다시 로그인한 뒤 이전 화면(상세·목록)을 이어 쓰지 않습니다.
- 고객 화면의 전화 연결은 형식을 확인한 번호로 기기 전화 앱을 엽니다. 통화 연결 여부는 사용자가 기기에서 확인합니다.

## 오류 응답

`{code, message, traceId, retryable, fieldErrors[{field, code, message}], retryAfterSeconds?}`

- 400 `INVALID_REQUEST`는 `fieldErrors`로 어느 입력이 문제인지 알려 줍니다.
- 409 `LEGAL_NOTICE_STALE`: 법적 고지 문구가 바뀌었습니다. 카탈로그를 다시 받아 확인을 새로 받습니다.
- 429 `RATE_LIMITED`: `retryAfterSeconds`만큼 기다린 뒤 다시 시도합니다.
- 쓰기 요청의 503은 저장 여부를 알 수 없습니다. 저장됐는지 목록·상세로 확인한 뒤 다시 보냅니다(`ApiError.writeOutcome`).

## 쓰기 요청 재전송 규칙

`Idempotency-Key` 헤더(UUID v4, 24시간 같은 키·본문이면 최초 응답 반환)를 받는 곳은 서버에 29개 엔드포인트가 있습니다. 직원 쓰기 흐름 중 이 앱이 쓰는 곳은 다음과 같습니다(`WritePolicy`가 경로 패턴으로 판정).

- 지원: 고객 등록, 매물 등록, 자료 이전 업로드, 계약 초안(`/api/properties/{id}/contracts/drafts`)·즉시 체결(`/api/properties/{id}/contracts`), 계약 수수료·수수료 거래·입금 일정·입금 거래 기록, 기업 문의, 구독 구매 동의·정액 계약·정액 견적·정액 유료 전환·출시 유료 프로모션(계약·동의·철회)
- **미지원(응답을 못 받았을 때 자동 재전송 금지)**: 업무 생성, 방문 조율 생성, 방문 확정 안내 전달 기록, 고객·승인자 링크 발급과 재발급, 카드 등록, 첫 결제·재결제 요청

링크 URL과 토큰은 발급 응답에만 있고 나중에 복구할 수 없습니다. 재발급하면 직전 링크가 폐기됩니다.

### 앱 쪽 규칙

- **저장 시도 1건당 키 1개를 고정**합니다. 같은 입력을 다시 보낼 때는 처음 만든 키를 그대로 넘겨야 서버가 중복 생성을 막습니다(`ApiClient.send(idempotencyKey: ...)`). 호출마다 새 키를 만들면 중복됩니다.
- **결과 미확정**: 네트워크 끊김·연결 실패·시간 초과(`ApiError.network`, 상태 0), 408, 모든 5xx. 이 경우 저장 여부를 모르는 것으로 보고, 멱등 키가 있는 곳은 같은 키로 재전송, 없는 곳은 목록·상세로 확인한 뒤에만 다시 보냅니다. 4xx(408 제외)는 저장되지 않은 것입니다.
- **화면 문구**: 서버 `message`를 그대로 보여 주지 않고 `code`를 한국어 문구로 매핑해 보여 줍니다. `traceId`는 "오류 참조번호"로만 노출합니다(웹과 같은 원칙).

## 법적 고지

가입·사무소 등록·참여 신청·초대 수락·대표의 첫 직원 승인 요청은 본문에 `legalNoticeConfirmation{itemCode, version, contentHash}`를 카탈로그(`GET /api/legal-notices/catalog`) 값 그대로 보내야 합니다. 없으면 400 `REQUIRED`입니다.

## 열린 질문(서버 변경이 필요할 수 있음)

1. 카카오 앱 로그인은 서버 후보의 `GET /api/auth/kakao/start`와 `POST /api/auth/app-session`을 사용합니다. 허용 복귀 주소, 플랫폼별 앱 연결과 일회용 코드 교환은 실제 기기 확인이 남았습니다.
2. 푸시 알림 토큰 등록 경로
3. 자료 이전(파일 업로드)을 앱에서 지원할지 범위

## 기존 이용자 변경 고지

- 재동의가 필요하지 않고 계정이 식별된 세션에서 `legalNoticePending`이 참이면 `GET /api/legal-notices/status`로 현재 대상을 확인합니다. 약관 재동의 화면과는 별도입니다.
- `GET /api/legal-notices/catalog`의 기존 이용자 항목 하나가 웹에서 사용하는 제목·본문·확인 버튼·코드·버전·해시와 모두 같을 때만 표시합니다. 다르면 전송하지 않으며 다시 확인하거나 닫을 수 있습니다.
- 사용자가 확인한 경우에만 `POST /api/legal-notices/confirmations`로 기록합니다. 저장 결과가 불확실하면 다시 시도할 때 상태부터 조회하며 자동으로 재전송하지 않습니다.

## 모바일 고객 등록과 기본정보 수정

- 활성 상태의 대표·소속공인중개사만 작성 화면을 엽니다. 이름과 유효한 연락처가 있고 둘 중 하나가 바뀌면 `POST /api/customers/duplicate-candidates`로 확인합니다. 신규 고객 담당은 같은 사무소·역할로 승인된 현재 회원입니다.
- 신규 등록 시 수집 출처·이용 목적·처리 근거·보관 기한을 직접 확인합니다. `POST /api/customers` 응답을 받지 못하면 같은 화면 안에서 본문과 멱등 키를 그대로 두고 사용자 확인 후 재시도합니다. 앱을 닫으면 작성 중인 정보가 사라지므로 다시 등록하기 전 검색해 확인합니다.
- 고객명·두 연락처·이메일·메모는 변경 필드만 기존 버전의 `If-Match`와 함께 수정합니다. 응답 유실 시 다시 쓰지 않고 상세를 재조회합니다. 버전 충돌은 입력값을 남긴 채 저장을 막습니다.

## 기기의 전화 앱 열기

- 세션과 고객의 사무소가 같고 고객을 읽을 수 있으며 고객이 활성 상태일 때만 유효한 연락처와 보조 연락처에 전화 버튼이 나타납니다.
- 사용자가 해당 버튼을 직접 누르면 번호를 숫자와 앞의 국가 코드 표시로 한정해 기기의 외부 전화 앱으로 넘깁니다. 자동 발신 권한은 요청하지 않습니다. 열지 못하면 화면에 안내하며 번호를 자동 복사하거나 기록하지 않습니다.

## 수동 업무 생성

- `GET /api/memberships/me`로 본인 소속과 승인·사무소·역할을 확인합니다. 다른 담당자는 `GET /api/offices/current/memberships?status=APPROVED`의 모든 페이지를 읽고 이름을 검색합니다. 직원 응답에는 사무소 번호가 생략될 수 있습니다. 대표 응답은 사무소 일치를 확인합니다.
- `POST /api/tasks`는 제목·담당 소속 번호·예정일이 필수입니다. 예정 시간, 메모, 관련 고객과 매물은 선택입니다. 중개보조원은 앱에서 본인에게만 배정하고 별도 고객·매물 검색은 열지 않습니다. 고객·매물의 연결은 해당 목록 조회 권한을 확인한 뒤 제공합니다.
- 201 응답의 업무·사무소 식별자와 버전, 수동 업무와 미완료 상태, 전송한 항목을 대조합니다. 멱등 키를 받지 않는 경로이므로 응답 유실 시 자동 재전송하지 않습니다. 세션 내에서 전체 업무를 마지막 쪽까지 다시 조회하고 사용자가 확인하기 전까지 추가 생성을 잠급니다. 앱을 완전히 종료한 경우 새로 로그인한 뒤 목록부터 확인합니다.

## 진행 중인 수동 업무의 담당자 관리

승인된 대표 또는 소속공인중개사만 같은 사무소의 미완료 수동 업무를 관리합니다. 본인 소속과 승인 명단을 다시 읽고, 담당자는 승인 명단에서만 선택합니다. 공동 담당은 대표와 소속공인중개사만 가능합니다.

- 배정 기능 필드가 없는 기존 응답에서는 `PATCH /api/tasks/{id}`에 `assigneeMembershipId`와 `If-Match`만 사용합니다.
- 목록에서 `scope`, `shared`, `claimed`가 유효한 경우 `GET /api/work/lookup?targetType=TASK&ids={id}`의 현재 담당·공동 담당을 대조합니다. 조회가 실패하면 변경하지 않습니다.
- `POST /api/work/reassign`, `POST /api/work/recall`은 대상 한 건과 버전을, `POST /api/tasks/{id}/claim`은 `If-Match`를 보냅니다. 각 POST에 새 멱등 키를 붙입니다. 회수는 배정 이력과 대표 또는 배정자 여부, 맡기는 참여자와 미선점 여부를 확인합니다. 회수 결과의 담당자는 서버가 결정합니다.
- `PUT /api/work/shares/TASK/{id}`는 전체 명단을 교체합니다. 원래 명단을 `expectedMembershipIds`로 함께 보냅니다. 결과 명단과 추가·해제 명단을 모두 확인합니다.
- 모든 변경은 XSRF가 필요합니다. 자동 재전송하지 않습니다. 응답 유실 시 같은 세션에서 해당 업무 목록 행을 다시 읽고, 지원 서버의 공동 담당을 다시 조회한 뒤 사용자가 현재 상태를 확인해야 합니다. 잠금은 메모리에만 유지합니다.

## 더보기의 구독·개인정보 요청·계약 조회

- 대표의 `GET /api/subscriptions/current`는 사무소 번호를 대조합니다. 다음 결제 금액은 `nextChargeAmount`만 사용합니다. 선택 항목 `nextChargeBreakdown`이 있으면 공급가액·부가세·합계를 대조합니다. 구형 응답에서는 세액을 추산하지 않습니다. 카드 정보는 화면 모델에 저장하지 않습니다.
- 본인 요청은 `GET /api/privacy-requests/me`와 `GET /api/privacy-requests/{requestId}`를 사용합니다. 서버는 로그인한 사용자 번호로 범위를 제한합니다. 앱은 요청 번호와 같은 계정의 접근 상태를 확인합니다. 재동의 대기로 본인 식별에 실패한 세션은 열지 않습니다.
- 계약 목록은 대표·소속공인중개사의 `POST /api/contracts/search`로 읽습니다. 주소 또는 이름을 criteria 본문에 넣고 XSRF를 포함합니다. 중복 제외 문서는 기본 검색 대상에서 빠집니다. `GET /api/contracts/{contractId}`에서 번호와 사무소가 일치해야 상세를 표시합니다.
- 서버에 25건 단위로 조회합니다. 목록과 상세는 더보기에서 해당 항목을 열 때만 요청합니다. 세션 변경이나 권한 거절 시 이전 응답을 비우며 별도 파일·장기 저장소에 남기지 않습니다.
