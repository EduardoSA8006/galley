import 'dart:convert';
import 'dart:io';

import 'package:site/site.dart';
import 'package:test/test.dart';

// Fixtures de teste: valores fictícios, nunca publicados.
String _hex(String c) => List.filled(64, c).join();

Map<String, Object?> _base() => {
  'v': 1,
  'campaign': 'campanha-teste',
  'measuredOn': 'máquina de teste',
  'date': '2026-12-12',
  'methodologyUrl': 'https://example.com/metodo',
  'claims': [
    {'id': 'primeira', 'en': 'First claim', 'pt': 'Primeira afirmação'},
    {'id': 'segunda-2', 'en': 'Second', 'pt': 'Segunda'},
  ],
  'video': {
    'mp4': {'url': 'https://example.com/v.mp4', 'sha256': _hex('a')},
    'webm': {'url': 'https://example.com/v.webm', 'sha256': _hex('b')},
    'poster': {'url': 'https://example.com/poster.jpg', 'sha256': _hex('c')},
    'caption': {'en': 'Side by side', 'pt': 'Lado a lado'},
  },
};

String _json(void Function(Map<String, Object?> m) edit) {
  final m = _base();
  edit(m);
  return jsonEncode(m);
}

Map<String, Object?> _video(Map<String, Object?> m) =>
    m['video']! as Map<String, Object?>;

Map<Object?, Object?> _sub(Map<String, Object?> m, String key) =>
    _video(m)[key]! as Map<Object?, Object?>;

void _fails(String source, String field) {
  expect(
    () => parseResults(source),
    throwsA(
      isA<FormatException>().having(
        (e) => e.message,
        'message',
        allOf(contains('results.json'), contains(field)),
      ),
    ),
    reason: field,
  );
}

void main() {
  group('parseResults', () {
    test('válido completo', () {
      final r = parseResults(jsonEncode(_base()));
      expect(r.campaign, 'campanha-teste');
      expect(r.measuredOn, 'máquina de teste');
      expect(r.date, '2026-12-12');
      expect(r.methodologyUrl, Uri.parse('https://example.com/metodo'));
      expect(r.claims, hasLength(2));
      expect(r.claims.first.text('pt-BR'), 'Primeira afirmação');
      expect(r.claims.first.text('en'), 'First claim');
      final v = r.video!;
      expect(v.mp4.localPath, '/media/side-by-side.mp4');
      expect(v.webm.localPath, '/media/side-by-side.webm');
      expect(v.poster.localPath, '/media/poster.jpg');
      expect(v.poster.sha256, _hex('c'));
      expect(v.caption('pt-BR'), 'Lado a lado');
      expect(v.caption('en'), 'Side by side');
    });

    test('válido sem video', () {
      expect(parseResults(_json((m) => m.remove('video'))).video, isNull);
    });

    test('poster aceita png, webp e jpeg', () {
      for (final ext in ['png', 'webp', 'jpeg']) {
        final r = parseResults(
          _json(
            (m) => _sub(m, 'poster')['url'] = 'https://example.com/a/p.$ext',
          ),
        );
        expect(r.video!.poster.localPath, '/media/poster.$ext');
      }
    });

    test('erros apontam o arquivo e o campo', () {
      _fails(_json((m) => m['v'] = 2), 'v:');
      _fails(_json((m) => m['v'] = '1'), 'v:');
      _fails(_json((m) => m['v'] = 1.0), 'v:');
      _fails(_json((m) => m.remove('claims')), 'claims');
      _fails(_json((m) => m['claims'] = <Object?>[]), 'claims');
      _fails(
        _json(
          (m) => m['claims'] = [
            {'id': 'x', 'en': 'a', 'pt': 'b'},
            {'id': 'x', 'en': 'c', 'pt': 'd'},
          ],
        ),
        'claims[1].id',
      );
      _fails(
        _json(
          (m) => m['claims'] = [
            {'id': 'Maiúscula', 'en': 'a', 'pt': 'b'},
          ],
        ),
        'claims[0].id',
      );
      _fails(
        _json(
          (m) => m['claims'] = [
            {'id': 'x', 'en': '  ', 'pt': 'b'},
          ],
        ),
        'claims[0].en',
      );
      _fails(
        _json((m) => m['methodologyUrl'] = 'http://example.com/m'),
        'methodologyUrl',
      );
      _fails(
        _json((m) => _sub(m, 'mp4')['url'] = 'https://user@host/x'),
        'video.mp4.url',
      );
      _fails(
        _json((m) => _sub(m, 'mp4')['sha256'] = _hex('A')),
        'video.mp4.sha256',
      );
      _fails(
        _json((m) => _sub(m, 'mp4')['sha256'] = _hex('a').substring(1)),
        'video.mp4.sha256',
      );
      _fails(_json((m) => m['date'] = '2026-02-30'), 'date');
      _fails(_json((m) => m['date'] = '12/12/2026'), 'date');
      _fails(_json((m) => m['campaign'] = ''), 'campaign');
      _fails(_json((m) => _video(m).remove('webm')), 'video.webm');
      _fails(_json((m) => _sub(m, 'caption').remove('pt')), 'video.caption.pt');
      _fails(
        _json((m) => _sub(m, 'poster')['url'] = 'https://example.com/p.gif'),
        'video.poster.url',
      );
      _fails(
        _json((m) => m['methodologyURL'] = 'https://example.com'),
        'methodologyURL',
      );
      _fails('{"v": 1,', 'json');
      _fails('[]', 'raiz');
    });

    test('BOM e CRLF dão o mesmo resultado', () {
      final pretty = const JsonEncoder.withIndent('  ').convert(_base());
      final crlf = '﻿${pretty.replaceAll('\n', '\r\n')}';
      final a = parseResults(pretty), b = parseResults(crlf);
      expect(b.campaign, a.campaign);
      expect(b.date, a.date);
      expect(b.claims.map((c) => c.id), a.claims.map((c) => c.id));
      expect(b.video!.poster.localPath, a.video!.poster.localPath);
      expect(b.methodologyUrl, a.methodologyUrl);
    });
  });

  group('readResults', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('results_test'));
    tearDown(() => root.deleteSync(recursive: true));

    test('sem o arquivo: null', () {
      expect(readResults(root), isNull);
    });

    test('arquivo válido', () {
      File('${root.path}/$resultsPath')
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(_base()));
      expect(readResults(root)!.claims, hasLength(2));
    });

    test('arquivo inválido: StateError com o caminho', () {
      File('${root.path}/$resultsPath')
        ..createSync(recursive: true)
        ..writeAsStringSync('{"v": 2}');
      expect(
        () => readResults(root),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('tool/site/landing/results.json'),
          ),
        ),
      );
    });
  });
}
