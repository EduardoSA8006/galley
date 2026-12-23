import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/host_app.dart';
import '../lib/open_mark.dart';
import '../lib/run_flow.dart';

/// Sistema falso: entrega um pedido e o estado do foco.
final class _Platform implements HostPlatform {
  _Platform(this.dir);
  final Directory dir;
  String mode = 'run';
  int processAgeUs = 100000;
  bool firstActivity = true;
  bool focusLost = false;

  @override
  Future<Launch> launch() async {
    final now = monotonicUs();
    return (
      extras: {'run': 'p1', 'mode': mode, 'book': 'small'},
      filesDir: dir.path,
      processStartUs: now - processAgeUs,
      activityUs: now,
      firstActivity: firstActivity,
    );
  }

  @override
  void listen({
    required void Function(Launch) onLaunch,
    required void Function(int? sinceUs) onFocus,
  }) => onFocus(focusLost ? null : monotonicUs());

  @override
  Future<Map<String, Object?>> deviceState() async => {'refreshRate': 60.0};
}

void main() {
  late Directory dir;
  late _Platform platform;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('molde');
    platform = _Platform(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  // Não é um EPUB: toda abertura falha, e nenhum teste daqui dá número.
  final bytes = utf8.encode('livro ilegível');
  final sha = '${sha256.convert(bytes)}';
  File book() => File('${dir.path}/small-${sha.substring(0, 12)}.epub');

  Future<Map<String, Object?>> serve(WidgetTester tester) async {
    final result = File('${dir.path}/p1.json');
    await tester.runAsync(() async {
      await runHost(
        platform,
        books: {'small': (sha256: sha, spineIndex: 1, prefix: 'x')},
      );
      for (var i = 0; i < 1000 && !result.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
    return jsonDecode(result.readAsStringSync()) as Map<String, Object?>;
  }

  for (final (name, reason, arrange) in <(String, String, void Function())>[
    ('app já aberto', 'processo-antigo', () => platform.firstActivity = false),
    (
      'processo criado muito antes da tela',
      'processo-antigo',
      () => platform.processAgeUs = 60000000,
    ),
    ('livro nunca copiado', 'livro-ausente', () => book().deleteSync()),
    (
      'livro trocado',
      'livro-diferente',
      () => book().writeAsStringSync('outro'),
    ),
    (
      'foco perdido antes de abrir',
      'sem-foco',
      () => platform.focusLost = true,
    ),
    ('abertura que falha', 'marca-ausente', () {}),
  ]) {
    testWidgets('$name: $reason, sem número', (tester) async {
      book().writeAsBytesSync(bytes);
      arrange();
      final json = await serve(tester);
      expect(json['state'], 'done');
      expect(json['run'], 'p1');
      expect(json['refreshRate'], 60.0);
      expect(json['warm'], isEmpty);
      final cold = json['cold']! as Map<String, Object?>;
      expect(cold.remove('invalid'), reason);
      expect(cold.values, everyElement(isNull));
    });
  }

  testWidgets('hold confere o livro, copia de novo o trocado e avisa', (
    tester,
  ) async {
    platform.mode = 'hold';
    book().writeAsStringSync('outro');
    expect((await serve(tester))['state'], 'held');
    final asset = File('assets/books/small.epub').readAsBytesSync();
    expect(book().readAsBytesSync(), asset);
  });
}
