// I-760: التقدّم على الجهاز لكل حساب. حسابان على جهاز واحد لا يرى أحدهما نتائج الآخر،
// وما حُفظ قبل التحديث بلا حساب يذهب مرة واحدة لأول حساب بعد التحديث، ولا يُحذف شيء عند الخروج.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/abg_trainer/abg_models.dart';
import 'package:mobile/abg_trainer/abg_repository.dart';
import 'package:mobile/abg_trainer/abg_scoring.dart';
import 'package:mobile/ecg_trainer/ecg_models.dart';
import 'package:mobile/ecg_trainer/ecg_repository.dart';
import 'package:mobile/ecg_trainer/ecg_scoring.dart';
import 'package:mobile/osce_prep/prep_progress.dart';
import 'package:mobile/services/account_scope.dart';
import 'package:mobile/study/study_store.dart';
import 'package:mobile/study/leitner.dart';

const _prepKey = 'mc_osce_prep_progress_v1';
const _ecgKey = 'mc_ecg_trainer_progress_v1';
const _abgKey = 'mc_abg_trainer_progress_v1';
const _studyKey = 'mc_study_v1';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const storage = FlutterSecureStorage();
  String? token;
  late Map<String, int> server; // توكن ← رقم الحساب (ما يردّه الخادم)
  late int asked;
  late bool online;

  AccountScope scope() => AccountScope(
        storage: storage,
        readToken: () => token,
        ask: (t) async {
          asked++;
          if (!online) throw Exception('offline');
          return server[t];
        },
      );

  Future<Map<String, String>> all() => storage.readAll();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    token = null;
    server = {'token-A': 11, 'token-B': 22};
    asked = 0;
    online = true;
    AccountScope.instance = scope();
  });

  tearDown(() => AccountScope.instance = AccountScope());

  test('no login: the key stays as it was', () async {
    expect(await AccountScope.instance.keyFor(_prepKey), _prepKey);
    expect(asked, 0);
  });

  test('two accounts on one device keep separate progress in the four stores', () async {
    token = 'token-A';
    await AccountScope.instance.remember(token, 11);
    final prepA = PrepProgress()..of('l1').completed = true;
    await SecurePrepProgressStore().save(prepA);
    await SecureEcgProgressStore().save(_attempt('e1'));
    await SecureAbgProgressStore().save(AbgProgress(unit: AbgUnit.kPa));
    final studyA = StudyState(salt: 1)
      ..examDay = 21000
      ..leitner.entries['c1'] = const LeitnerEntry(2, 20990);
    await SecureStudyStore().save(studyA);

    // خروج ثم دخول حساب آخر في نفس التشغيل (بلا إعادة تحميل)
    token = null;
    token = 'token-B';
    await AccountScope.instance.remember(token, 22);
    expect((await SecurePrepProgressStore().load()).lessons, isEmpty);
    expect(await SecureEcgProgressStore().load(), isEmpty);
    expect((await SecureAbgProgressStore().load()).unit, AbgUnit.mmHg);
    final studyB = await SecureStudyStore().load();
    expect(studyB.examDay, isNull);
    expect(studyB.leitner.entries, isEmpty);
    await SecureEcgProgressStore().save(_attempt('e2'));

    // الخروج لا يحذف شيئًا: الأول يجد ما تركه، والثاني كذلك
    token = 'token-A';
    expect((await SecurePrepProgressStore().load()).lessons['l1']!.completed, isTrue);
    expect((await SecureEcgProgressStore().load()).keys, ['e1']);
    expect((await SecureAbgProgressStore().load()).unit, AbgUnit.kPa);
    final back = await SecureStudyStore().load();
    expect(back.examDay, 21000);
    expect(back.leitner.entries.keys, ['c1']);
    token = 'token-B';
    expect((await SecureEcgProgressStore().load()).keys, ['e2']);

    final keys = (await all()).keys.toSet();
    expect(keys, containsAll(['${_prepKey}_a11', '${_ecgKey}_a11', '${_abgKey}_a11', '${_studyKey}_a11', '${_ecgKey}_a22']));
    expect(keys, isNot(contains(_prepKey)));
  });

  test('one ECG store kept across a change of account never shows the cached results', () async {
    final store = SecureEcgProgressStore();
    token = 'token-A';
    await store.save(_attempt('e1'));
    token = 'token-B';
    expect(await store.load(), isEmpty);
    await store.save(_attempt('e2'));
    token = 'token-A';
    expect((await store.load()).keys, ['e1']);
  });

  test('old device-wide data goes once to the first account after the update, never to a second', () async {
    final oldPrep = PrepProgress()..of('old').completed = true;
    FlutterSecureStorage.setMockInitialValues({
      _prepKey: jsonEncode(oldPrep.toJson()),
      _ecgKey: jsonEncode({'e0': _attempt('e0').toJson()}),
      _studyKey: jsonEncode((StudyState(salt: 5)..examDay = 20500).toJson()),
    });
    AccountScope.instance = scope();

    token = 'token-A';
    expect((await SecurePrepProgressStore().load()).lessons.keys, ['old']);
    expect(asked, 1); // حساب الجلسة القديمة سُئل عنه الخادم مرة واحدة
    expect((await all())[AccountScope.legacyOwnerKey], '11');
    expect((await all()).containsKey(_prepKey), isFalse); // نُقل، لم يبقَ بلا صاحب

    // الحساب الثاني لا يأخذ شيئًا، حتى مما لم يفتحه الأول بعد (ECG وخطة الدراسة)
    token = 'token-B';
    expect((await SecurePrepProgressStore().load()).lessons, isEmpty);
    expect(await SecureEcgProgressStore().load(), isEmpty);
    expect((await SecureStudyStore().load()).examDay, isNull);
    expect((await all()).containsKey(_ecgKey), isTrue); // ينتظر صاحبه

    // الأول يعود ويفتح ECG والخطة: يجد القديم
    token = 'token-A';
    expect((await SecureEcgProgressStore().load()).keys, ['e0']);
    expect((await SecureStudyStore().load()).examDay, 20500);
    expect(asked, 2); // مرة لكل جلسة دخول، لا عند كل قراءة

    // تشغيل جديد للتطبيق: لا شيء يتغيّر
    AccountScope.instance = scope();
    token = 'token-B';
    expect(await SecureEcgProgressStore().load(), isEmpty);
    expect((await all())[AccountScope.legacyOwnerKey], '11');
  });

  test('the first account keeps what it already saved under its own key', () async {
    FlutterSecureStorage.setMockInitialValues({
      _prepKey: jsonEncode((PrepProgress()..of('old').completed = true).toJson()),
      '${_prepKey}_a11': jsonEncode((PrepProgress()..of('mine').completed = true).toJson()),
    });
    AccountScope.instance = scope();
    token = 'token-A';
    expect((await SecurePrepProgressStore().load()).lessons.keys, ['mine']);
    expect((await all()).containsKey(_prepKey), isTrue); // لا دمج ولا حذف
  });

  test('offline before the account is known: work is kept and joins the account later', () async {
    FlutterSecureStorage.setMockInitialValues({
      _ecgKey: jsonEncode({'e0': _attempt('e0').toJson()}),
    });
    AccountScope.instance = scope();
    online = false;
    token = 'token-A';
    // القديم ما زال بلا صاحب: الجلسة التي كانت على الجهاز تكمل عليه
    expect((await SecureEcgProgressStore().load()).keys, ['e0']);
    await SecureEcgProgressStore().save(_attempt('e1'));
    expect(asked, 1); // لا سؤال عند كل قراءة وهو بلا اتصال

    online = true;
    AccountScope.instance = scope(); // فتح التطبيق لاحقًا مع اتصال
    expect((await SecureEcgProgressStore().load()).keys.toSet(), {'e0', 'e1'});
    expect((await all()).containsKey('${_ecgKey}_a11'), isTrue);

    // بعدها: جلسة لم يُعرف حسابها لا تلمس القديم ولا حساب غيرها
    online = false;
    AccountScope.instance = scope();
    token = 'token-C';
    expect(await SecureEcgProgressStore().load(), isEmpty);
    await SecureEcgProgressStore().save(_attempt('e9'));
    server['token-C'] = 33;
    online = true;
    AccountScope.instance = scope();
    expect((await SecureEcgProgressStore().load()).keys, ['e9']);
    expect((await all()).containsKey('${_ecgKey}_a33'), isTrue);
    token = 'token-A';
    expect((await SecureEcgProgressStore().load()).keys.toSet(), {'e0', 'e1'});
  });

  test('login remembers the account from the server answer, without asking again', () async {
    token = 'token-A';
    await AccountScope.instance.remember(token, 11);
    expect(await AccountScope.instance.keyFor(_abgKey), '${_abgKey}_a11');
    AccountScope.instance = scope(); // التطبيق أُغلق وفُتح بنفس الجلسة (قفل البصمة)
    expect(await AccountScope.instance.keyFor(_abgKey), '${_abgKey}_a11');
    expect(asked, 0);
    // المحفوظ بصمة الجلسة لا التوكن
    expect((await all())[AccountScope.loginKey], isNot(contains('token-A')));
  });
}

EcgAttempt _attempt(String id) => EcgAttempt(
      exerciseId: id,
      hrAnswer: 75,
      rhythmAnswer: EcgRhythm.values.first,
      hrCorrect: true,
      rhythmCorrect: false,
    );
