import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import '../services/app_lock.dart';
import 'account_forms.dart';
import 'account_service.dart';
import 'account_widgets.dart';
import 'connected_devices_screen.dart';
import 'pair_device_screen.dart';
import 'profile_api.dart';
import 'profile_theme.dart';

/// صف في «الحساب والأمان». لإضافة صف جديد يكفي إضافة عنصر إلى القائمة في
/// [_AccountSecurityScreenState._rows].
class _SecurityRow {
  const _SecurityRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.open,
    this.badge,
  });

  final IconData icon;
  final String title;
  final String value;
  final Future<Object?> Function() open;

  /// شارة صغيرة بجانب القيمة (مثل «غير متحقق»)، أو null.
  final String? badge;
}

/// «الحساب والأمان»: قائمة صفوف، كل صف يفتح شاشة صغيرة خاصة به.
class AccountSecurityScreen extends StatefulWidget {
  const AccountSecurityScreen({
    super.key,
    required this.api,
    required this.onSessionExpired,
  });

  final ProfileApi api;
  final VoidCallback onSessionExpired;

  @override
  State<AccountSecurityScreen> createState() => _AccountSecurityScreenState();
}

class _AccountSecurityScreenState extends State<AccountSecurityScreen> {
  late final AccountService _service = AccountService(widget.api);
  AccountInfo? _account;
  String? _error;
  bool _changed = false;

  // قفل التطبيق بالبصمة / Face ID: الصف يظهر فقط إن كان الجهاز يدعمه.
  bool _lockSupported = false;
  bool _lockEnabled = false;
  bool _lockBusy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _loadLock();
  }

  Future<void> _loadLock() async {
    final supported = await AppLock.isSupported();
    final enabled = supported && await AppLock.isEnabled();
    if (!mounted) return;
    setState(() {
      _lockSupported = supported;
      _lockEnabled = enabled;
    });
  }

  /// التفعيل يحتاج تحققًا ناجحًا واحدًا بالبصمة؛ الإيقاف يمسح التوكن المحفوظ.
  Future<void> _setLock(bool on) async {
    if (_lockBusy) return;
    setState(() => _lockBusy = true);
    String message;
    if (!on) {
      await AppLock.disable();
      _lockEnabled = false;
      message = tr('تم إيقاف قفل التطبيق', 'App lock turned off');
    } else {
      switch (await AppLock.authenticate()) {
        case AppLockResult.success:
          final token = await widget.api.readToken();
          _lockEnabled =
              token != null && token.isNotEmpty && await AppLock.enable(token);
          message = _lockEnabled
              ? tr('تم تفعيل قفل التطبيق', 'App lock turned on')
              : tr('تعذّر تفعيل القفل على هذا الجهاز',
                  'Could not turn on the lock on this device');
        case AppLockResult.unavailable:
          message = tr(
              'لا توجد بصمة أو وجه مسجَّل على هذا الجهاز. يمكن إضافتها من إعدادات الجهاز.',
              'No fingerprint or face is set up on this device. You can add one in the device settings.');
        case AppLockResult.lockedOut:
          message = tr('محاولات كثيرة. يمكن المحاولة بعد قليل.',
              'Too many attempts. Try again shortly.');
        case AppLockResult.failed:
          message = tr('لم يتم التحقق، فلم يُفعَّل القفل.',
              'Not verified, so the lock was not turned on.');
      }
    }
    if (!mounted) return;
    setState(() => _lockBusy = false);
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final account = await _service.getAccount();
      if (mounted) setState(() => _account = account);
    } on UnauthorizedException {
      await widget.api.clearToken();
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      widget.onSessionExpired();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<Object?> _push(Widget screen) => Navigator.of(context)
      .push<Object?>(MaterialPageRoute(builder: (_) => screen));

  List<_SecurityRow> _rows(AccountInfo account) => [
        _SecurityRow(
          icon: Icons.lock_outline,
          title: tr('كلمة السر', 'Password'),
          value: '••••••••',
          open: () => _push(ChangePasswordScreen(
            service: _service,
            email: account.email,
            onSessionExpired: widget.onSessionExpired,
          )),
        ),
        _SecurityRow(
          icon: Icons.mail_outline,
          title: tr('البريد الإلكتروني', 'Email'),
          value: account.email,
          open: () => _push(ChangeEmailScreen(
            service: _service,
            currentEmail: account.email,
            onSessionExpired: widget.onSessionExpired,
          )),
        ),
        _SecurityRow(
          icon: Icons.phone_outlined,
          title: tr('رقم الجوال', 'Phone number'),
          value: account.phone ?? tr('غير مضاف', 'Not added'),
          // التحقق بالـSMS غير مفعّل بعد: شارة فقط، بلا زر تحقق.
          badge: (account.phone != null && !account.phoneVerified)
              ? tr('غير متحقق', 'Not verified')
              : null,
          open: () => _push(ChangePhoneScreen(
            service: _service,
            currentPhone: account.phone,
            onSessionExpired: widget.onSessionExpired,
          )),
        ),
        _SecurityRow(
          icon: Icons.devices_outlined,
          title: tr('الأجهزة المتصلة', 'Connected devices'),
          value: '',
          open: () => _push(ConnectedDevicesScreen(
            service: _service,
            onSessionExpired: widget.onSessionExpired,
          )),
        ),
        _SecurityRow(
          icon: Icons.link,
          title: tr('ربط نظارة أو محطة', 'Link a device'),
          value: '',
          open: () => _push(PairDeviceScreen(
            service: _service,
            onSessionExpired: widget.onSessionExpired,
          )),
        ),
      ];

  Future<void> _open(_SecurityRow row) async {
    final result = await row.open();
    if (!mounted || result == null) return;
    if (result is AccountInfo) {
      setState(() {
        _account = result;
        _changed = true;
      });
    }
    // رسالة سابقة (مثل «أرسلنا رمزًا جديدًا») لا تؤخّر رسالة الحفظ.
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(content: Text(tr('تم حفظ التغيير', 'Change saved'))),
      );
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    final rows = account == null ? const <_SecurityRow>[] : _rows(account);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        // الشاشة السابقة تعرف إن تغيّر الإيميل أو الجوال لتحدّث نفسها.
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: AccountPage(
        title: tr('الحساب والأمان', 'Account & security'),
        children: [
          if (account == null && _error == null)
            const Padding(
              padding: EdgeInsets.only(top: 60),
              child: Center(child: CircularProgressIndicator(color: pTeal)),
            ),
          if (_error != null) ...[
            Text(_error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 12),
            Center(
              child: OutlinedButton(
                  onPressed: _load,
                  child: Text(tr('إعادة المحاولة', 'Retry'))),
            ),
          ],
          if (account != null)
            Container(
              decoration: cardDecoration(),
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) const Divider(height: 1, color: pCardBorder),
                    _RowTile(row: rows[i], onTap: () => _open(rows[i])),
                  ],
                  if (_lockSupported) ...[
                    const Divider(height: 1, color: pCardBorder),
                    _LockTile(
                      enabled: _lockEnabled,
                      onChanged: _lockBusy ? null : _setLock,
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// صف «قفل التطبيق بالبصمة / Face ID»: مفتاح تشغيل بدل السهم.
class _LockTile extends StatelessWidget {
  const _LockTile({required this.enabled, required this.onChanged});
  final bool enabled;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.fingerprint, color: pMuted, size: 24),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('قفل التطبيق بالبصمة / Face ID',
                      'App lock with fingerprint / Face ID'),
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                ),
                const SizedBox(height: 2),
                Text(
                  tr('يُطلَب الفتح عند تشغيل التطبيق وبعد دقيقتين في الخلفية',
                      'Asked when the app opens and after 2 minutes in the background'),
                  style: const TextStyle(color: pMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            key: const ValueKey('app-lock-switch'),
            value: enabled,
            onChanged: onChanged,
            activeThumbColor: pTeal,
          ),
        ],
      ),
    );
  }
}

class _RowTile extends StatelessWidget {
  const _RowTile({required this.row, required this.onTap});
  final _SecurityRow row;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Row(
          children: [
            Icon(row.icon, color: pMuted, size: 24),
            const SizedBox(width: 14),
            Text(row.title,
                style: const TextStyle(color: Colors.white, fontSize: 16)),
            const SizedBox(width: 12),
            Expanded(
              // الإيميل والرقم دائمًا من اليسار لليمين، ومحاذاتهما لطرف الصف.
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  row.value,
                  textAlign: isEnglish ? TextAlign.right : TextAlign.left,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: pMuted, fontSize: 14),
                ),
              ),
            ),
            if (row.badge != null) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: pCardBorder),
                ),
                child: Text(row.badge!,
                    style: const TextStyle(color: pMuted, fontSize: 11)),
              ),
            ],
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, color: pMuted, size: 22),
          ],
        ),
      ),
    );
  }
}
