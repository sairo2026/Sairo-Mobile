/// 웹 화면이 다른 앱을 열 때 허용하는 목록. 여기에 없는 스킴과 패키지는 열지 않는다.
///
/// 결제: 토스페이먼츠 웹뷰 연동 문서(https://docs.tosspayments.com/guides/v2/webview, 2026-12-29 확인)
/// 카카오: 카카오 하이브리드 앱 가이드(https://developers.kakao.com/docs/ko/javascript/hybrid, 2026-12-29 확인)
library;

/// 기기 기본 앱(전화·문자·메일).
const contactSchemes = {'tel', 'sms', 'smsto', 'mailto'};

/// 앱 스토어.
const storeSchemes = {'market', 'itms-apps', 'itms-appss'};

const kakaoSchemes = {'kakaotalk', 'kakaolink', 'kakaokompassauth'};

/// 결제 앱 차단 회귀 시험에 쓰는 목록. 실행 허용 목록과 분리한다.
const paymentSchemes = {
  // 토스페이
  'supertoss',
  // 국민카드
  'kb-acp', 'liivbank', 'newliiv', 'kbbank',
  // 농협카드
  'nhappcardansimclick',
  'nhallonepayansimclick',
  'nonghyupcardansimclick',
  'npappcardansimclick',
  // 롯데카드
  'lottesmartpay', 'lotteappcard',
  // 삼성카드
  'mpocket.online.ansimclick',
  'mpocket.ansimclick.cert',
  'vguardstart',
  'samsungpay',
  'monimopay',
  'monimopayauth',
  // 신한카드
  'shinhan-sr-ansimclick',
  'shinhan-sr-ansimclick-lpay',
  'shinhan-sr-ansimclick-naverpay',
  'shinhan-sr-ansimclick-payco',
  'smshinhanansimclick',
  'travelwallet',
  // 우리카드
  'com.wooricard.wcard', 'newsmartpib',
  // 씨티카드
  'citispay', 'citicardappkr', 'citimobileapp',
  // 하나카드
  'cloudpay', 'hanawalletmembers', 'oneqpay', 'hanamopmoasign',
  // 현대카드
  'hdcardappcardansimclick', 'smhyundaiansimclick',
  // 간편결제
  'shinsegaeeasypayment', 'payco', 'lpayapp', 'naversearchapp',
  // ISP
  'ispmobile',
  // 인터넷은행
  'kakaobank', 'ukbanksmartbanknonloginpay',
  // 보안 앱
  'v3mobileplusweb', 'mvaccinestart',
};

/// Android `intent:` 주소로 열 수 있는 앱. AndroidManifest.xml의 queries와 같아야 한다(시험이 대조한다).
const appPackages = {'com.kakao.talk'};

bool isAllowedAppScheme(String scheme) =>
    kakaoSchemes.contains(scheme);
