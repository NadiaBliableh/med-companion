import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_language.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../shell/main_shell.dart';

/// شاشة إدخال رمز تأكيد الإيميل (6 أرقام) بعد تعبئة نموذج إنشاء الحساب.
/// نفس خلفية وألوان وحقول شاشتَي الدخول وإنشاء الحساب.
class VerifyCodeScreen extends StatefulWidget {
  const VerifyCodeScreen({
    super.key,
    required this.email,
    this.resendAfterSeconds = 60,
    this.codeTtlSeconds = 600,
  });

  final String email;
  final int resendAfterSeconds;
  final int codeTtlSeconds;

  @override
  State<VerifyCodeScreen> createState() => _VerifyCodeScreenState();
}

class _VerifyCodeScreenState extends State<VerifyCodeScreen> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();

  Timer? _timer;
  int _secondsLeft = 0;
  bool _verifying = false;
  bool _resending = false;

  @override
  void initState() {
    super.initState();
    _startCountdown(widget.resendAfterSeconds);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _codeController.dispose();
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

  Future<void> _verify() async {
    FocusScope.of(context).unfocus();
    if (_verifying || !_formKey.currentState!.validate()) return;

    setState(() => _verifying = true);
    try {
      await AuthService.verifySignup(
        email: widget.email,
        code: _codeController.text.trim(),
        language: appLanguage.value,
      );

      if (!mounted) return;

      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => MainShell(
            loginBuilder: () => const LoginScreen(),
          ),
        ),
        (route) => false,
      );
    } on AuthException catch (e) {
      if (!mounted) return;
      if (e.code == 'code_expired') _codeController.clear();
      _showMessage(e.message);
    } catch (_) {
      if (!mounted) return;
      _showMessage(tr('تعذّر الاتصال بالخادم. حاول مرة أخرى.',
          'Could not reach the server. Please try again.'));
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  Future<void> _resend() async {
    if (_resending || _secondsLeft > 0) return;

    setState(() => _resending = true);
    try {
      final wait = await AuthService.resendSignupCode(
        email: widget.email,
        language: appLanguage.value,
      );
      if (!mounted) return;
      _codeController.clear();
      _startCountdown(wait);
      _showMessage(tr('أرسلنا رمزًا جديدًا إلى بريدك.',
          'We sent a new code to your e-mail.'));
    } on AuthException catch (e) {
      if (!mounted) return;
      if (e.retryAfterSeconds != null) _startCountdown(e.retryAfterSeconds!);
      _showMessage(e.message);
    } catch (_) {
      if (!mounted) return;
      _showMessage(tr('تعذّر الاتصال بالخادم. حاول مرة أخرى.',
          'Could not reach the server. Please try again.'));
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

  @override
  Widget build(BuildContext context) {
    final minutes = (widget.codeTtlSeconds / 60).round();

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF020914),
              backgroundColor,
              Color(0xFF010306),
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 30),
                child: Form(
                  key: _formKey,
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
                        tr('تأكيد البريد', 'Confirm your e-mail'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 33,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.3,
                          color: neonCyan,
                          shadows: [
                            Shadow(color: neonBlue, blurRadius: 20),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('أرسلنا رمزًا من 6 أرقام إلى',
                            'We sent a 6-digit code to'),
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
                      const SizedBox(height: 30),

                      // Code field (always left-to-right, digits only)
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: TextFormField(
                          controller: _codeController,
                          autofocus: true,
                          keyboardType: TextInputType.number,
                          textInputAction: TextInputAction.done,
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
                          onFieldSubmitted: (_) => _verify(),
                          validator: (value) {
                            if (value == null || value.trim().length != 6) {
                              return tr('أدخل الرمز المكوّن من 6 أرقام',
                                  'Enter the 6-digit code');
                            }
                            return null;
                          },
                          decoration: InputDecoration(
                            hintText: '------',
                            hintStyle: const TextStyle(
                              color: mutedText,
                              fontSize: 26,
                              letterSpacing: 10,
                            ),
                            filled: true,
                            fillColor: fieldColor.withValues(alpha: 0.78),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 20,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(36),
                              borderSide:
                                  const BorderSide(color: neonBlue, width: 1.1),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(36),
                              borderSide:
                                  const BorderSide(color: neonCyan, width: 1.8),
                            ),
                            errorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide:
                                  const BorderSide(color: Colors.redAccent),
                            ),
                            focusedErrorBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(24),
                              borderSide:
                                  const BorderSide(color: Colors.redAccent),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        tr('الرمز صالح لمدة $minutes دقائق. تفقّد مجلد الرسائل غير المرغوبة إن لم يصلك.',
                            'The code is valid for $minutes minutes. Check your spam folder if it does not arrive.'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFFB9D4E4),
                          fontSize: 13,
                        ),
                      ),

                      const SizedBox(height: 22),
                      SizedBox(
                        height: 54,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(32),
                            gradient: const LinearGradient(
                              colors: [
                                Color(0xFF079ACB),
                                Color(0xFF08A9C7),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: neonBlue.withValues(alpha: 0.18),
                                blurRadius: 18,
                              ),
                            ],
                          ),
                          child: ElevatedButton(
                            onPressed: _verifying ? null : _verify,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              disabledBackgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(32),
                              ),
                            ),
                            child: _verifying
                                ? const SizedBox(
                                    height: 22,
                                    width: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.4,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(
                                    tr('تأكيد وإنشاء الحساب',
                                        'Confirm and create account'),
                                    style: const TextStyle(
                                      fontSize: 18,
                                      color: Colors.white,
                                    ),
                                  ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 18),
                      TextButton(
                        onPressed:
                            (_secondsLeft > 0 || _resending) ? null : _resend,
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
                      Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          Text(
                            tr('البريد غير صحيح؟ ', 'Wrong e-mail? '),
                            style: const TextStyle(
                              color: Color(0xFFB9D4E4),
                              fontSize: 13,
                            ),
                          ),
                          GestureDetector(
                            onTap: () => Navigator.of(context).pop(),
                            child: Text(
                              tr('عدّل بياناتك', 'Edit your details'),
                              style: const TextStyle(
                                color: neonCyan,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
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
