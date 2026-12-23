// إيقاف كل أصوات المحطة من مكان واحد (stopAllAudio في index.html).
//
// كل طرق الخروج تمرّ من هنا: التسليم/إنهاء الجلسة، الرجوع للمكتبة، تسجيل الخروج،
// انتهاء الجلسة من الخادم أو انتهاء الوقت، إخفاء الصفحة، pagehide/beforeunload،
// نهاية جلسة XR، وإغلاق الـWebView في التطبيق أو ذهابه للخلفية.
//
// القواعد:
//   - كل خطوة محمية وحدها: فشل خطوة لا يمنع التي بعدها (السماعة تقف حتى لو فشل المايك).
//   - آمنة للتكرار: كل الخطوات تُكتب بحيث يكون تشغيلها مرتين بلا أثر إضافي.
//   - إعادة الدخول ممنوعة: خطوة تطلق حدثًا (visibilitychange، sessionend...) يطلب
//     الإيقاف من جديد أثناء التشغيل نفسه ⇒ الطلب الثاني يُتجاهل.
//   - epoch يزيد مع كل إيقاف: صوت بدأ تحميله قبل الإيقاف يقارن رقمه قبل التشغيل
//     ولا يُشغَّل إن تغيّر (لا صوت يرجع بعد الخروج).
//   - خطوات final فقط عند ذهاب الصفحة نهائيًا (pagehide، إغلاق الـWebView): تحرير المايك.
// بلا DOM: تُختبر في Node (tools/station_tests/audio_stop.test.mjs).

/**
 * @param {Array<{name: string, run: function(string, object):void, final?: boolean}>} steps
 * @param {{ onError?: function(string, Error):void }} [o]
 */
export function createAudioStopper(steps, { onError = null } = {}) {
  let epoch = 0, running = false, last = null;
  return {
    /**
     * @param {string} reason سبب الإيقاف (للتسجيل والفحص فقط)
     * @param {{ final?: boolean }} [opts]
     * @returns {{ epoch: number, ran: string[], failed: string[], skipped: boolean }}
     */
    run(reason, opts = {}) {
      if (running) return { epoch, ran: [], failed: [], skipped: true };
      running = true; epoch++;
      const ran = [], failed = [];
      try {
        for (const s of steps) {
          if (s.final && !opts.final) continue;
          try { s.run(reason, opts); ran.push(s.name); }
          catch (e) { failed.push(s.name); if (onError) { try { onError(s.name, e); } catch (e2) {} } }
        }
      } finally { running = false; }
      last = { reason, final: !!opts.final };
      return { epoch, ran, failed, skipped: false };
    },
    /** رقم آخر إيقاف: من يبدأ تحميل صوت يحفظه، ويقارنه قبل التشغيل. */
    get epoch() { return epoch; },
    isCurrent(e) { return e === epoch; },
    /** آخر إيقاف ({ reason, final }) أو null. للفحص من الكونسول. */
    get last() { return last; },
  };
}
