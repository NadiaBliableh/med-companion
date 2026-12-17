// حرّاس طلبات المحطة: منطق صافٍ بلا DOM، تستعمله index.html وتختبره
// tools/station_tests/request_guards.test.mjs (node --test).
//
// - createPending: يتتبّع طلبات تسجيل جارية (مثل استماع السماعة) حتى ننتظرها قبل
//   التسليم، فلا يصل تسجيل للخادم بعد إغلاق الجلسة (409) ويضيع.
// - createLatest: «آخر طلب يفوز» لطلبات قراءة متكرّرة (مثل /panel): ردّ أقدم يصل
//   بعد ردّ أحدث يُهمَل، فلا تعرض اللوحة حالة قديمة (فحص مطلوب يظهر «غير مطلوب»).

/** طلبات جارية: track(promise) ثم settle() ينتظرها كلها (نجحت أو فشلت). */
export function createPending() {
  const live = new Set();
  return {
    track(p) {
      const done = () => { live.delete(p); };
      live.add(p);
      Promise.resolve(p).then(done, done);
      return p;
    },
    settle() { return Promise.allSettled([...live]); },
    get size() { return live.size; },
  };
}

/** رقم لكل طلب؛ isLatest(n) صحيحة فقط لآخر طلب بدأ. */
export function createLatest() {
  let seq = 0;
  return {
    next() { return ++seq; },
    isLatest(n) { return n === seq; },
  };
}
