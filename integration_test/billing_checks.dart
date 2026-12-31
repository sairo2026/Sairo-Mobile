// Exercise identical saved links with the mock API and the disposable API.
// Viewing an existing card is permitted. No test clicks a billing control.
const savedBillingRoutes = [
  '/billing/plans',
  '/billing/card-guide',
  '/billing/consent',
  '/billing/card/result',
  '/billing/card',
];

const subscriptionRightsVisible =
    'document.body.innerText.includes("앱에서는 구독 상태와 이용 내역") && '
    '["/billing/invoices","/billing/refunds","/billing/return-guide","/support"]'
    '.every((path)=>Array.from(document.querySelectorAll("main a")).some((a)=>'
    'a.origin===location.origin && a.pathname===path && '
    'a.offsetWidth>0 && a.offsetHeight>0))';

const cardDetailsVisible =
    'document.body.innerText.includes("카드 관리") && '
    'document.body.innerText.includes("등록된 카드")';

const purchaseActionsAbsent =
    '!!document.querySelector("main") && '
    'Array.from(document.querySelectorAll("main a,main button")).every((n)=>'
    '!["/billing/plans","/billing/consent","/billing/card-guide"].includes(n.pathname)'
    '&&!/카드 등록|다른 카드로 교체|구독 구매 동의|결제하기|구독 시작|지금 결제|지금 재결제|다시 구독하기/'
    '.test(n.textContent+" "+(n.getAttribute("aria-label")||"")))';
