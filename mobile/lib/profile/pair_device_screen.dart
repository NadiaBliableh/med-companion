import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_language.dart';
import 'account_service.dart';
import 'account_widgets.dart';
import 'profile_api.dart';
import 'profile_theme.dart';

/// «ربط نظارة أو محطة»: الجهاز يعرض كودًا قصيرًا، والطالب يكتبه هنا، يرى اسم
/// الجهاز ووقت الطلب، ثم يوافق أو يرفض. لا كلمة سر تُكتَب على الجهاز نفسه.
class PairDeviceScreen extends StatefulWidget {
  const PairDeviceScreen({
    super.key,
    required this.service,
    required this.onSessionExpired,
    this.intro,
  });

  final AccountService service;
  final VoidCallback onSessionExpired;

  /// خطوات إضافية فوق إدخال الكود (مثل «فتح على نظارة VR» من شاشة المحطة). null = لا شيء.
  final Widget? intro;

  @override
  State<PairDeviceScreen> createState() => _PairDeviceScreenState();
}

/// الكود يُكتَب بأحرف كبيرة دائمًا (الخادم لا يفرّق، لكن هكذا يطابق ما على الجهاز).
class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
          TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}

class _PairDeviceScreenState extends State<PairDeviceScreen>
    with AccountFormBehaviour {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();

  /// الطلب بعد إيجاده (الخطوة 2)، أو null ما دمنا في إدخال الكود.
  DevicePairingRequest? _request;

  /// approved أو denied بعد القرار (الخطوة 3).
  String? _decision;

  @override
  ProfileApi get api => widget.service.api;
  @override
  VoidCallback get onSessionExpired => widget.onSessionExpired;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    if (busy || !_formKey.currentState!.validate()) return;
    await run(() async {
      final request = await widget.service.lookupDeviceRequest(_code.text);
      if (mounted) setState(() => _request = request);
    });
  }

  Future<void> _decide(bool approve) async {
    if (busy) return;
    await run(
      () async {
        if (approve) {
          await widget.service.approveDevice(_code.text);
        } else {
          await widget.service.denyDevice(_code.text);
        }
        if (mounted) setState(() => _decision = approve ? 'approved' : 'denied');
      },
      // الكود انتهى أو استُعمل في الأثناء: نرجع لإدخال كود جديد.
      onRefused: (e) {
        if (e.code == 'pairing_code_invalid') setState(() => _request = null);
      },
    );
  }

  String _time(DateTime time) {
    final local = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}';
  }

  List<Widget> _enterCode() => [
        if (widget.intro != null) ...[widget.intro!, const SizedBox(height: 16)],
        Text(
          tr('إدخال الكود الظاهر على النظارة أو على صفحة المحطة.',
              'Type the code shown on the headset or on the station page.'),
          style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
        ),
        const SizedBox(height: 18),
        TextFormField(
          controller: _code,
          enabled: !busy,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          textDirection: TextDirection.ltr,
          textAlign: TextAlign.center,
          maxLength: 12,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z\- ]')),
            _UpperCaseFormatter(),
          ],
          style: const TextStyle(
              color: Colors.white, fontSize: 24, letterSpacing: 3),
          cursorColor: pNeonCyan,
          decoration: accountDecoration(tr('كود الربط', 'Pairing code'),
                  helper: tr('8 أحرف، مثل BCDF-GHJK', '8 letters, like BCDF-GHJK'))
              .copyWith(counterText: ''),
          onFieldSubmitted: (_) => _find(),
          validator: (value) {
            final letters = (value ?? '').replaceAll(RegExp(r'[^A-Za-z]'), '');
            return letters.length == 8
                ? null
                : tr('الكود 8 أحرف', 'The code has 8 letters');
          },
        ),
        if (error != null) AccountErrorBox(error!),
        const SizedBox(height: 24),
        AccountSaveButton(
          label: tr('متابعة', 'Continue'),
          busy: busy,
          onPressed: _find,
        ),
      ];

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Text(label, style: const TextStyle(color: pMuted, fontSize: 14)),
            const SizedBox(width: 12),
            Expanded(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  value,
                  textAlign: isEnglish ? TextAlign.right : TextAlign.left,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      );

  List<Widget> _confirm(DevicePairingRequest request) => [
        Text(
          tr('هل هذا جهازك؟ الموافقة تُدخل هذا الجهاز إلى حسابك.',
              'Is this your device? Approving signs this device in to your account.'),
          style: const TextStyle(color: Colors.white, fontSize: 16, height: 1.4),
        ),
        const SizedBox(height: 16),
        Container(
          decoration: cardDecoration(),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            children: [
              _line(tr('الجهاز', 'Device'), request.deviceLabel),
              const Divider(height: 1, color: pCardBorder),
              _line(tr('وقت الطلب', 'Requested at'), _time(request.requestedAt)),
              const Divider(height: 1, color: pCardBorder),
              _line(tr('الكود', 'Code'), request.userCode),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          tr('إذا لم يكن هذا الطلب منك، يُرجى اختيار «رفض».',
              'If you did not ask for this code yourself, choose "Deny".'),
          style: const TextStyle(color: pMuted, fontSize: 13, height: 1.4),
        ),
        if (error != null) AccountErrorBox(error!),
        const SizedBox(height: 24),
        AccountSaveButton(
          label: tr('موافق', 'Approve'),
          busy: busy,
          onPressed: () => _decide(true),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 54,
          child: OutlinedButton(
            onPressed: busy ? null : () => _decide(false),
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(32)),
            ),
            child: Text(tr('رفض', 'Deny'), style: const TextStyle(fontSize: 17)),
          ),
        ),
      ];

  List<Widget> _done(String decision) {
    final approved = decision == 'approved';
    return [
      const SizedBox(height: 40),
      Icon(approved ? Icons.check_circle_outline : Icons.block_outlined,
          color: approved ? pTeal : pMuted, size: 64),
      const SizedBox(height: 16),
      Text(
        approved
            ? tr('تم الربط', 'Device linked')
            : tr('تم رفض الطلب', 'Request denied'),
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white, fontSize: 20),
      ),
      const SizedBox(height: 8),
      Text(
        approved
            ? tr('الجهاز يدخل إلى حسابك خلال ثوانٍ. يمكن تسجيل خروجه لاحقًا من «الأجهزة المتصلة».',
                'The device signs in to your account within seconds. You can sign it out later from "Connected devices".')
            : tr('لم يدخل الجهاز إلى حسابك.',
                'The device was not signed in to your account.'),
        textAlign: TextAlign.center,
        style: const TextStyle(color: pMuted, fontSize: 15, height: 1.4),
      ),
      const SizedBox(height: 28),
      AccountSaveButton(
        label: tr('تم', 'Done'),
        busy: false,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final request = _request;
    final decision = _decision;
    return AccountPage(
      title: tr('ربط نظارة أو محطة', 'Link a device'),
      formKey: _formKey,
      children: decision != null
          ? _done(decision)
          : request != null
              ? _confirm(request)
              : _enterCode(),
    );
  }
}
