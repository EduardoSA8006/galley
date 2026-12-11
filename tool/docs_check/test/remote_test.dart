import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart';
import 'package:test/test.dart';

import 'support/git_repo.dart';

/// Manifesto com o commit e as páginas dados.
Map<String, Object> manifest(
  String commit, {
  Map<String, String> en = const {'README.md': 'e1', 'reading.md': 'e2'},
  Map<String, String>? ptBR = const {'README.md': 'p1', 'reading.md': 'p2'},
}) => {
  'v': 1,
  'commit': commit,
  'pages': {'en': en, 'pt-BR': ?ptBR},
};

void main() {
  late Directory repo;
  late String head;
  HttpServer? server;

  setUpAll(() {
    repo = Directory.systemTemp.createTempSync('docs_remote_');
    gitInit(repo);
    gitCommitAll(repo, 'primeiro');
    head = gitCommitAll(repo, 'segundo');
  });

  tearDownAll(() => repo.deleteSync(recursive: true));

  tearDown(() async {
    await server?.close(force: true);
    server = null;
  });

  /// Sobe um servidor local que responde cada pedido com [handler].
  Future<Uri> serve(void Function(HttpRequest request) handler) async {
    final s = server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    s.listen(handler);
    return Uri.parse('http://127.0.0.1:${s.port}/docs/manifest.json');
  }

  Future<Uri> serveText(String body, {int status = 200}) => serve((request) {
    request.response
      ..statusCode = status
      ..write(body);
    unawaited(request.response.close());
  });

  Future<(int, String)> check(
    Uri url, {
    Map<String, Object>? expected,
    bool expectedUnavailable = false,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final out = StringBuffer();
    final code = await checkRemote(
      url: url,
      expectedFor: (_) async =>
          expectedUnavailable ? null : (expected ?? manifest(head)),
      repoRoot: repo,
      timeout: timeout,
      out: out,
    );
    return (code, out.toString());
  }

  test('igual → 0', () async {
    final url = await serveText(jsonEncode(manifest(head)));
    final (code, out) = await check(url);
    expect(code, 0, reason: out);
  });

  test('doc/ do commit publicado indisponível → 2', () async {
    final url = await serveText(jsonEncode(manifest(head)));
    final (code, out) = await check(url, expectedUnavailable: true);
    expect(code, 2, reason: out);
    expect(out, contains('doc/ do commit publicado indisponível'));
  });

  test('expectedFor recebe o commit publicado', () async {
    final url = await serveText(jsonEncode(manifest('abc1234')));
    String? received;
    final code = await checkRemote(
      url: url,
      expectedFor: (c) async {
        received = c;
        return manifest(c);
      },
      repoRoot: repo,
      out: StringBuffer(),
    );
    expect(code, 0);
    expect(received, 'abc1234');
  });

  test('ausente, sobrando e hash diferente → 1, com as listas', () async {
    final url = await serveText(
      jsonEncode(
        manifest(
          head,
          en: {'README.md': 'e1', 'old.md': 'o'},
          ptBR: {'README.md': 'p1', 'reading.md': 'mudou'},
        ),
      ),
    );
    final (code, out) = await check(url);
    expect(code, 1, reason: out);
    expect(out, contains('en/reading.md'));
    expect(out, contains('en/old.md'));
    expect(out, contains('pt-BR/reading.md'));
    final missing = out.indexOf('ausentes');
    final extra = out.indexOf('sobrando');
    final changed = out.indexOf('hash diferente');
    expect([missing, extra, changed], everyElement(greaterThanOrEqualTo(0)));
    expect(out.indexOf('en/reading.md'), inInclusiveRange(missing, extra));
    expect(out.indexOf('en/old.md'), inInclusiveRange(extra, changed));
    expect(out.indexOf('pt-BR/reading.md'), greaterThan(changed));
  });

  test('404 → 2', () async {
    final url = await serveText('Not Found', status: 404);
    final (code, out) = await check(url);
    expect(code, 2, reason: out);
    expect(out, contains('404'));
  });

  test('porta fechada → 2', () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close(force: true);
    final (code, out) = await check(
      Uri.parse('http://127.0.0.1:$port/docs/manifest.json'),
    );
    expect(code, 2, reason: out);
    expect(out, isNotEmpty);
  });

  group('Review Focus 5', () {
    test('HTML com status 200 (404 do GitHub Pages) → 2', () async {
      final url = await serveText(
        '<!DOCTYPE html><html><body>404 File not found</body></html>',
      );
      final (code, out) = await check(url);
      expect(code, 2, reason: out);
      expect(out, contains('JSON'));
    });

    test('v: 2 → 2', () async {
      final url = await serveText(jsonEncode({...manifest(head), 'v': 2}));
      final (code, out) = await check(url);
      expect(code, 2, reason: out);
      expect(out, contains('v'));
    });

    test('JSON sem o formato esperado → 2', () async {
      for (final body in [
        '[]',
        '{"v": 1, "commit": "abc", "pages": []}',
        '{"v": 1, "commit": 3, "pages": {}}',
        '{"v": 1, "commit": "abc", "pages": {"en": {"a.md": 1}}}',
      ]) {
        final url = await serveText(body);
        final (code, out) = await check(url);
        expect(code, 2, reason: '$body\n$out');
        await server?.close(force: true);
      }
    });

    test('pages sem pt-BR → 1, todas as pt-BR ausentes', () async {
      final url = await serveText(jsonEncode(manifest(head, ptBR: null)));
      final (code, out) = await check(url);
      expect(code, 1, reason: out);
      expect(out, contains('pt-BR/README.md'));
      expect(out, contains('pt-BR/reading.md'));
    });

    test('servidor que não responde → 2 dentro do timeout', () async {
      final url = await serve((_) {
        // Recebe o pedido e nunca responde.
      });
      final watch = Stopwatch()..start();
      final (code, out) = await check(url, timeout: const Duration(seconds: 1));
      watch.stop();
      expect(code, 2, reason: out);
      expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
      expect(out, isNotEmpty);
    });

    test('corpo que começa e nunca termina → 2 dentro do timeout', () async {
      final url = await serve((request) {
        request.response
          ..bufferOutput = false
          ..write('{"v": 1, ');
        unawaited(request.response.flush());
      });
      final watch = Stopwatch()..start();
      final (code, out) = await check(url, timeout: const Duration(seconds: 1));
      watch.stop();
      expect(code, 2, reason: out);
      expect(watch.elapsed, lessThan(const Duration(seconds: 4)));
    });
  });

  group('commit publicado', () {
    test('ancestral e atrás do HEAD → informa, código pelo conteúdo', () async {
      final first = git(repo, ['rev-parse', 'HEAD~1']);
      final url = await serveText(jsonEncode(manifest(first)));
      final (code, out) = await check(url);
      expect(code, 0, reason: out);
      expect(out, contains('1 commit'));
      expect(out, contains('atrás'));
    });

    test('não ancestral → informa, código pelo conteúdo', () async {
      final url = await serveText(
        jsonEncode(manifest('0123456789abcdef0123456789abcdef01234567')),
      );
      final (code, out) = await check(url);
      expect(code, 0, reason: out);
      expect(out, contains('não é ancestral'));
    });

    test('commit que não parece sha não chega ao git', () async {
      final url = await serveText(jsonEncode(manifest('--help')));
      final (code, out) = await check(url);
      expect(code, 0, reason: out);
      expect(out, contains('não é um sha'));
    });
  });
}
