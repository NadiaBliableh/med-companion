// بطاقة «مدينتي» في الملف الشخصي. صورة محفوظة على الجهاز فقط: الصفحة ثلاثية الأبعاد لا
// تُحمَّل هنا أبدًا.
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../focus/focus_button.dart';
import '../focus/focus_controller.dart';
import '../l10n/app_language.dart';
import '../profile/profile_api.dart';
import '../profile/profile_theme.dart';
import '../ui/adaptive.dart';
import 'city_controller.dart';
import 'city_models.dart';
import 'city_screen.dart';

class CityCard extends StatelessWidget {
  const CityCard({super.key, required this.api, required this.onSignedOut, this.controller});
  final ProfileApi api;
  final VoidCallback onSignedOut;
  final CityController? controller; // للاختبارات

  static const double _sideBySideFrom = 520;

  @override
  Widget build(BuildContext context) {
    final c = controller ?? CityController.of(api);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final state = c.state;
        if (state != null && state.totalSeconds > 0) return _filled(context, c, state);
        return _simple(context, c, state);
      },
    );
  }

  static const _title = TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600);
  static const _body = TextStyle(color: pMuted, fontSize: 14, height: 1.4);

  /// قبل أول جلسة، أو قبل وصول الحالة، أو تعذّرها بلا نسخة محفوظة.
  Widget _simple(BuildContext context, CityController c, CityState? state) {
    final (String key, String text, Widget? button) = state != null
        ? (
            'city-card-empty',
            tr('مدينتك تبدأ بجلسة واحدة', 'Your city starts with one session'),
            ListenableBuilder(
              listenable: FocusController.of(api),
              builder: (_, _) => ElevatedButton.icon(
                key: const ValueKey('city-start'),
                // أثناء جلسة: لا شيء يبدأ، والمؤقّت في الأعلى.
                onPressed: FocusController.of(api).active == null ? FocusController.of(api).start : null,
                style: focusPrimary,
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(tr('بدء التركيز', 'Start focus'),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          )
        : c.loaded
            ? (
                'city-card-unavailable',
                tr('تعذّر تحميل المدينة الآن.', 'Your city could not be loaded right now.'),
                OutlinedButton(
                  key: const ValueKey('city-retry'),
                  onPressed: () => c.refresh().ignore(),
                  style: focusOutline,
                  child: Text(tr('إعادة المحاولة', 'Retry')),
                ),
              )
            : ('city-card-loading', tr('جارٍ التحميل…', 'Loading…'), null);
    return Container(
      key: ValueKey(key),
      padding: const EdgeInsets.all(16),
      decoration: cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('مدينتي', 'My city'), style: _title),
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(Icons.location_city, color: pTeal, size: 32),
              const SizedBox(width: 12),
              Expanded(child: Text(text, style: _body.copyWith(fontSize: 15))),
            ],
          ),
          if (button != null) ...[
            const SizedBox(height: 14),
            SizedBox(width: double.infinity, child: button),
          ],
        ],
      ),
    );
  }

  Widget _filled(BuildContext context, CityController c, CityState state) {
    // الاسم اسم المدينة التي في الصورة؛ وبلا صورة: المدينة الحالية.
    final pictured = c.picture == null ? null : state.nameOf(c.pictureCity!);
    final name = (pictured ?? state.currentName).text;
    final picture = _Picture(bytes: pictured == null ? null : c.picture, name: name);
    return MergeSemantics(
      child: Container(
        key: const ValueKey('city-card'),
        decoration: cardDecoration(),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            // زر واحد لقارئ الشاشة: الصورة والنص معًا.
            onTap: () => openCityScreen(context, api: api, onSignedOut: onSignedOut),
            child: LayoutBuilder(
              builder: (context, box) {
                final details = Padding(padding: const EdgeInsets.all(16), child: _details(state, name));
                if (box.maxWidth < _sideBySideFrom * textScaleOf(context).clamp(1, 2)) {
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [picture, details]);
                }
                // الصورة تملأ ارتفاع البطاقة.
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [Expanded(child: picture), Expanded(child: details)],
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _details(CityState state, String name) {
    final city = state.nextCity;
    final item = state.nextItem;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('مدينتي', 'My city'), style: const TextStyle(color: pMuted, fontSize: 13)),
        const SizedBox(height: 2),
        Text(name,
            key: const ValueKey('city-name'),
            style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          tr('ساعات المدينة: ${formatDuration(state.totalSeconds)}',
              'City hours: ${formatDuration(state.totalSeconds)}'),
          key: const ValueKey('city-hours'),
          style: _body,
        ),
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              key: const ValueKey('city-progress'),
              value: state.progress,
              minHeight: 8,
              backgroundColor: pTrack,
              valueColor: const AlwaysStoppedAnimation<Color>(pTeal),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          city == null
              ? tr('كل المدن مفتوحة', 'All cities are open')
              : tr('${city.name.ar} بعد ${cityTimeLeft(city.secondsLeft)}',
                  '${city.name.en} in ${cityTimeLeft(city.secondsLeft)}'),
          key: const ValueKey('city-next-city'),
          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
        ),
        if (item != null) ...[
          const SizedBox(height: 4),
          Text(
            tr('العنصر التالي: ${item.name.ar} بعد ${cityTimeLeft(item.secondsLeft)}',
                'Next item: ${item.name.en} in ${cityTimeLeft(item.secondsLeft)}'),
            key: const ValueKey('city-next-item'),
            style: _body,
          ),
        ],
      ],
    );
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.bytes, required this.name});
  final Uint8List? bytes;
  final String name;

  @override
  Widget build(BuildContext context) {
    // لم تُفتح المدينة على هذا الجهاز بعد.
    final placeholder = ColoredBox(
      key: const ValueKey('city-no-picture'),
      color: pField,
      child: Center(child: Icon(Icons.location_city, color: pTeal.withValues(alpha: 0.7), size: 64)),
    );
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: bytes == null
          ? placeholder
          : Image.memory(
              bytes!,
              key: const ValueKey('city-picture'),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              semanticLabel: tr('صورة $name', 'Picture of $name'),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}
