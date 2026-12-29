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
const appPackages = {
  'com.kakao.talk',
  'viva.republica.toss',
  'com.TouchEn.mVaccine.webs',
  'com.ahnlab.v3mobileplus',
  'com.hanaskcard.paycla',
  'com.hanaskcard.rocomo.potal',
  'com.hyundaicard.appcard',
  'com.kakaobank.channel',
  'com.kbankwith.smartbank',
  'com.kbcard.cxh.appcard',
  'com.kbstar.kbbank',
  'com.kbstar.liivbank',
  'com.kbstar.reboot',
  'com.kftc.bankpay.android',
  'com.lcacApp',
  'com.lguplus.paynow',
  'com.lottemembers.android',
  'com.lumensoft.touchenappfree',
  'com.mobiletoong.travelwallet',
  'com.nhn.android.search',
  'com.nhnent.payapp',
  'com.samsung.android.spay',
  'com.samsung.android.spaylite',
  'com.shcard.smartpay',
  'com.shinhan.sbanking',
  'com.shinhan.smartcaremgr',
  'com.shinhancard.smartshinhan',
  'com.ssg.serviceapp.android.egiftcertificate',
  'com.wooribank.smart.npib',
  'com.wooricard.smartapp',
  'com.wooricard.wcard',
  'com.wooricard.wpay',
  'kr.co.citibank.citimobile',
  'kr.co.hanamembers.hmscustomer',
  'kr.co.samsungcard.mpocket',
  'kr.co.shiftworks.vguardweb',
  'kvp.jjy.MispAndroid320',
  'net.ib.android.smcard',
  'nh.smart.nhallonepay',
};

bool isAllowedAppScheme(String scheme) =>
    kakaoSchemes.contains(scheme) || paymentSchemes.contains(scheme);
