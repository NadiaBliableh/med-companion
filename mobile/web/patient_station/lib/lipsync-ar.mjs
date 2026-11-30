/**
* @class Arabic lip-sync processor — rule-based grapheme-to-viseme mapping.
*
* Follows the SAME interface as the other TalkingHead lipsync modules
* (preProcessText + wordsToVisemes returning {words, visemes, times,
* durations}), so TalkingHead.speakAudio can consume it directly, exactly like
* lipsync-en.mjs (register via lipsyncModules:['ar'], lipsyncLang:'ar').
*
* This is a RULE-BASED GRAPHEME-TO-VISEME MAPPING: it reads the written Arabic
* letters and maps each to one of the 15 Oculus visemes. It does not do real
* phonetic/acoustic analysis.
*
* IMPORTANT APPROXIMATION: written Arabic normally omits the short vowels
* (harakat). When a consonant carries no diacritic, we INSERT a short
* "aa"-like vowel between consonants so the mouth opens between closures.
* This inserted vowel is an APPROXIMATION of the spoken vowel — NOT the exact
* vowel. When diacritics ARE present (fatha/damma/kasra/sukun/shadda/tanwin)
* we use them instead of the approximation.
*/
class LipsyncAr {
  constructor() {

    // ---- Grapheme -> Oculus viseme table (DATA; one comment per group) ----
    this.g2v = {
      // شفوي: الشفتان تنطبقان -> PP
      'ب': 'PP', 'م': 'PP',
      // شفوي-أسناني -> FF
      'ف': 'FF',
      // بين-أسناني -> TH
      'ث': 'TH', 'ذ': 'TH', 'ظ': 'TH',
      // أسناني/لثوي انفجاري + المفخّم -> DD
      'ت': 'DD', 'د': 'DD', 'ط': 'DD', 'ض': 'DD',
      // أنفي/جانبي -> nn
      'ن': 'nn', 'ل': 'nn',
      // صفيري -> SS
      'س': 'SS', 'ص': 'SS', 'ز': 'SS',
      // غاري (ما بعد اللثة) -> CH
      'ش': 'CH', 'ج': 'CH',
      // طبقي/لهوي/حلقي/حنجري -> kk
      'ك': 'kk', 'ق': 'kk', 'غ': 'kk', 'خ': 'kk',
      'ه': 'kk', 'ح': 'kk', 'ع': 'kk', 'ء': 'kk', 'ؤ': 'kk', 'ئ': 'kk',
      // الراء -> RR
      'ر': 'RR',
      // حروف المدّ (حركات طويلة): ا->aa، و->U، ي->I
      'ا': 'aa', 'و': 'U', 'ي': 'I',
    };

    // مدد نسبية (1 = متوسط). الحركات (vowels) أطول من الصوامت (consonants).
    this.visemeDurations = {
      aa: 1.05, E: 1.00, I: 0.95, O: 1.00, U: 1.00,     // حركات (أطول)
      PP: 0.90, FF: 0.90, TH: 0.95, DD: 0.90, SS: 1.10, // صوامت
      CH: 1.00, kk: 0.95, nn: 0.85, RR: 0.85, sil: 1.0,
    };

    // وقفات نسبية عند المسافة وعلامات الترقيم (، . ؟ ! ؛ : -).
    this.specialDurations = {
      ' ': 1, '،': 3, ',': 3, '.': 4, '؟': 4, '?': 4, '!': 4,
      '؛': 3, ';': 3, ':': 2, '-': 0.5,
    };

    // علامات التشكيل
    this.SHADDA = 'ّ'; this.SUKUN = 'ْ';
    this.FATHA = 'َ'; this.DAMMA = 'ُ'; this.KASRA = 'ِ';
    this.FATHATAN = 'ً'; this.DAMMATAN = 'ٌ'; this.KASRATAN = 'ٍ';
    this.TASHKEEL = new Set([this.SHADDA, this.SUKUN, this.FATHA, this.DAMMA,
      this.KASRA, this.FATHATAN, this.DAMMATAN, this.KASRATAN, 'ٰ']);
  }

  /**
  * تطبيع النص: حذف التطويل (ـ)، توحيد الألف (أ/إ/آ/ٱ->ا)، ة->ه، ى->ي.
  * يُبقي التشكيل لأن wordsToVisemes يتعامل معه.
  */
  preProcessText(s) {
    return (s || '')
      .replace(/ـ/g, '')        // tatweel
      .replace(/[أإآٱ]/g, 'ا')
      .replace(/ة/g, 'ه')
      .replace(/ى/g, 'ي')
      .replace(/\s+/g, ' ')
      .trim();
  }

  isTashkeel(c) { return this.TASHKEEL.has(c); }

  /**
  * يحوّل كلمة (مُطبَّعة) إلى تسلسل visemes بأزمنة ومدد نسبية.
  * @return {{words:string, visemes:string[], times:number[], durations:number[]}}
  */
  wordsToVisemes(word) {
    const o = { words: word, visemes: [], times: [], durations: [] };
    let t = 0;
    const emit = (v, mult = 1) => {
      const d = (this.visemeDurations[v] || 1) * mult;
      o.visemes.push(v); o.times.push(t); o.durations.push(d); t += d;
    };
    const isVowelLetter = (c) => (c === 'ا' || c === 'و' || c === 'ي');

    const chars = [...word];
    let i = 0;
    while (i < chars.length) {
      const c = chars[i];
      // ترقيم/مسافة -> وقفة بلا viseme
      if (this.specialDurations[c] != null) { t += this.specialDurations[c]; i++; continue; }
      const v = this.g2v[c];
      if (v === undefined) { i++; continue; }        // حرف غير معروف: تجاهل

      i++;
      // اجمع علامات التشكيل التالية (إن وُجدت)
      let shadda = false, sukun = false, shortVowel = null, tanwin = false;
      while (i < chars.length && this.isTashkeel(chars[i])) {
        const m = chars[i];
        if (m === this.SHADDA) shadda = true;          // شدّة: تضعيف/إطالة الصامت
        else if (m === this.SUKUN) sukun = true;       // سكون: بلا حركة
        else if (m === this.FATHA) shortVowel = 'aa';
        else if (m === this.DAMMA) shortVowel = 'U';
        else if (m === this.KASRA) shortVowel = 'I';
        else if (m === this.FATHATAN) { shortVowel = 'aa'; tanwin = true; }
        else if (m === this.DAMMATAN) { shortVowel = 'U'; tanwin = true; }
        else if (m === this.KASRATAN) { shortVowel = 'I'; tanwin = true; }
        i++;
      }

      // الصامت أو حرف المدّ (الشدّة تُطيل مدّته ~1.8)
      emit(v, shadda ? 1.8 : 1);

      if (isVowelLetter(c)) continue;                  // حرف مدّ = حركة بذاته
      if (sukun) { /* ساكن: لا حركة بعده */ }
      else if (shortVowel) { emit(shortVowel); }       // حركة صريحة من التشكيل
      else {
        // تقريب (APPROXIMATION): لا تشكيل في الكتابة -> أدرج حركة قصيرة شبه "aa"
        // بين صامتين كي يفتح الفم. هذه الحركة تقريبية وليست الحركة المنطوقة الدقيقة.
        const nxt = chars[i];
        if (nxt !== undefined && !isVowelLetter(nxt)
            && this.specialDurations[nxt] == null && this.g2v[nxt] !== undefined) {
          emit('aa', 0.6);                             // حركة قصيرة (أقصر من المدّ)
        }
      }
      if (tanwin) emit('nn');                           // التنوين: حركة + نون
    }
    return o;
  }
}

export { LipsyncAr };
