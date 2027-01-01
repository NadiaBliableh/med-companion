import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInput;
import 'services/auth_service.dart';
//import 'profile/profile_entry.dart';
import 'focus/focus_bar.dart';
import 'l10n/app_language.dart';
import 'legal/legal_screen.dart';
import 'shell/main_shell.dart';
import 'auth/verify_code_screen.dart';
import 'auth/forgot_password_screen.dart';
import 'auth/app_lock_screen.dart';
import 'profile/profile_theme.dart' show studyYearLabel, studyYearValues;
import 'ui/heartbeat/login_heart.dart';

void main() {
  runApp(const MedCompanionApp());
}

/// لقفل التطبيق بالبصمة: شاشة القفل تُعرَض فوق أي شاشة مفتوحة عند العودة للتطبيق.
final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

const Color backgroundColor = Color(0xFF050608);
const Color fieldColor = Color(0xFF031725);
const Color neonBlue = Color(0xFF00BFFF);
const Color neonCyan = Color(0xFF32DFFF);
const Color mutedText = Color(0xFF9DB8CB);

class MedCompanionApp extends StatelessWidget {
  const MedCompanionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLanguage,
      builder: (context, language, child) {
        final isEnglish = language == 'en';

        return MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: _navigatorKey,
          title: 'Med Companion',
          theme: ThemeData(
            brightness: Brightness.dark,
            scaffoldBackgroundColor: backgroundColor,
            useMaterial3: true,
          ),
          builder: (context, child) {
            return Directionality(
              textDirection:
                  isEnglish ? TextDirection.ltr : TextDirection.rtl,
              child: AppLockGuard(
                navigatorKey: _navigatorKey,
                loginBuilder: (_) => const LoginScreen(),
                // مؤقّت التركيز فوق كل الشاشات.
                child: FocusBarHost(child: child ?? const SizedBox.shrink()),
              ),
            );
          },
          // القفل بالبصمة مفعّل ⇒ شاشة القفل أولًا، وإلا شاشة الدخول كما كانت.
          home: AppStartScreen(
            loginBuilder: (_) => const LoginScreen(),
            homeBuilder: (_) => MainShell(
              loginBuilder: () => const LoginScreen(),
            ),
          ),
        );
      },
    );
  }
}


/// «Terms of Service» / «Privacy Policy» في شاشة التسجيل: تفتح صفحة النص.
Widget _legalLink(BuildContext context, String label, LegalDoc doc) => Semantics(
      link: true,
      child: GestureDetector(
        key: ValueKey('signup-${doc.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => LegalScreen(doc: doc)),
        ),
        child: _linkTarget(Text(
          label,
          style: const TextStyle(
            color: neonCyan,
            fontSize: 13,
            decoration: TextDecoration.underline,
            decorationColor: neonCyan,
          ),
        )),
      ),
    );

/// رابط نصي بمساحة لمس 44×44 على الأقل (الشكل نفسه).
Widget _linkTarget(Widget text) => ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      child: Align(widthFactor: 1, heightFactor: 1, child: text),
    );

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _hidePassword = true;

@override
void initState() {
  super.initState();
  appLanguage.addListener(_onLanguageChanged);
}

void _onLanguageChanged() {
  if (mounted) {
    setState(() {});
  }
}

  @override
void dispose() {
  appLanguage.removeListener(_onLanguageChanged);
  _emailController.dispose();
  _passwordController.dispose();
  super.dispose();
}

Future<void> _login() async {
  FocusScope.of(context).unfocus();

  if (!_formKey.currentState!.validate()) return;

  try {
    await AuthService.login(
      identifier: _emailController.text,
      password: _passwordController.text,
    );

    // دخول ناجح: يعرض النظام حفظ بيانات الدخول (Autofill).
    TextInput.finishAutofillContext();

    if (!mounted) return;

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => MainShell(
          loginBuilder: () => const LoginScreen(),
        ),
      ),
    );
  } catch (e) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          e.toString().replaceFirst('Exception: ', ''),
        ),
      ),
    );
  }
}

  InputDecoration _inputDecoration({
    required String hint,
    required IconData icon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(
        color: mutedText,
        fontSize: 15,
      ),
      prefixIcon: Icon(
        icon,
        color: const Color(0xFF83DFFF),
        size: 25,
      ),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: fieldColor.withValues(alpha: 0.78),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 20,
        vertical: 20,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(36),
        borderSide: const BorderSide(
          color: neonBlue,
          width: 1.1,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(36),
        borderSide: const BorderSide(
          color: neonCyan,
          width: 1.8,
        ),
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

  @override
  Widget build(BuildContext context) {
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
                child: AutofillGroup(
                  child: Form(
                  key: _formKey,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
  // Language switch
  LoginEntranceItem(step: 0, child: Align(
    alignment: AlignmentDirectional.centerEnd,
    child: TextButton.icon(
      onPressed: () {
        changeAppLanguage(isEnglish ? 'ar' : 'en');
      },
      icon: const Icon(
        Icons.language,
        color: neonCyan,
      ),
      label: Text(
        isEnglish ? 'العربية' : 'English',
        style: const TextStyle(
          color: neonCyan,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  )),

  // Glowing heart logo with soft fading edges

Container(
  height: 220,
  width: double.infinity,
  decoration: BoxDecoration(
    gradient: RadialGradient(
      colors: [
        neonBlue.withValues(alpha: 0.20),
        Colors.transparent,
      ],
      radius: 0.75,
    ),
  ),
  child: Center(
    // القلب النابض؛ الصورة الثابتة القديمة تبقى بديلًا إن تعذّر تحميله
    child: LoginHeart(
      height: 220,
      fallback: ShaderMask(
      shaderCallback: (Rect bounds) {
        return const RadialGradient(
          center: Alignment.center,
          radius: 0.75,
          colors: [
            Colors.white,
            Colors.transparent,
          ],
          stops: [0.55, 1.0],
        ).createShader(bounds);
      },
      blendMode: BlendMode.dstIn,
      child: Image.asset(
        'assets/heart.png',
        height: 210,
        fit: BoxFit.contain,
      ),
    ),
    ),
  ),
),

                      const SizedBox(height: 8),

                      const LoginEntranceItem(step: 0, child: Text(
                        'Med Companion',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 35,
                          fontWeight: FontWeight.w600,
                          color: neonCyan,
                          letterSpacing: 0.3,
                          shadows: [
                            Shadow(
                              color: neonBlue,
                              blurRadius: 20,
                            ),
                          ],
                        ),
                      )),

                      const SizedBox(height: 12),

                      LoginEntranceItem(step: 1, child: Text(
                        tr('صحتك، أولويتنا', 'Your health, our priority'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 16,
                          color: Color(0xFFB9D4E4),
                        ),
                      )),

                      const SizedBox(height: 42),

                      // University email
                      LoginEntranceItem(step: 2, child: TextFormField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        autofillHints: const [
                          AutofillHints.username,
                          AutofillHints.email,
                          AutofillHints.telephoneNumber,
                        ],
                        textInputAction: TextInputAction.next,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                        ),
                        cursorColor: neonCyan,
                        decoration: _inputDecoration(
hint: tr('البريد الإلكتروني أو رقم الجوال', 'Email or phone number'),                          icon: Icons.person_outline,
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
return tr('يرجى إدخال البريد الإلكتروني أو رقم الجوال', 'Please enter your email or phone number');                          }

                          final text = value.trim();
                          final valid = text.contains('@')
                              ? RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(text)
                              : RegExp(r'^\+?[0-9][0-9 ()-]{6,18}$').hasMatch(text);
                          if (!valid) {
                            return tr('أدخل بريدًا إلكترونيًا أو رقم جوال صحيحًا', 'Enter a valid email or phone number');
                          }

                          return null;
                        },
                      )),

                      const SizedBox(height: 18),

                      // Password
                      LoginEntranceItem(step: 3, child: TextFormField(
                        controller: _passwordController,
                        obscureText: _hidePassword,
                        autofillHints: const [AutofillHints.password],
                        textInputAction: TextInputAction.done,
                        onFieldSubmitted: (_) => _login(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                        ),
                        cursorColor: neonCyan,
                        decoration: _inputDecoration(
                          hint: tr('كلمة المرور', 'Password'),
                          icon: Icons.lock_outline,
                          suffixIcon: IconButton(
                            tooltip: tr('إظهار كلمة المرور أو إخفاؤها', 'Show or hide password'),
                            onPressed: () {
                              setState(() {
                                _hidePassword = !_hidePassword;
                              });
                            },
                            icon: Icon(
                              _hidePassword
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                              color: mutedText,
                            ),
                          ),
                        ),
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return tr('يرجى إدخال كلمة المرور', 'Please enter your password');
                          }

                          return null;
                        },
                      )),

                      // Forgot password (مساحة لمس 44، ضمن المسافة نفسها)
                      LoginEntranceItem(step: 4, child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => ForgotPasswordScreen(
                                  initialEmail: _emailController.text,
                                ),
                              ),
                            );
                          },
                          child: Text(
                            tr('نسيت كلمة المرور؟', 'Forgot password?'),
                            style: const TextStyle(
                              color: neonCyan,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      )),

                      const SizedBox(height: 5),

                      // Login button
                      LoginEntranceItem(step: 4, child: SizedBox(
                        height: 58,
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
                                color: neonBlue.withValues(alpha: 0.20),
                                blurRadius: 18,
                              ),
                            ],
                          ),
                          child: ElevatedButton(
                            onPressed: _login,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(32),
                              ),
                            ),
                            child: Text(
                              tr('تسجيل الدخول', 'Log in'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 19,
                              ),
                            ),
                          ),
                        ),
                      )),

                      const SizedBox(height: 28),

                      // Divider
                      LoginEntranceItem(step: 4, child: Row(
                        children: [
                          Expanded(
                            child: Divider(
                              color: Color(0xFF07536B),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: 18),
                            child: Text(
                              tr('أو', 'or'),
                              style: const TextStyle(color: neonCyan),
                            ),
                          ),
                          Expanded(
                            child: Divider(
                              color: Color(0xFF07536B),
                            ),
                          ),
                        ],
                      )),

                      const SizedBox(height: 26),

                      // Google button
                      LoginEntranceItem(step: 4, child: OutlinedButton.icon(
                        onPressed: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('قريباً', 'Coming soon')),
                            ),
                          );
                        },
                        icon: const Icon(
                          Icons.g_mobiledata,
                          size: 36,
                          color: Colors.white,
                        ),
                        label: Text(
                          tr('المتابعة باستخدام Google', 'Continue with Google'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(58),
                          side: const BorderSide(color: neonBlue),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(32),
                          ),
                        ),
                      )),
                      const SizedBox(height: 16),

                      // Navigate to Create Account
                      LoginEntranceItem(step: 4, child: Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            tr('ليس لديك حساب؟ ', 'Don’t have an account? '),
                            style: const TextStyle(
                              color: Color(0xFFB9D4E4),
                              fontSize: 13,
                            ),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const CreateAccountScreen(),
                                ),
                              );
                            },
                            child: _linkTarget(Text(
                              tr('إنشاء حساب', 'Sign up'),
                              style: const TextStyle(
                                color: neonCyan,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            )),
                          ),
                        ],
                      )),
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




class CreateAccountScreen extends StatefulWidget {
  const CreateAccountScreen({super.key});

  @override
  State<CreateAccountScreen> createState() => _CreateAccountScreenState();
}

class _CreateAccountScreenState extends State<CreateAccountScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  final _phoneController = TextEditingController();
  final _universityController =
      TextEditingController(text: 'An-Najah National University');

  bool _hidePassword = true;
  bool _hideConfirmPassword = true;
  bool _acceptedTerms = false;
  bool _researchConsent = false;
  bool _submitting = false;
  String? _studyYear;

  @override
  void dispose() {
    _phoneController.dispose();
    _universityController.dispose();
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  String? _requiredValidator(String? value) {
    if (value == null || value.trim().isEmpty) {
      return 'This field is required';
    }
    return null;
  }

  Widget _buildField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscureText = false,
    Widget? suffixIcon,
    TextInputType? keyboardType,
    String? Function(String?)? validator,
  }) {
    return TextFormField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      validator: validator ?? _requiredValidator,
      style: const TextStyle(color: Colors.white, fontSize: 15),
      cursorColor: neonCyan,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: mutedText, fontSize: 15),
        prefixIcon: Icon(icon, color: const Color(0xFF83DFFF), size: 25),
        suffixIcon: suffixIcon,
        filled: true,
        fillColor: fieldColor.withValues(alpha: 0.78),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 20,
        ),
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
      ),
    );
  }

  // نفس مظهر حقول _buildField، للقائمة المنسدلة (السنة الدراسية).
  InputDecoration _dropdownDecoration({
    required String hint,
    required IconData icon,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: mutedText, fontSize: 15),
      prefixIcon: Icon(icon, color: const Color(0xFF83DFFF), size: 25),
      filled: true,
      fillColor: fieldColor.withValues(alpha: 0.78),
      contentPadding: const EdgeInsets.symmetric(
        horizontal: 20,
        vertical: 20,
      ),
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

  Future<void> _submitForm() async {
  FocusScope.of(context).unfocus();

  if (!_formKey.currentState!.validate()) return;

  if (_passwordController.text != _confirmPasswordController.text) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Passwords do not match')),
    );
    return;
  }

  if (_passwordController.text.length < 15 ||
      _passwordController.text.length > 128) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Password must be between 15 and 128 characters'),
      ),
    );
    return;
  }

  if (!_acceptedTerms) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Please accept the Terms of Service'),
      ),
    );
    return;
  }

  if (_submitting) return;
  setState(() => _submitting = true);

  try {
    final result = await AuthService.signup(
      fullName: _nameController.text,
      email: _emailController.text,
      phone: _phoneController.text,
      password: _passwordController.text,
      studyYear: _studyYear!,
      university: _universityController.text,
      language: appLanguage.value,
      researchConsent: _researchConsent,
    );

    if (!mounted) return;

    // الحساب لا يُنشأ إلا بعد إدخال الرمز المرسَل للإيميل.
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VerifyCodeScreen(
          email: result['email'] as String,
          resendAfterSeconds:
              (result['resend_after_seconds'] as num?)?.toInt() ?? 60,
          codeTtlSeconds: (result['code_ttl_seconds'] as num?)?.toInt() ?? 600,
        ),
      ),
    );
  } on AuthException catch (e) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(e.message)),
    );
  } catch (e) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(tr('تعذّر الاتصال بالخادم. حاول مرة أخرى.',
            'Could not reach the server. Please try again.')),
      ),
    );
  } finally {
    if (mounted) setState(() => _submitting = false);
  }
}

  @override
  Widget build(BuildContext context) {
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
    height: 230,
    fit: BoxFit.contain,
  ),
),
                      const SizedBox(height: 12),
                      const Text(
                        'Create account',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 37,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.3,
                          foreground: null,
                          color: neonCyan,
                          shadows: [
                            Shadow(color: neonBlue, blurRadius: 20),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Join us and be part of something great!',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 15, color: Colors.white),
                      ),
                      const SizedBox(height: 30),

                      _buildField(
                        controller: _nameController,
                        hint: 'Full name',
                        icon: Icons.person_outline,
                      ),
                      const SizedBox(height: 14),

                      _buildField(
                        controller: _emailController,
                        hint: 'University email',
                        icon: Icons.mail_outline,
                        keyboardType: TextInputType.emailAddress,
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Please enter your email';
                          }
                          if (!RegExp(r'^[^@]+@[^@]+\.[^@]+$')
                              .hasMatch(value.trim())) {
                            return tr('يرجى إدخال بريد إلكتروني صحيح', 'Enter a valid email address');
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),

                      // Mobile number (always typed left-to-right)
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: _buildField(
                          controller: _phoneController,
                          hint: tr('رقم الجوال (مثال: 0599123456)',
                              'Mobile number (e.g. 0599123456)'),
                          icon: Icons.phone_iphone_outlined,
                          keyboardType: TextInputType.phone,
                          validator: (value) {
                            final digits =
                                (value ?? '').replaceAll(RegExp(r'[^0-9٠-٩]'), '');
                            if (digits.isEmpty) {
                              return tr('يرجى إدخال رقم الجوال',
                                  'Please enter your mobile number');
                            }
                            if (digits.length < 9 || digits.length > 15) {
                              return tr('رقم الجوال غير صالح',
                                  'Enter a valid mobile number');
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Study year
                      DropdownButtonFormField<String>(
                        initialValue: _studyYear,
                        isExpanded: true,
                        dropdownColor: fieldColor,
                        iconEnabledColor: mutedText,
                        style: const TextStyle(color: Colors.white, fontSize: 15),
                        decoration: _dropdownDecoration(
                          hint: tr('السنة الدراسية', 'Study year'),
                          icon: Icons.school_outlined,
                        ),
                        items: [
                          for (final year in studyYearValues)
                            DropdownMenuItem<String>(
                              value: year,
                              child: Text(studyYearLabel(year)),
                            ),
                        ],
                        onChanged: (value) => setState(() => _studyYear = value),
                        validator: (value) => value == null
                            ? tr('يرجى اختيار السنة الدراسية',
                                'Please choose your study year')
                            : null,
                      ),
                      const SizedBox(height: 14),

                      // University (optional)
                      _buildField(
                        controller: _universityController,
                        hint: tr('الجامعة (اختياري)', 'University (optional)'),
                        icon: Icons.account_balance_outlined,
                        validator: (_) => null,
                      ),
                      const SizedBox(height: 14),

                      _buildField(
                        controller: _passwordController,
                        hint: tr('كلمة المرور', 'Password'),
                        icon: Icons.lock_outline,
                        obscureText: _hidePassword,
                        suffixIcon: IconButton(
                          tooltip: 'Show or hide password',
                          onPressed: () {
                            setState(() => _hidePassword = !_hidePassword);
                          },
                          icon: Icon(
                            _hidePassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            color: mutedText,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      _buildField(
                        controller: _confirmPasswordController,
                        hint: 'Confirm password',
                        icon: Icons.lock_outline,
                        obscureText: _hideConfirmPassword,
                        suffixIcon: IconButton(
                          tooltip: 'Show or hide password',
                          onPressed: () {
                            setState(() {
                              _hideConfirmPassword = !_hideConfirmPassword;
                            });
                          },
                          icon: Icon(
                            _hideConfirmPassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            color: mutedText,
                          ),
                        ),
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return 'Please confirm your password';
                          }
                          if (value != _passwordController.text) {
                            return 'Passwords do not match';
                          }
                          return null;
                        },
                      ),

                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          tr('استخدم جملة سهلة تتذكرها — 15 حرفًا على الأقل.',
                              'Use a phrase you can remember — at least 15 characters.'),
                          style: const TextStyle(
                            color: Color(0xFFB9D4E4),
                            fontSize: 13,
                          ),
                        ),
                      ),

                      const SizedBox(height: 14),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Checkbox(
                            value: _acceptedTerms,
                            activeColor: neonBlue,
                            checkColor: Colors.white,
                            side: const BorderSide(color: neonCyan),
                            onChanged: (value) {
                              setState(() {
                                _acceptedTerms = value ?? false;
                              });
                            },
                          ),
                          Expanded(
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                const Text(
                                  'I agree to the ',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                                // I-001: الكلمتان تفتحان النص (مسودة)، بمساحة لمس 44.
                                _legalLink(context, 'Terms of Service', LegalDoc.terms),
                                const Text(
                                  ' and ',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                  ),
                                ),
                                _legalLink(context, 'Privacy Policy', LegalDoc.privacy),
                              ],
                            ),
                          ),
                        ],
                      ),

                      // Optional research consent
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Checkbox(
                            value: _researchConsent,
                            activeColor: neonBlue,
                            checkColor: Colors.white,
                            side: const BorderSide(color: neonCyan),
                            onChanged: (value) {
                              setState(() {
                                _researchConsent = value ?? false;
                              });
                            },
                          ),
                          Expanded(
                            child: Text(
                              tr('أوافق على استخدام بياناتي لأغراض البحث بشكل مجهول الهوية (اختياري)',
                                  'I agree to the anonymous use of my data for research (optional)'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),

                      const SizedBox(height: 12),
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
                            onPressed: _submitting ? null : _submitForm,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              shadowColor: Colors.transparent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(32),
                              ),
                            ),
                            child: Text(
                              tr('إنشاء حساب', 'Sign up'),
                              style: const TextStyle(
                                fontSize: 18,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),

                      const SizedBox(height: 25),
                      Row(
                        children: [
                          Expanded(child: Divider(color: Color(0xFF07536B))),
                          Padding(
                            padding: EdgeInsets.symmetric(horizontal: 18),
                            child: Text(
                              tr('أو', 'or'),
                              style: const TextStyle(color: neonCyan),
                            ),
                          ),
                          Expanded(child: Divider(color: Color(0xFF07536B))),
                        ],
                      ),
                      const SizedBox(height: 24),

                      OutlinedButton.icon(
                        onPressed: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(tr('قريباً', 'Coming soon')),
                            ),
                          );
                        },
                        icon: const Icon(
                          Icons.g_mobiledata,
                          size: 34,
                          color: Colors.white,
                        ),
                        label: Text(
                          tr('المتابعة باستخدام Google', 'Continue with Google'),
                          style: const TextStyle(color: Colors.white, fontSize: 15),
                        ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(56),
                          side: const BorderSide(color: neonBlue),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(32),
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Already have an account? ',
                            style: TextStyle(
                              color: Color(0xFFB9D4E4),
                              fontSize: 13,
                            ),
                          ),
                         GestureDetector(
  behavior: HitTestBehavior.opaque,
  onTap: () {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (context) => const LoginScreen(),
      ),
    );
  },
  child: _linkTarget(const Text(
    'Log in here',
    style: TextStyle(
      color: neonCyan,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
  )),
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
