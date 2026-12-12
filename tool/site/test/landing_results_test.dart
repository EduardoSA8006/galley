import 'dart:convert';
import 'dart:io';

import 'package:site/site.dart';
import 'package:site/src/landing.dart';
import 'package:test/test.dart';

import 'support/fixture_repo.dart';

const _enPending = 'being measured on a real device';
const _ptPending = 'estão sendo medidos em um aparelho real';

final String _sha = 'a' * 64;

Map<String, Object?> _results({
  List<Map<String, String>>? claims,
  bool video = true,
}) => {
  'v': 1,
  'campaign': 'fixture',
  'measuredOn': 'Samsung Galaxy A13',
  'date': '2026-12-12',
  'methodologyUrl': 'https://example.com/fixture/report.md',
  'claims':
      claims ??
      [
        {'id': 'one', 'en': 'FIXTURE claim en', 'pt': 'FIXTURE claim pt'},
        {'id': 'two', 'en': 'FIXTURE second en', 'pt': 'FIXTURE segundo pt'},
      ],
  if (video)
    'video': {
      'mp4': {'url': 'https://example.com/v.mp4', 'sha256': _sha},
      'webm': {'url': 'https://example.com/v.webm', 'sha256': _sha},
      'poster': {'url': 'https://example.com/p.jpg', 'sha256': _sha},
      'caption': {'en': 'FIXTURE caption en', 'pt': 'FIXTURE legenda pt'},
    },
};

void main() {
  late Directory tmp;
  late Directory repo;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('site_landing_results_');
    repo = createFixtureRepo(tmp);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void writeResults(Object? json) =>
      File('${repo.path}/tool/site/landing/results.json')
          .writeAsStringSync(json is String ? json : jsonEncode(json));

  Map<String, String> pages() => {
    for (final file in renderLanding(repo)) file.path: file.html,
  };

  test('sem results.json: mensagens de espera, sem vídeo nem números', () {
    final out = pages();
    expect(out['index.html'], contains(_enPending));
    expect(out['pt-BR/index.html'], contains(_ptPending));
    for (final path in ['index.html', 'pt-BR/index.html']) {
      expect(out[path], isNot(contains('<video')), reason: path);
      expect(performanceFigures(out[path]!), isEmpty, reason: path);
    }
  });

  test('vídeo e relatório: download e link externo levam ícone', () {
    writeResults(_results());
    final strings = readLandingStrings(repo);
    for (final (path, lang) in [
      ('index.html', 'en'),
      ('pt-BR/index.html', 'pt-BR'),
    ]) {
      final html = pages()[path]!;
      expect(
        html,
        contains(
          RegExp(
            r'<a class="with-icon" href="[^"]*\.mp4"'
            r'><svg [^>]*icon-download[\s\S]*?</svg>'
            '${RegExp.escape(strings[lang]!['video_download_label']!)}</a>',
          ),
        ),
        reason: path,
      );
      expect(
        html,
        contains(
          RegExp(
            '<a class="with-icon" href="https://example.com/fixture/report.md"'
            '>${RegExp.escape(strings[lang]!['methodology_label']!)}'
            r'<svg [^>]*icon-external-link',
          ),
        ),
        reason: path,
      );
    }
  });

  test('com claims e vídeo: afirmações, nota, vídeo e legenda', () {
    writeResults(_results());
    final out = pages();
    final en = out['index.html']!;
    final pt = out['pt-BR/index.html']!;

    expect(en, contains('FIXTURE claim en'));
    expect(en, contains('FIXTURE second en'));
    expect(
      en,
      contains(
        'Measured on a Samsung Galaxy A13, <time datetime="2026-12-12">',
      ),
    );
    expect(en, contains('href="https://example.com/fixture/report.md"'));
    expect(en, contains('<video'));
    expect(en, contains('poster="/media/poster.jpg"'));
    expect(
      en,
      contains('<source src="/media/side-by-side.webm" type="video/webm">'),
    );
    expect(
      en,
      contains('<source src="/media/side-by-side.mp4" type="video/mp4">'),
    );
    expect(en, contains('FIXTURE caption en'));
    expect(en, isNot(contains(_enPending)));
    expect(en, isNot(contains('A side-by-side video will be published')));

    expect(pt, contains('FIXTURE claim pt'));
    expect(pt, contains('FIXTURE segundo pt'));
    expect(
      pt,
      contains('Medido em um Samsung Galaxy A13, <time datetime="2026-12-12">'),
    );
    expect(pt, contains('FIXTURE legenda pt'));
    expect(pt, isNot(contains('FIXTURE claim en')));
    expect(pt, isNot(contains(_ptPending)));
    expect(pt, isNot(contains('FIXTURE caption en')));
  });

  test('com claims e sem vídeo: sem <video nem <source', () {
    writeResults(_results(video: false));
    final out = pages();
    for (final path in ['index.html', 'pt-BR/index.html']) {
      expect(out[path], isNot(contains('<video')), reason: path);
      expect(out[path], isNot(contains('<source')), reason: path);
    }
    expect(out['index.html'], contains('FIXTURE claim en'));
    expect(out['pt-BR/index.html'], contains('FIXTURE claim pt'));
  });

  test('texto da afirmação é escapado', () {
    writeResults(
      _results(
        claims: [
          {'id': 'x', 'en': '<b>2×</b> & "cold"', 'pt': '<b>2×</b> & "frio"'},
        ],
      ),
    );
    final out = pages();
    for (final path in ['index.html', 'pt-BR/index.html']) {
      expect(out[path], contains('&lt;b&gt;'), reason: path);
      expect(out[path], isNot(contains('<b>2×')), reason: path);
    }
  });

  test('results.json inválido: StateError e nenhuma página escrita', () async {
    writeResults(_results()..['v'] = 2);
    final out = Directory('${tmp.path}/out');
    await expectLater(
      buildSite(repoRoot: repo, out: out, commit: 'abc'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('results.json'),
        ),
      ),
    );
    expect(out.existsSync(), isFalse);

    final err = StringBuffer();
    final code = await runSite(
      ['--commit', 'abc', '--out', out.path, '--repo', repo.path],
      out: StringBuffer(),
      err: err,
    );
    expect(code, 1);
    expect(err.toString(), contains('results.json'));
    expect(out.existsSync(), isFalse);
  });

  test('determinismo com results.json', () {
    writeResults(_results());
    expect(pages(), pages());
  });
}
