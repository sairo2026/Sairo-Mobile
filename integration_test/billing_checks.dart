// Exercise identical saved links with the mock API and the disposable API.
// Viewing an existing card is permitted. No test clicks a billing control.
const savedBillingRoutes = [
  '/billing/plans',
  '/billing/card-guide',
  '/billing/consent',
  '/billing/card/result',
  '/billing/card',
];

// The saved card guide uses the access gate without the normal page layout.
// Check the whole document, including controls rendered outside the main area.
const subscriptionRightsVisible =
    'document.body.innerText.includes("앱에서는 구독 상태와 이용 내역") && '
    '["/billing/invoices","/billing/refunds","/billing/return-guide","/support"]'
    '.every((path)=>Array.from(document.links).some((a)=>'
    'a.origin===location.origin && a.pathname===path && '
    'a.offsetWidth>0 && a.offsetHeight>0))';

const cardDetailsVisible =
    '[["h1","카드 관리"],["h2","등록된 카드"]].every(([tag,title])=>'
    'Array.from(document.querySelectorAll(tag)).some((h)=>'
    'h.innerText.trim()===title && h.offsetWidth>0 && h.offsetHeight>0))';

// The mock server must really offer both purchase paths before absence means anything.
const purchaseOpenOnServer =
    '(function(){var x=new XMLHttpRequest();x.open("GET","/api/public/launch-offer",false);'
    'x.send();var o=JSON.parse(x.responseText);return o.published===true'
    '&&o.quoteAcceptanceEnabled===true&&!!o.launchPaidPromotion'
    '&&o.launchPaidPromotion.status==="OPEN"&&o.launchPaidPromotion.applicationOpen===true})()';

const purchaseActionsAbsent =
    'Array.from(document.querySelectorAll("a,button")).every((n)=>'
    '!["/billing/plans","/billing/consent","/billing/card-guide"].includes(n.pathname)'
    '&&!/카드 등록|다른 카드로 교체|구독 구매 동의|결제하기|구독 시작|지금 결제|지금 재결제|다시 구독하기|첫 결제|프로모션 신청하기/'
    '.test(n.textContent+" "+(n.getAttribute("aria-label")||"")))';
