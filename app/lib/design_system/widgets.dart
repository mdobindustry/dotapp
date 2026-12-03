import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.online, this.size = 10});
  final bool online;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: online ? MdobColors.teal : Colors.grey,
          boxShadow: online ? [BoxShadow(color: MdobColors.teal.withValues(alpha: 0.6), blurRadius: 8)] : null,
        ),
      );
}

class Pill extends StatelessWidget {
  const Pill({super.key, required this.label, required this.color, this.icon});
  final String label;
  final Color color;
  final IconData? icon;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 4)],
          Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 12)),
        ]),
      );
}

/// Connection quality from round-trip time and packet loss.
enum Quality { excellent, good, fair, poor, unknown }

Quality qualityFrom({double? rttMs, double? lossPct}) {
  if (rttMs == null) return Quality.unknown;
  final loss = lossPct ?? 0;
  if (rttMs < 80 && loss < 1) return Quality.excellent;
  if (rttMs < 180 && loss < 3) return Quality.good;
  if (rttMs < 350 && loss < 8) return Quality.fair;
  return Quality.poor;
}

class QualityIndicator extends StatelessWidget {
  const QualityIndicator({super.key, required this.quality, this.relayed = false, this.label});
  final Quality quality;
  final bool relayed;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final bars = switch (quality) {
      Quality.excellent => 4,
      Quality.good => 3,
      Quality.fair => 2,
      Quality.poor => 1,
      Quality.unknown => 0,
    };
    final color = switch (quality) {
      Quality.excellent || Quality.good => MdobColors.teal,
      Quality.fair => MdobColors.amber,
      Quality.poor => MdobColors.red,
      Quality.unknown => Colors.grey,
    };
    return Row(mainAxisSize: MainAxisSize.min, children: [
      for (var i = 0; i < 4; i++)
        Container(
          width: 4,
          height: 6.0 + i * 4,
          margin: const EdgeInsets.only(right: 2),
          decoration: BoxDecoration(color: i < bars ? color : Colors.grey.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(2)),
        ),
      const SizedBox(width: 6),
      Text(label ?? (relayed ? 'Relayed' : 'Direct'), style: const TextStyle(fontSize: 12, color: Colors.white)),
    ]);
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, MdobSpace.lg, 4, MdobSpace.sm),
        child: Row(children: [
          Expanded(
            child: Text(text.toUpperCase(),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    letterSpacing: 1.2, fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
          ?trailing,
        ]),
      );
}

class InfoBanner extends StatelessWidget {
  const InfoBanner({super.key, required this.icon, required this.text, this.color = MdobColors.blue, this.action});
  final IconData icon;
  final String text;
  final Color color;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(MdobSpace.md),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(16)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 12),
          Expanded(child: Text(text)),
          if (action != null) ...[const SizedBox(width: 8), action!],
        ]),
      );
}

/// Centers content and caps width so layouts look right on tablets.
class ResponsiveBody extends StatelessWidget {
  const ResponsiveBody({super.key, required this.child, this.maxWidth = 720});
  final Widget child;
  final double maxWidth;
  @override
  Widget build(BuildContext context) =>
      Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child));
}

void showError(BuildContext context, Object e) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: MdobColors.red));
}

void showInfo(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}
