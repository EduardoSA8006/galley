import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/galley.dart';
import 'package:galley/src/features/reader/presentation/third_party_licenses.dart';

Future<List<LicenseEntry>> _galleyEntries(WidgetTester tester) async {
  final all = await tester.runAsync(() => LicenseRegistry.licenses.toList());
  return [
    for (final e in all!)
      if (e.packages.contains('galley')) e,
  ];
}

String _paragraphs(List<LicenseEntry> entries) => [
  for (final e in entries)
    for (final p in e.paragraphs) p.text,
].join('\n');

void main() {
  setUp(() {
    LicenseRegistry.reset();
    debugResetThirdPartyLicenses();
  });

  testWidgets('sem controller, nenhum aviso do galley', (tester) async {
    expect(await _galleyEntries(tester), isEmpty);
  });

  testWidgets('o primeiro controller registra os 7 avisos', (tester) async {
    final controller = GalleyController();
    addTearDown(controller.dispose);

    final entries = await _galleyEntries(tester);
    expect(entries, hasLength(7));
    final text = _paragraphs(entries);
    expect(text, contains('Pedro J. de Rezende'));
    expect(text, contains('Unicode'));
    expect(text, contains('WHATWG'));
  });

  testWidgets('dois controllers: os avisos entram uma vez só', (tester) async {
    GalleyController().dispose();
    GalleyController().dispose();

    expect(await _galleyEntries(tester), hasLength(7));
  });
}
