import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_language.dart';
import '../main.dart';
import '../services/auth_service.dart';

// نسيت كلمة السر: (1) الإيميل ← رمز بالبريد، (2) الرمز + كلمة سر جديدة.
// نفس خلفية وألوان وحقول وأزرار شاشتَي الدخول وتأكيد الرمز.

String _connectionError() => tr('تعذّر الاتصال بالخادم. حاول مرة أخرى.',
    'Could not reach the server. Please try again.');

InputDecoration _decoration({
  required String hint,
  IconData? icon,
  Widget? suffixIcon,
  TextStyle? hintStyle,
}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: hintStyle ?? const TextStyle(color: mutedText, fontSize: 15),
    prefixIcon: icon == null
        ? null
        : Icon(icon, color: const Color(0xFF83DFFF), size: 25),
    suffixIcon: suffixIcon,
    errorMaxLines: 3,
    filled: true,
    fillColor: fieldColor.withValues(alpha: 0.78),
    contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(36),
      borderSide: const BorderSide(color: neonBlue, width: 1.1),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(36),
      borderSide: const BorderSide(color: neonCyan, width: 1.8),
    ),
    errorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(24),
      borderSide: const BorderSide(color: Colors.redAccent),
    ),
    focusedErrorBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(24),
      borderSide: const BorderSide(color: Colors.redAccent),
    ),
  );
}

/// الهيكل المشترك: الخلفية، القلب، العنوان، ثم محتوى الشاشة.
class _AuthPage extends StatelessWidget {
  const _AuthPage({
    required this.formKey,
    required this.title,
    required this.children,
  });

  final GlobalKey<FormState> formKey;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF020914), backgroundColor, Color(0xFF010306)],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 30),
                child: AutofillGroup(
                  child: Form(
                    key: formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ShaderMask(
                          shaderCallback: (rect) {
                            return const RadialGradient(
                              center: Alignment.center,
                              radius: 0.75,
                              colors: [Colors.white, Colors.transparent],
                              stops: [0.55, 1.0],
                            ).createShader(rect);
                          },
                          blendMode: BlendMode.dstIn,
                          child: Image.asset(
                            'assets/heart.png',
                            height: 180,
                            fit: BoxFit.contain,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 33,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.3,
                            color: neonCyan,
                            shadows: [Shadow(color: neonBlue, blurRadius: 20)],
                          ),
                        ),
                        const SizedBox(height: 12),
                        ...children,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 54,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(32),
          gradient: const LinearGradient(
            colors: [Color(0xFF079ACB), Color(0xFF08A9C7)],
          ),
          boxShadow: [
            BoxShadow(color: neonBlue.withValues(alpha: 0.18), blurRadius: 18),
          ],
        ),
        child: ElevatedButton(
          onPressed: busy ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(32),
            ),
          ),
          child: busy
              ? const SizedBox(
                  height: 22,
                  width: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: Colors.white,
                  ),
                )
              : Text(
                  label,
                  style: const TextStyle(fontSize: 18, color: Colors.white),
                ),
        ),
      ),
    );
  }
}

class _BackToLogin extends StatelessWidget {
  const _BackToLogin();

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      children: [
        Text(
          tr('تذكّرت كلمة السر؟ ', 'Remembered your password? '),
          style: const TextStyle(color: Color(0xFFB9D4E4), fontSize: 13),
        ),
        GestureDetector(
          onTap: () => Navigator.of(context).popUntil((route) => route.isFirst),
          child: Text(
            tr('تسجيل الدخول', 'Log in'),
            style: const TextStyle(
              color: neonCyan,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

/// الخطوة 1: الإيميل. الردّ واحد سواء كان للإيميل حساب أم لا.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _emailController = TextEditingController(
    text: widget.initialEmail.contains('@') ? widget.initialEmail.trim() : '',
  );
  bool _sending = false;

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _send() async {
    FocusScope.of(context).unfocus();
    if (_sending || !_formKey.currentState!.validate()) return;

    final email = _emailController.text.trim();
    setState(() => _sending = true);
    try {
      final result = await AuthService.requestPasswordReset(email: email);
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => ResetPasswordScreen(
            email: email,
            resendAfterSeconds:
                (result['resend_after_seconds'] as num?)?.toInt() ?? 60,
            codeTtlSeconds: (result['code_ttl_seconds'] as num?)?.toInt() ?? 600,
          ),
        ),
      );
    } on AuthException catch (e) {
      if (!mounted) return;
      _showMessage(e.message);
    } catch (_) {
      if (!mounted) return;
      _showMessage(_connectionError());
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return _AuthPage(
      formKey: _formKey,
      title: tr('نسيت كلمة السر', 'Forgot password'),
      children: [
        Text(
          tr('أدخل بريد حسابك وسنرسل لك رمزًا لتعيين كلمة سر جديدة.',
              'Enter the e-mail of your account and we will send you a code to set a new password.'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, color: Colors.white),
        ),
        const SizedBox(height: 30),
        TextFormField(
          controller: _emailController,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.username, AutofillHints.email],
          style: const TextStyle(color: Colors.white, fontSize: 15),
          cursorColor: neonCyan,
          onFieldSubmitted: (_) => _send(),
          decoration: _decoration(
            hint: tr('البريد الإلكتروني', 'Email'),
            icon: Icons.person_outline,
          ),
          validator: (value) {
            final text = (value ?? '').trim();
            if (text.isEmpty) {
              return tr('يرجى إدخال البريد الإلكتروني',
                  'Please enter your email');
            }
            if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)) {
              return tr('أدخل بريدًا إلكترونيًا صحيحًا',
                  'Enter a valid email address');
            }
            return null;
          },
        ),
        const SizedBox(height: 22),
        _PrimaryButton(
          label: tr('إرسال الرمز', 'Send code'),
          busy: _sending,
          onPressed: _send,
        ),
        const SizedBox(height: 24),
        const _BackToLogin(),
      ],
    );
  }
}

/// الخطوة 2: الرمز + كلمة السر الجديدة.
class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({
    super.key,
    required this.email,
    this.resendAfterSeconds = 60,
    this.codeTtlSeconds = 600,
  });

  final String email;
  final int resendAfterSeconds;
  final int codeTtlSeconds;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();

  Timer? _timer;
  int _secondsLeft = 0;
  bool _saving = false;
  bool _resending = false;
  bool _hidePassword = true;
  bool _hideConfirm = true;

  @override
  void initState() {
    super.initState();
    _startCountdown(widget.resendAfterSeconds);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codeController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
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

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();
    if (_saving || !_formKey.currentState!.validate()) return;

    setState(() => _saving = true);
    try {
      await AuthService.resetPassword(
        email: widget.email,
        code: _codeController.text.trim(),
        newPassword: _passwordController.text,
      );
      // يعرض النظام حفظ كلمة السر الجديدة (Autofill).
      TextInput.finishAutofillContext();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).popUntil((route) => route.isFirst);
      messenger.showSnackBar(SnackBar(
        content: Text(tr(
            'تم تغيير كلمة السر. سجّل الدخول بكلمة السر الجديدة.',
            'Your password was changed. Log in with the new password.')),
      ));
    } on AuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'code_expired') _codeController.clear();
      _showMessage(e.message);
    } catch (_) {
      if (!mounted) return;
      _showMessage(_connectionError());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _resend() async {
    if (_resending || _secondsLeft > 0) return;

    setState(() => _resending = true);
    try {
      final result =
          await AuthService.requestPasswordReset(email: widget.email);
      if (!mounted) return;
      _codeController.clear();
      _startCountdown((result['resend_after_seconds'] as num?)?.toInt() ?? 60);
      _showMessage(tr('أرسلنا رمزًا جديدًا إلى بريدك.',
          'We sent a new code to your e-mail.'));
    } on AuthException catch (e) {
      if (!mounted) return;
      _showMessage(e.message);
    } catch (_) {
      if (!mounted) return;
      _showMessage(_connectionError());
    } finally {
      if (mounted) setState(() => _resending = false);
    }
  }

  String get _resendLabel {
    if (_secondsLeft <= 0) return tr('إعادة إرسال الرمز', 'Resend code');
    final minutes = _secondsLeft ~/ 60;
    final seconds = (_secondsLeft % 60).toString().padLeft(2, '0');
    return tr('إعادة الإرسال بعد $minutes:$seconds',
        'Resend in $minutes:$seconds');
  }

  Widget _eye(bool hidden, VoidCallback onPressed) {
    return IconButton(
      tooltip: tr('إظهار أو إخفاء كلمة السر', 'Show or hide password'),
      onPressed: onPressed,
      icon: Icon(
        hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        color: mutedText,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final minutes = (widget.codeTtlSeconds / 60).round();

    return _AuthPage(
      formKey: _formKey,
      title: tr('كلمة سر جديدة', 'New password'),
      children: [
        Text(
          tr('إن كان لهذا البريد حساب، أرسلنا له رمزًا من 6 أرقام:',
              'If this e-mail has an account, we sent it a 6-digit code:'),
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 15, color: Colors.white),
        ),
        const SizedBox(height: 4),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            widget.email,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 15,
              color: neonCyan,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 26),

        // Code field (always left-to-right, digits only)
        Directionality(
          textDirection: TextDirection.ltr,
          child: TextFormField(
            controller: _codeController,
            autofocus: true,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.oneTimeCode],
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 26,
              letterSpacing: 10,
              fontWeight: FontWeight.w600,
            ),
            cursorColor: neonCyan,
            validator: (value) {
              if (value == null || value.trim().length != 6) {
                return tr(
                    'أدخل الرمز المكوّن من 6 أرقام', 'Enter the 6-digit code');
              }
              return null;
            },
            decoration: _decoration(
              hint: '------',
              hintStyle: const TextStyle(
                color: mutedText,
                fontSize: 26,
                letterSpacing: 10,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          tr('الرمز صالح لمدة $minutes دقائق. تفقّد مجلد الرسائل غير المرغوبة إن لم يصلك.',
              'The code is valid for $minutes minutes. Check your spam folder if it does not arrive.'),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFFB9D4E4), fontSize: 13),
        ),
        const SizedBox(height: 18),

        TextFormField(
          controller: _passwordController,
          obscureText: _hidePassword,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.newPassword],
          style: const TextStyle(color: Colors.white, fontSize: 15),
          cursorColor: neonCyan,
          decoration: _decoration(
            hint: tr('كلمة السر الجديدة (15 حرفًا على الأقل)',
                'New password (at least 15 characters)'),
            icon: Icons.lock_outline,
            suffixIcon: _eye(_hidePassword,
                () => setState(() => _hidePassword = !_hidePassword)),
          ),
          validator: (value) {
            final length = (value ?? '').length;
            if (length < 15 || length > 128) {
              return tr('كلمة السر يجب أن تكون بين 15 و128 حرفًا',
                  'Password must be between 15 and 128 characters');
            }
            return null;
          },
        ),
        const SizedBox(height: 18),
        TextFormField(
          controller: _confirmController,
          obscureText: _hideConfirm,
          textInputAction: TextInputAction.done,
          autofillHints: const [AutofillHints.newPassword],
          style: const TextStyle(color: Colors.white, fontSize: 15),
          cursorColor: neonCyan,
          onFieldSubmitted: (_) => _save(),
          decoration: _decoration(
            hint: tr('تأكيد كلمة السر الجديدة', 'Confirm new password'),
            icon: Icons.lock_outline,
            suffixIcon: _eye(_hideConfirm,
                () => setState(() => _hideConfirm = !_hideConfirm)),
          ),
          validator: (value) {
            if (value != _passwordController.text) {
              return tr('كلمتا السر غير متطابقتين', 'Passwords do not match');
            }
            return null;
          },
        ),

        const SizedBox(height: 22),
        _PrimaryButton(
          label: tr('تغيير كلمة السر', 'Change password'),
          busy: _saving,
          onPressed: _save,
        ),
        const SizedBox(height: 18),
        TextButton(
          onPressed: (_secondsLeft > 0 || _resending) ? null : _resend,
          child: Text(
            _resendLabel,
            style: TextStyle(
              color: _secondsLeft > 0 ? mutedText : neonCyan,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(height: 12),
        const _BackToLogin(),
      ],
    );
  }
}
