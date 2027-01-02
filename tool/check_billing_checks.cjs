// In-memory checks for the same visibility predicates used on both platforms.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const source = fs.readFileSync("integration_test/billing_checks.dart", "utf8");
const location = { origin: "https://localhost:9445" };
const link = (pathname) => ({
  pathname, origin: location.origin, offsetWidth: 32, offsetHeight: 20,
  textContent: "내역", getAttribute: () => null,
});
const headings = {
  h1: [{ innerText: "카드 관리", offsetWidth: 48, offsetHeight: 20 }],
  h2: [{ innerText: "등록된 카드", offsetWidth: 60, offsetHeight: 20 }],
};
const body = { innerText: "앱에서는 구독 상태와 이용 내역을 확인할 수 있습니다." };
const links = ["/billing/invoices", "/billing/refunds", "/billing/return-guide", "/support"].map(link);
const actions = [];
const document = {
  body, links,
  querySelector: () => null,
  querySelectorAll: (selector) => selector === "a,button" ? [...links, ...actions] : headings[selector] || [],
};
const check = (id) => {
  const declaration = source.split("const " + id + " =")[1].split(";")[0];
  const expression = Array.from(declaration.matchAll(/'([^']*)'/g), (match) => match[1]).join("");
  return vm.runInNewContext(expression, { document, location }, { timeout: 1000 });
};

// No main landmark in the plain saved guide. Every required link must still be visible and local.
assert.equal(check("subscriptionRightsVisible"), true);
for (const item of links) {
  for (const field of ["origin", "pathname", "offsetWidth", "offsetHeight"]) {
    const initial = item[field];
    item[field] = 0;
    assert.equal(check("subscriptionRightsVisible"), false);
    item[field] = initial;
  }
}
assert.equal(check("purchaseActionsAbsent"), true);
for (const path of ["/billing/plans", "/billing/consent", "/billing/card-guide"]) {
  links.push(link(path));
  assert.equal(check("purchaseActionsAbsent"), false);
  links.pop();
}
for (const label of ["다른 카드로 교체", "카드 등록", "지금 재결제", "구독 시작", "다시 구독하기"]) {
  actions.push({ textContent: "", getAttribute: () => label });
  assert.equal(check("purchaseActionsAbsent"), false);
  actions.pop();
}

// The static introduction contains the words "registered card" before the API has replied.
body.innerText = "카드 관리 등록된 카드를 확인하거나 해제할 수 있습니다.";
assert.equal(check("subscriptionRightsVisible"), false);
assert.equal(check("cardDetailsVisible"), true);
headings.h2 = [];
assert.equal(check("cardDetailsVisible"), false);
console.log("Billing visibility checks passed");
