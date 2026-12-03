import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mdob_remote_access/design_system/brand.dart';
import 'package:mdob_remote_access/design_system/theme.dart';
import 'package:mdob_remote_access/design_system/widgets.dart';

void main() {
  test('quality thresholds', () {
    expect(qualityFrom(rttMs: null), Quality.unknown);
    expect(qualityFrom(rttMs: 40), Quality.excellent);
    expect(qualityFrom(rttMs: 120), Quality.good);
    expect(qualityFrom(rttMs: 300), Quality.fair);
    expect(qualityFrom(rttMs: 900), Quality.poor);
    expect(qualityFrom(rttMs: 40, lossPct: 10), Quality.poor);
  });

  for (final b in Brightness.values) {
    testWidgets('brand + components render in ${b.name} theme', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: mdobTheme(b),
        home: const Scaffold(
          body: Column(children: [
            MdobWordmark(),
            StatusDot(online: true),
            Pill(label: 'Full control', color: Colors.teal),
            QualityIndicator(quality: Quality.good),
            InfoBanner(icon: Icons.info, text: 'hello'),
          ]),
        ),
      ));
      expect(find.text('MDOB Remote Access'), findsOneWidget);
      expect(find.text('Full control'), findsOneWidget);
      expect(find.text('Direct'), findsOneWidget);
    });
  }
}
