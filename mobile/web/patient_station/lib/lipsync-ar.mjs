/**
* @class Arabic lip-sync processor — rule-based grapheme-to-viseme mapping.
*
* Follows the SAME interface as the other TalkingHead lipsync modules
* (preProcessText + wordsToVisemes returning {words, visemes, times,
* durations}), plus `levels`: how strong each shape is (0 to 1).
*
* This is a GUESS from the written letters, used when no measured timing exists
* (generated voice). It maps each letter to one of the 15 Oculus visemes and
* does no acoustic analysis; lib/lip-timing.mjs places the result on the sound.
*
* Written Arabic leaves out the short vowels. The rules below keep the guess
* from flapping the mouth:
*   - between two consonants only a SMALL opening is added (GUESSED_VOWEL), and
*     none after a shadda, none inside a common consonant pair;
*   - throat letters (ح ع ه ء) have no shape: the vowel beside them continues;
*   - و and ي beside a vowel are short glides, not long vowels;
*   - ة at the end of a word is an open vowel;
*   - ال before a sun letter has no "l" (the next letter is held longer).
* When diacritics ARE written (fatha/damma/kasra/sukun/shadda/tanwin) they are
* used instead of the guess.
*/

// The small opening guessed between two consonants.
const GUESSED_VOWEL = { shape: 'aa', level: 0.55, length: 0.45 };
// A written short vowel, a glide, ة at the end.
const SHORT_VOWEL = { level: 0.8, length: 0.7 };
const GLIDE = { level: 0.6, length: 0.5 };
const FINAL_TA_MARBUTA = { shape: 'aa', level: 0.8, length: 0.8 };
const THROAT_LENGTH = 0.5;      // time a throat letter gives to the vowel beside it
const DOUBLED = 1.6;            // shadda, or the sun letter after ال

// No vowel is guessed inside these pairs (after an earlier vowel in the word).
const COMMON_PAIRS = new Set(['نت', 'نك', 'نج', 'نب', 'مب', 'نش', 'لت', 'رت', 'شت', 'ست']);
const SUN_LETTERS = new Set([...'تثدذرزسشصضطظلن']);
const THROAT = new Set([...'حعهءؤئ']);
const ARTICLE_PREFIXES = new Set([...'وفبكل']);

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
      // طبقي/لهوي -> kk   (الحلقية ح ع ه ء بلا شكل: انظر THROAT)
      'ك': 'kk', 'ق': 'kk', 'غ': 'kk', 'خ': 'kk',
      // الراء -> RR
      'ر': 'RR',
      // حروف المدّ (حركات طويلة): ا->aa، و->U، ي->I، ى->aa
      'ا': 'aa', 'و': 'U', 'ي': 'I', 'ى': 'aa',
    };

    // مدد نسبية (1 = متوسط). الحركات (vowels) أطول من الصوامت (consonants).
    this.visemeDurations = {
      aa: 1.05, E: 1.00, I: 0.95, O: 1.00, U: 1.00,     // حركات (أطول)
      PP: 0.90, FF: 0.90, TH: 0.95, DD: 0.90, SS: 1.10, // صوامت
      CH: 1.00, kk: 0.95, nn: 0.85, RR: 0.85, sil: 1.0,
    };

    // علامات تفصل العبارات (وقفة في الكلام). lip-timing.mjs يقسّم النص عندها.
    this.specialDurations = {
      ' ': 1, '،': 3, ',': 3, '.': 4, '؟': 4, '?': 4, '!': 4,
      '؛': 3, ';': 3, ':': 2, '-': 0.5, '…': 4,
    };

    // علامات التشكيل
    this.SHADDA = 'ّ'; this.SUKUN = 'ْ';
    this.FATHA = 'َ'; this.DAMMA = 'ُ'; this.KASRA = 'ِ';
    this.FATHATAN = 'ً'; this.DAMMATAN = 'ٌ'; this.KASRATAN = 'ٍ';
    this.TASHKEEL = new Set([this.SHADDA, this.SUKUN, this.FATHA, this.DAMMA,
      this.KASRA, this.FATHATAN, this.DAMMATAN, this.KASRATAN, 'ٰ']);
  }

  /**
  * تطبيع النص: حذف التطويل (ـ)، توحيد الألف (أ/إ/آ/ٱ->ا). يُبقي التشكيل و ة و ى
  * لأن wordsToVisemes يتعامل معها.
  */
  preProcessText(s) {
    return (s || '')
      .replace(/ـ/g, '')        // tatweel
      .replace(/[أإآٱ]/g, 'ا')
      .replace(/\s+/g, ' ')
      .trim();
  }

  isTashkeel(c) { return this.TASHKEEL.has(c); }

  /** Letters of a word with the marks written on each. */
  _units(word) {
    const units = [];
    for (const c of word) {
      if (this.isTashkeel(c)) {
        const u = units[units.length - 1];
        if (!u) continue;
        if (c === this.SHADDA) u.shadda = true;
        else if (c === this.SUKUN) u.sukun = true;
        else if (c === this.FATHA) u.mark = 'aa';
        else if (c === this.DAMMA) u.mark = 'U';
        else if (c === this.KASRA) u.mark = 'I';
        else if (c === this.FATHATAN) { u.mark = 'aa'; u.tanwin = true; }
        else if (c === this.DAMMATAN) { u.mark = 'U'; u.tanwin = true; }
        else if (c === this.KASRATAN) { u.mark = 'I'; u.tanwin = true; }
        continue;
      }
      if (c === 'ة' || THROAT.has(c) || this.g2v[c] !== undefined) {
        units.push({ c, shadda: false, sukun: false, mark: null, tanwin: false });
      }
    }
    return units;
  }

  /**
  * يحوّل كلمة (مُطبَّعة) إلى تسلسل visemes بأزمنة ومدد نسبية وقوّة لكل شكل.
  * @return {{words:string, visemes:string[], times:number[], durations:number[], levels:number[]}}
  */
  wordsToVisemes(word) {
    const o = { words: word, visemes: [], times: [], durations: [], levels: [] };
    let t = 0;
    const emit = (v, length, level) => {
      o.visemes.push(v); o.times.push(t); o.durations.push(length); o.levels.push(level);
      t += length;
    };
    const isVowelShape = (v) => v === 'aa' || v === 'E' || v === 'I' || v === 'O' || v === 'U';
    const stretchLast = (length) => { o.durations[o.durations.length - 1] += length; t += length; };

    const u = this._units(word);
    const n = u.length;
    const vowelLetter = (x) => !!x && (x.c === 'ا' || x.c === 'و' || x.c === 'ي' || x.c === 'ى');
    const opensAfter = (i) => vowelLetter(u[i]) || (!!u[i] && u[i].c === 'ة' && i === n - 1);
    // و / ي as a short glide: it carries a vowel, stands beside a vowel letter, or starts the word.
    const isGlide = (i) => {
      const x = u[i];
      if (!x || (x.c !== 'و' && x.c !== 'ي')) return false;
      if (x.mark || x.shadda) return true;
      if (opensAfter(i + 1)) return true;
      if (i > 0 && u[i - 1].c === 'ا') return true;
      return i === 0 && n > 1;
    };
    // A letter that is not a vowel by itself (a consonant, a throat letter or a glide).
    const closed = (i) => !!u[i] && !(vowelLetter(u[i]) && !isGlide(i)) && !(u[i].c === 'ة' && i === n - 1);

    let heardVowel = false;        // a vowel came earlier in this word
    let pending = 0;               // time of a throat letter waiting for the next vowel
    let doubleNext = false;        // the sun letter after ال
    const vowel = (v, length, level) => {
      emit(v, length + pending, level); pending = 0; heardVowel = true;
    };

    for (let i = 0; i < n; i++) {
      const x = u[i], c = x.c;
      let vowelGoesOn = false;     // a throat letter after a vowel: that vowel continues

      // ال التعريف (في أول الكلمة أو بعد حرف واحد: و ف ب ك ل)، لكلمة من 4 حروف فأكثر.
      const atStart = i === 0 || (i === 1 && ARTICLE_PREFIXES.has(u[0].c));
      if (atStart && c === 'ا' && u[i + 1] && u[i + 1].c === 'ل' && n - i >= 4 && !x.mark) {
        vowel('E', GLIDE.length, GLIDE.level);
        if (SUN_LETTERS.has(u[i + 2].c)) doubleNext = true;       // بلا لام: الحرف الشمسي يطول
        else emit('nn', this.visemeDurations.nn, 1);              // قمري: اللام تُنطق، بلا حركة بعدها
        i++;
        continue;
      }

      if (c === 'ة' && i === n - 1) {                             // آخر الكلمة: حركة مفتوحة
        vowel(FINAL_TA_MARBUTA.shape, FINAL_TA_MARBUTA.length, FINAL_TA_MARBUTA.level);
        continue;
      }
      if (c === 'ة') {
        emit('DD', this.visemeDurations.DD, 1);                   // قبل لاحقة: تُنطق تاء
      } else if (vowelLetter(x) && !isGlide(i)) {                 // حرف مدّ = حركة طويلة
        const v = this.g2v[c];
        vowel(v, this.visemeDurations[v], 1);
        continue;
      } else if (isGlide(i)) {
        emit(this.g2v[c], GLIDE.length * (x.shadda ? DOUBLED : 1), GLIDE.level);
      } else if (THROAT.has(c)) {
        // بلا شكل: الحركة المجاورة تستمرّ خلاله.
        if (o.visemes.length && isVowelShape(o.visemes[o.visemes.length - 1])) {
          stretchLast(THROAT_LENGTH); vowelGoesOn = true;
        } else pending += THROAT_LENGTH;
      } else {
        const v = this.g2v[c];
        emit(v, this.visemeDurations[v] * (x.shadda || doubleNext ? DOUBLED : 1), 1);
        doubleNext = false;
      }

      // ---- الحركة بعد هذا الحرف ----
      if (x.sukun) continue;
      if (x.mark) {
        vowel(x.mark, SHORT_VOWEL.length, SHORT_VOWEL.level);     // حركة مكتوبة
        if (x.tanwin) emit('nn', this.visemeDurations.nn, 1);
        continue;
      }
      if (i === n - 1 || opensAfter(i + 1) && !isGlide(i + 1)) continue;   // آخر الكلمة، أو بعده مدّ
      if (x.shadda || vowelGoesOn) continue;                      // لا فتحة مخمَّنة بعد الشدّة
      if (heardVowel && closed(i + 1)) {
        const lastPair = i === n - 2;                             // آخر صامتين في الكلمة (بنت، قلب)
        if (lastPair || COMMON_PAIRS.has(c + u[i + 1].c)) continue;
      }
      vowel(GUESSED_VOWEL.shape, GUESSED_VOWEL.length, GUESSED_VOWEL.level);   // فتحة صغيرة مخمَّنة
    }
    return o;
  }
}

export { LipsyncAr };
