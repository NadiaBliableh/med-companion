// تهيئة المونيتور 3D وWebXR في محطة المريض: دوال صغيرة بلا DOM تُختبَر بـ node.
//
// immersiveVrSupported: هل يمكن فتح جلسة immersive-vr؟ (زرّ VR يظهر فقط عند نعم:
//   على Quest نعم؛ على الجوال وWebView التطبيق ومتصفّح بلا نظّارة لا).
// createOnceInit: تهيئة لمرّة واحدة على مرحلتين:
//   build  — يبني ما في المشهد. إن فشل يُستدعى rollback ويمكن المحاولة لاحقًا.
//   after  — ما بعد البناء (XR، أدوات التطوير). فشله لا يعيد البناء أبدًا، فلا
//            مونيتور ثانٍ ولا زرّ VR ثانٍ ولا مستمعات XR مكرّرة.
//   الاستدعاءات المتزامنة تنتظر الوعد نفسه.

/** true فقط إذا قال المتصفّح إن immersive-vr مدعوم. غياب navigator.xr أو أي خطأ ⇒ false. */
export async function immersiveVrSupported(nav = globalThis.navigator) {
  try {
    const xr = nav && nav.xr;
    if (!xr || typeof xr.isSessionSupported !== 'function') return false;
    return (await xr.isSessionSupported('immersive-vr')) === true;
  } catch (e) {
    return false;
  }
}

/**
 * @param {{build: () => any, rollback?: (err: any) => any, after?: (ctx: any) => any,
 *          onAfterError?: (err: any) => void}} steps
 * @returns {() => Promise<boolean>} يُرجع true إذا كان البناء قد تمّ (الآن أو سابقًا).
 */
export function createOnceInit({ build, rollback, after, onAfterError }) {
  let state = 'idle';            // idle | running | built
  let current = null;
  const init = () => {
    if (state !== 'idle') return current;
    state = 'running';
    current = (async () => {
      let ctx;
      try {
        ctx = await build();
      } catch (err) {
        try { if (rollback) await rollback(err); } catch (e) { /* التراجع لا يرمي */ }
        state = 'idle';
        return false;
      }
      state = 'built';
      try {
        if (after) await after(ctx);
      } catch (err) {
        if (onAfterError) { try { onAfterError(err); } catch (e) { /* لا شيء */ } }
      }
      return true;
    })();
    return current;
  };
  Object.defineProperty(init, 'state', { get: () => state });
  return init;
}
