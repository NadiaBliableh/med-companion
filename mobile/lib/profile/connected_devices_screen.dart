import 'package:flutter/material.dart';

import '../l10n/app_language.dart';
import 'account_service.dart';
import 'account_widgets.dart';
import 'profile_api.dart';
import 'profile_theme.dart';

/// «الأجهزة المتصلة»: الجلسات الفعّالة للحساب، مع تسجيل الخروج من جهاز واحد أو
/// من كل الأجهزة الأخرى. الجهاز الحالي معلَّم «هذا الجهاز» وبلا زر.
class ConnectedDevicesScreen extends StatefulWidget {
  const ConnectedDevicesScreen({
    super.key,
    required this.service,
    required this.onSessionExpired,
  });

  final AccountService service;
  final VoidCallback onSessionExpired;

  @override
  State<ConnectedDevicesScreen> createState() => _ConnectedDevicesScreenState();
}

class _ConnectedDevicesScreenState extends State<ConnectedDevicesScreen> {
  List<DeviceSession>? _devices;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _sessionExpired() async {
    await widget.service.api.clearToken();
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    widget.onSessionExpired();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final devices = await widget.service.listSessions();
      if (mounted) setState(() => _devices = devices);
    } on UnauthorizedException {
      await _sessionExpired();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// ينفّذ [action] ثم يعيد تحميل القائمة ويعرض [done].
  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      final devices = await widget.service.listSessions();
      if (!mounted) return;
      setState(() => _devices = devices);
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(done)));
    } on UnauthorizedException {
      await _sessionExpired();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
      // الجهاز قد يكون سُجّل خروجه من مكان آخر: القائمة تُحدَّث لتطابق الخادم.
      try {
        final devices = await widget.service.listSessions();
        if (mounted) setState(() => _devices = devices);
      } catch (_) {}
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOutOthers() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Directionality(
        textDirection: appTextDirection,
        child: AlertDialog(
          title: Text(tr('تسجيل الخروج من كل الأجهزة الأخرى؟',
              'Sign out of all other devices?')),
          content: Text(tr(
              'سيبقى هذا الجهاز فقط داخل الحساب.',
              'Only this device will stay signed in.')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(tr('إلغاء', 'Cancel')),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(tr('تسجيل الخروج', 'Sign out')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;
    await _run(
      widget.service.revokeOtherSessions,
      tr('تم تسجيل الخروج من الأجهزة الأخرى',
          'Signed out of the other devices'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final devices = _devices;
    final hasOthers = devices != null && devices.any((d) => !d.current);
    return AccountPage(
      title: tr('الأجهزة المتصلة', 'Connected devices'),
      children: [
        if (devices == null && _error == null)
          const Padding(
            padding: EdgeInsets.only(top: 60),
            child: Center(child: CircularProgressIndicator(color: pTeal)),
          ),
        if (_error != null) ...[
          AccountErrorBox(_error!),
          const SizedBox(height: 12),
          if (devices == null)
            Center(
              child: OutlinedButton(
                  onPressed: _load,
                  child: Text(tr('إعادة المحاولة', 'Retry'))),
            ),
        ],
        if (devices != null) ...[
          Container(
            decoration: cardDecoration(),
            child: Column(
              children: [
                for (var i = 0; i < devices.length; i++) ...[
                  if (i > 0) const Divider(height: 1, color: pCardBorder),
                  _DeviceTile(
                    device: devices[i],
                    enabled: !_busy,
                    onSignOut: () => _run(
                      () => widget.service.revokeSession(devices[i].id),
                      tr('تم تسجيل الخروج من الجهاز', 'Device signed out'),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (hasOthers) ...[
            const SizedBox(height: 20),
            Center(
              child: OutlinedButton(
                onPressed: _busy ? null : _signOutOthers,
                child: Text(tr('تسجيل الخروج من كل الأجهزة الأخرى',
                    'Sign out of all other devices')),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

/// «اليوم 14:05»، «أمس 09:30»، أو التاريخ.
String _lastUsed(DateTime time) {
  final local = time.toLocal();
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final clock = '${two(local.hour)}:${two(local.minute)}';
  final days = DateTime(now.year, now.month, now.day)
      .difference(DateTime(local.year, local.month, local.day))
      .inDays;
  if (days <= 0) return tr('اليوم $clock', 'Today $clock');
  if (days == 1) return tr('أمس $clock', 'Yesterday $clock');
  return '${local.year}-${two(local.month)}-${two(local.day)}';
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({
    required this.device,
    required this.enabled,
    required this.onSignOut,
  });

  final DeviceSession device;
  final bool enabled;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final kind = device.isStation
        ? tr('صفحة المحطة', 'Station page')
        : tr('التطبيق', 'App');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Icon(
            device.isStation ? Icons.computer_outlined : Icons.smartphone,
            color: pMuted,
            size: 24,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // اسم الجهاز لاتيني دائمًا ("Chrome on Windows").
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    device.label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$kind · ${tr('آخر استخدام', 'Last used')}: ${_lastUsed(device.lastSeenAt)}',
                  style: const TextStyle(color: pMuted, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (device.current)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: pCardBorder),
              ),
              child: Text(tr('هذا الجهاز', 'This device'),
                  style: const TextStyle(color: pMuted, fontSize: 11)),
            )
          else
            TextButton(
              onPressed: enabled ? onSignOut : null,
              child: Text(tr('تسجيل الخروج', 'Sign out')),
            ),
        ],
      ),
    );
  }
}
