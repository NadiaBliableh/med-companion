import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_language.dart';
import 'account_service.dart';
import 'account_widgets.dart';
import 'profile_api.dart';
import 'profile_theme.dart';

// شاشات «الحساب والأمان»: تغيير كلمة السر، الإيميل (برمز)، رقم الجوال.

// ------------------------------------------------------------------ كلمة السر

class ChangePasswordScreen extends StatefulWidget {
  const ChangePasswordScreen({
    super.key,
    required this.service,
    required this.email,
    required this.onSessionExpired,
  });

  final AccountService service;
  final String email;
  final VoidCallback onSessionExpired;

  @override
  State<ChangePasswordScreen> createState() => _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends State<ChangePasswordScreen>
    with AccountFormBehaviour {
  final _formKey = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _hideCurrent = true;
  bool _hideNew = true;
  bool _hideConfirm = true;

  @override
  ProfileApi get api => widget.service.api;
  @override
  VoidCallback get onSessionExpired => widget.onSessionExpired;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy || !_formKey.currentState!.validate()) return;
    await run(() async {
      await widget.service.changePassword(
        currentPassword: _current.text,
        newPassword: _new.text,
      );
      TextInput.finishAutofillContext(); // يعرض النظام حفظ كلمة السر الجديدة
      if (mounted) Navigator.of(context).pop(true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AccountPage(
      title: tr('تغيير كلمة السر', 'Change password'),
      formKey: _formKey,
      children: [
        accountPasswordField(
          controller: _current,
          label: tr('كلمة السر الحالية', 'Current password'),
          hidden: _hideCurrent,
          onToggle: () => setState(() => _hideCurrent = !_hideCurrent),
          enabled: !busy,
          autofillHints: const [AutofillHints.password],
          validator: requiredCurrentPassword,
        ),
        const SizedBox(height: 14),
        accountPasswordField(
          controller: _new,
          label: tr('كلمة السر الجديدة', 'New password'),
          helper: tr('15 حرفًا على الأقل. جملة من عدة كلمات أسهل وأقوى.',
              'At least 15 characters. A phrase of several words is easier and stronger.'),
          hidden: _hideNew,
          onToggle: () => setState(() => _hideNew = !_hideNew),
          enabled: !busy,
          autofillHints: const [AutofillHints.newPassword],
          validator: (value) {
            final length = (value ?? '').length;
            if (length < 15 || length > 128) {
              return tr('كلمة السر يجب أن تكون بين 15 و128 حرفًا',
                  'Password must be between 15 and 128 characters');
            }
            if (value == _current.text) {
              return tr('كلمة السر الجديدة يجب أن تختلف عن الحالية',
                  'The new password must be different from the current one');
            }
            return null;
          },
        ),
        const SizedBox(height: 14),
        accountPasswordField(
          controller: _confirm,
          label: tr('تأكيد كلمة السر الجديدة', 'Confirm new password'),
          hidden: _hideConfirm,
          onToggle: () => setState(() => _hideConfirm = !_hideConfirm),
          enabled: !busy,
          autofillHints: const [AutofillHints.newPassword],
          validator: (value) => value != _new.text
              ? tr('كلمتا السر غير متطابقتين', 'Passwords do not match')
              : null,
        ),
        const SizedBox(height: 14),
        Text(
          tr('بعد التغيير يُسجَّل خروجك من الأجهزة الأخرى، وتبقى داخلًا على هذا الجهاز.',
              'After the change you are signed out of your other devices and stay signed in on this one.'),
          style: const TextStyle(color: pMuted, fontSize: 13),
        ),
        if (error != null) AccountErrorBox(error!),
        const SizedBox(height: 24),
        AccountSaveButton(
          label: tr('حفظ كلمة السر', 'Save password'),
          busy: busy,
          onPressed: _save,
        ),
      ],
    );
  }
}

// ------------------------------------------------------------------ الإيميل

class ChangeEmailScreen extends StatefulWidget {
  const ChangeEmailScreen({
    super.key,
    required this.service,
    required this.currentEmail,
    required this.onSessionExpired,
  });

  final AccountService service;
  final String currentEmail;
  final VoidCallback onSessionExpired;

  @override
  State<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends State<ChangeEmailScreen>
    with AccountFormBehaviour {
  final _formKey = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _email = TextEditingController();
  final _code = TextEditingController();
  bool _hidePassword = true;

  /// null = الخطوة 1 (الإيميل الجديد + كلمة السر)، وإلا الخطوة 2 (الرمز).
  String? _pendingEmail;
  int _codeMinutes = 10;
  Timer? _timer;
  int _secondsLeft = 0;

  @override
  ProfileApi get api => widget.service.api;
  @override
  VoidCallback get onSessionExpired => widget.onSessionExpired;

  @override
  void dispose() {
    _timer?.cancel();
    _password.dispose();
    _email.dispose();
    _code.dispose();
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _timer?.cancel();
    setState(() => _secondsLeft = seconds < 0 ? 0 : seconds);
    if (_secondsLeft == 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) return;
      setState(() => _secondsLeft -= 1);
      if (_secondsLeft <= 0) timer.cancel();
    });
  }

  Future<void> _sendCode() async {
    if (busy || !_formKey.currentState!.validate()) return;
    await run(() async {
      final result = await widget.service.startEmailChange(
        currentPassword: _password.text,
        newEmail: _email.text,
      );
      if (!mounted) return;
      _password.clear();
      setState(() {
        _pendingEmail = (result['email'] ?? _email.text.trim()) as String;
        _codeMinutes =
            (((result['code_ttl_seconds'] as num?)?.toInt() ?? 600) / 60)
                .round();
      });
      _startCountdown((result['resend_after_seconds'] as num?)?.toInt() ?? 60);
    });
  }

  Future<void> _verify() async {
    if (busy || !_formKey.currentState!.validate()) return;
    await run(() async {
      final account = await widget.service.verifyEmailChange(_code.text.trim());
      if (mounted) Navigator.of(context).pop(account);
    }, onRefused: (e) {
      if (e.code == 'code_expired') _code.clear();
    });
  }

  Future<void> _resend() async {
    if (busy || _secondsLeft > 0) return;
    await run(() async {
      final wait = await widget.service.resendEmailCode();
      if (!mounted) return;
      _code.clear();
      _startCountdown(wait);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(tr('أرسلنا رمزًا جديدًا إلى بريدك الجديد.',
            'We sent a new code to your new e-mail.')),
      ));
    }, onRefused: (e) {
      if (e.retryAfterSeconds != null) _startCountdown(e.retryAfterSeconds!);
    });
  }

  String get _resendLabel {
    if (_secondsLeft <= 0) return tr('إعادة إرسال الرمز', 'Resend code');
    final minutes = _secondsLeft ~/ 60;
    final seconds = (_secondsLeft % 60).toString().padLeft(2, '0');
    return tr('إعادة الإرسال بعد $minutes:$seconds',
        'Resend in $minutes:$seconds');
  }

  List<Widget> _stepOne() => [
        InputDecorator(
          decoration: accountDecoration(
              tr('البريد الإلكتروني الحالي', 'Current email')),
          child: Text(widget.currentEmail,
              style: const TextStyle(color: pMuted)),
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: _email,
          enabled: !busy,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          style: const TextStyle(color: Colors.white),
          cursorColor: pNeonCyan,
          decoration:
              accountDecoration(tr('البريد الإلكتروني الجديد', 'New email')),
          validator: (value) {
            final text = (value ?? '').trim();
            if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)) {
              return tr('أدخل بريدًا إلكترونيًا صحيحًا',
                  'Enter a valid email address');
            }
            if (text.toLowerCase() == widget.currentEmail.toLowerCase()) {
              return tr('هذا هو بريد حسابك الحالي',
                  'This is already the e-mail of your account');
            }
            return null;
          },
        ),
        const SizedBox(height: 14),
        accountPasswordField(
          controller: _password,
          label: tr('كلمة السر الحالية', 'Current password'),
          hidden: _hidePassword,
          onToggle: () => setState(() => _hidePassword = !_hidePassword),
          enabled: !busy,
          autofillHints: const [AutofillHints.password],
          validator: requiredCurrentPassword,
        ),
        const SizedBox(height: 14),
        Text(
          tr('سنرسل رمزًا إلى البريد الجديد. بريد حسابك لا يتغيّر إلا بعد إدخال الرمز، وبعدها يُسجَّل خروجك من الأجهزة الأخرى.',
              'We will send a code to the new e-mail. Your account e-mail changes only after you enter it, and you are then signed out of your other devices.'),
          style: const TextStyle(color: pMuted, fontSize: 13),
        ),
        if (error != null) AccountErrorBox(error!),
        const SizedBox(height: 24),
        AccountSaveButton(
          label: tr('إرسال الرمز', 'Send code'),
          busy: busy,
          onPressed: _sendCode,
        ),
      ];

  List<Widget> _stepTwo() => [
        Text(
          tr('أرسلنا رمزًا من 6 أرقام إلى', 'We sent a 6-digit code to'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 15),
        ),
        const SizedBox(height: 4),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            _pendingEmail!,
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: pNeonCyan, fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 20),
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextFormField(
            controller: _code,
            enabled: !busy,
            autofocus: true,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              letterSpacing: 10,
              fontWeight: FontWeight.w600,
            ),
            cursorColor: pNeonCyan,
            onFieldSubmitted: (_) => _verify(),
            decoration: accountDecoration(tr('الرمز', 'Code')),
            validator: (value) => (value == null || value.trim().length != 6)
                ? tr('أدخل الرمز المكوّن من 6 أرقام', 'Enter the 6-digit code')
                : null,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          tr('الرمز صالح لمدة $_codeMinutes دقائق. تفقّد مجلد الرسائل غير المرغوبة إن لم يصلك.',
              'The code is valid for $_codeMinutes minutes. Check your spam folder if it does not arrive.'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: pMuted, fontSize: 13),
        ),
        if (error != null) AccountErrorBox(error!),
        const SizedBox(height: 24),
        AccountSaveButton(
          label: tr('تأكيد وتغيير البريد', 'Confirm and change e-mail'),
          busy: busy,
          onPressed: _verify,
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: (_secondsLeft > 0 || busy) ? null : _resend,
          child: Text(
            _resendLabel,
            style: TextStyle(
              color: _secondsLeft > 0 ? pMuted : pNeonCyan,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        TextButton(
          onPressed: busy
              ? null
              : () {
                  _timer?.cancel();
                  setState(() {
                    _pendingEmail = null;
                    error = null;
                    _code.clear();
                  });
                },
          child: Text(
            tr('استعمال بريد آخر', 'Use a different e-mail'),
            style: const TextStyle(color: pNeonCyan, fontSize: 13),
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    return AccountPage(
      title: tr('تغيير البريد الإلكتروني', 'Change email'),
      formKey: _formKey,
      children: _pendingEmail == null ? _stepOne() : _stepTwo(),
    );
  }
}

// ------------------------------------------------------------------ الجوال

class ChangePhoneScreen extends StatefulWidget {
  const ChangePhoneScreen({
    super.key,
    required this.service,
    required this.currentPhone,
    required this.onSessionExpired,
  });

  final AccountService service;
  final String? currentPhone;
  final VoidCallback onSessionExpired;

  @override
  State<ChangePhoneScreen> createState() => _ChangePhoneScreenState();
}

class _ChangePhoneScreenState extends State<ChangePhoneScreen>
    with AccountFormBehaviour {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _hidePassword = true;

  @override
  ProfileApi get api => widget.service.api;
  @override
  VoidCallback get onSessionExpired => widget.onSessionExpired;

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (busy || !_formKey.currentState!.validate()) return;
    await run(() async {
      final account = await widget.service.changePhone(
        currentPassword: _password.text,
        phone: _phone.text,
      );
      if (mounted) Navigator.of(context).pop(account);
    });
  }

  @override
  Widget build(BuildContext context) {
    final align = isEnglish ? TextAlign.left : TextAlign.right;
    return AccountPage(
      title: tr('تغيير رقم الجوال', 'Change phone number'),
      formKey: _formKey,
      children: [
        if (widget.currentPhone != null) ...[
          InputDecorator(
            decoration: accountDecoration(
                tr('رقم الجوال الحالي', 'Current phone number')),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Text(widget.currentPhone!,
                  textAlign: align, style: const TextStyle(color: pMuted)),
            ),
          ),
          const SizedBox(height: 14),
        ],
        TextFormField(
          controller: _phone,
          enabled: !busy,
          keyboardType: TextInputType.phone,
          autofillHints: const [AutofillHints.telephoneNumber],
          textDirection: TextDirection.ltr,
          textAlign: align,
          style: const TextStyle(color: Colors.white),
          cursorColor: pNeonCyan,
          decoration: accountDecoration(
            tr('رقم الجوال الجديد', 'New phone number'),
            helper: tr('مثال: 0599123456، أو مع مفتاح الدولة للأرقام الدولية.',
                'Example: 0599123456, or with the country code for international numbers.'),
          ),
          validator: (value) {
            final digits = (value ?? '').replaceAll(RegExp(r'\D'), '');
            if (digits.length < 9 || digits.length > 15) {
              return tr('أدخل رقم جوال صحيحًا', 'Enter a valid phone number');
            }
            return null;
          },
        ),
        const SizedBox(height: 14),
        accountPasswordField(
          controller: _password,
          label: tr('كلمة السر الحالية', 'Current password'),
          hidden: _hidePassword,
          onToggle: () => setState(() => _hidePassword = !_hidePassword),
          enabled: !busy,
          autofillHints: const [AutofillHints.password],
          validator: requiredCurrentPassword,
        ),
        if (error != null) AccountErrorBox(error!),
        const SizedBox(height: 24),
        AccountSaveButton(
          label: tr('حفظ الرقم', 'Save number'),
          busy: busy,
          onPressed: _save,
        ),
      ],
    );
  }
}
