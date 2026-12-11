import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import 'account_service.dart';
import 'profile_api.dart';
import 'profile_theme.dart';

// عناصر مشتركة لشاشات «الحساب والأمان». نفس خلفية وحقول وأزرار شاشة تعديل الملف.

InputDecoration accountDecoration(String label,
        {Widget? suffixIcon, String? helper}) =>
    InputDecoration(
      labelText: label,
      labelStyle: const TextStyle(color: pMuted),
      helperText: helper,
      helperStyle: const TextStyle(color: pMuted),
      helperMaxLines: 3,
      errorMaxLines: 3,
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: pField.withValues(alpha: 0.78),
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(32),
        borderSide: const BorderSide(color: pNeonBlue, width: 1.1),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(32),
        borderSide: const BorderSide(color: pNeonCyan, width: 1.8),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(32),
        borderSide: const BorderSide(color: Colors.redAccent),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(32),
        borderSide: const BorderSide(color: Colors.redAccent),
      ),
    );

/// هيكل الشاشات: شريط علوي شفاف + الخلفية + عمود بعرض أقصى 520.
class AccountPage extends StatelessWidget {
  const AccountPage({
    super.key,
    required this.title,
    required this.children,
    this.formKey,
  });

  final String title;
  final List<Widget> children;
  final GlobalKey<FormState>? formKey;

  @override
  Widget build(BuildContext context) {
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    return Directionality(
      textDirection: appTextDirection,
      child: Scaffold(
        appBar: AppBar(backgroundColor: Colors.transparent, title: Text(title)),
        body: GradientBackground(
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
                  child: formKey == null
                      ? column
                      : AutofillGroup(child: Form(key: formKey, child: column)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AccountErrorBox extends StatelessWidget {
  const AccountErrorBox(this.message, {super.key});
  final String message;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(top: 16),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.redAccent),
        ),
        child: Text(message, style: const TextStyle(color: Colors.white)),
      );
}

class AccountSaveButton extends StatelessWidget {
  const AccountSaveButton({
    super.key,
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 54,
        child: ElevatedButton(
          onPressed: busy ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF079ACB),
            disabledBackgroundColor:
                const Color(0xFF079ACB).withValues(alpha: 0.4),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
          ),
          child: busy
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.4, color: Colors.white),
                )
              : Text(label,
                  style: const TextStyle(fontSize: 17, color: Colors.white)),
        ),
      );
}

Widget accountPasswordField({
  required TextEditingController controller,
  required String label,
  required bool hidden,
  required VoidCallback onToggle,
  required bool enabled,
  required Iterable<String> autofillHints,
  String? helper,
  String? Function(String?)? validator,
}) {
  return TextFormField(
    controller: controller,
    enabled: enabled,
    obscureText: hidden,
    autofillHints: autofillHints,
    style: const TextStyle(color: Colors.white),
    cursorColor: pNeonCyan,
    decoration: accountDecoration(
      label,
      helper: helper,
      suffixIcon: IconButton(
        tooltip: tr('إظهار أو إخفاء كلمة السر', 'Show or hide password'),
        onPressed: onToggle,
        icon: Icon(
          hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          color: pMuted,
        ),
      ),
    ),
    validator: validator,
  );
}

String? requiredCurrentPassword(String? value) =>
    (value == null || value.isEmpty)
        ? tr('أدخل كلمة السر الحالية', 'Enter your current password')
        : null;

/// سلوك مشترك لشاشات النماذج: حالة الحفظ، الخطأ، وانتهاء الجلسة.
mixin AccountFormBehaviour<T extends StatefulWidget> on State<T> {
  bool busy = false;
  String? error;

  ProfileApi get api;
  VoidCallback get onSessionExpired;

  Future<void> run(Future<void> Function() action,
      {void Function(AccountException e)? onRefused}) async {
    FocusScope.of(context).unfocus();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } on UnauthorizedException {
      await api.clearToken();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      onSessionExpired();
    } on AccountException catch (e) {
      if (!mounted) return;
      onRefused?.call(e);
      setState(() => error = e.message);
    } on ApiException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
