import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:site/site.dart';
import 'package:site/src/media.dart' show downloaderForSchemes;
import 'package:test/test.dart';

// Fixtures de teste: bytes e URLs fictícios, nunca publicados.
final _mp4 = utf8.encode('mp4 de teste');
final _webm = utf8.encode('webm de teste');
final _poster = utf8.encode('poster de teste');

String _sha(List<int> bytes) => sha256.convert(bytes).toString();

final _urls = {
  'mp4': Uri.parse('https://example.com/v.mp4'),
  'webm': Uri.parse('https://example.com/v.webm'),
  'poster': Uri.parse('https://example.com/poster.jpg'),
};

Map<String, Object?> _results({bool video = true, String? webmSha}) => {
  'v': 1,
  'campaign': 'campanha-teste',
  'measuredOn': 'máquina de teste',
  'date': '2026-12-12',
  'methodologyUrl': 'https://example.com/metodo',
  'claims': [
    {'id': 'primeira', 'en': 'First', 'pt': 'Primeira'},
  ],
  if (video)
    'video': {
      'mp4': {'url': '${_urls['mp4']}', 'sha256': _sha(_mp4)},
      'webm': {'url': '${_urls['webm']}', 'sha256': webmSha ?? _sha(_webm)},
      'poster': {'url': '${_urls['poster']}', 'sha256': _sha(_poster)},
      'caption': {'en': 'Side by side', 'pt': 'Lado a lado'},
    },
};

/// Downloader em memória: devolve os bytes de [files] pela URL.
Downloader _fake(Map<Uri, List<int>> files, {Set<Uri> fails = const {}}) =>
    (url) async {
      if (fails.contains(url)) throw const SocketException('caiu no meio');
      final bytes = files[url];
      if (bytes == null) throw StateError('URL inesperada: $url');
      return bytes;
    };

Map<Uri, List<int>> _goodFiles() => {
  _urls['mp4']!: _mp4,
  _urls['webm']!: _webm,
  _urls['poster']!: _poster,
};

void main() {
  late Directory tmp;
  late Directory repo;
  late Directory site;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('site_media_');
    repo = Directory('${tmp.path}/repo')..createSync();
    site = Directory('${tmp.path}/site')..createSync();
    File('${site.path}/CNAME').writeAsStringSync('$siteDomain\n');
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  void writeResults(Map<String, Object?> m) {
    final f = File('${repo.path}/$resultsPath');
    f.parent.createSync(recursive: true);
    f.writeAsStringSync(jsonEncode(m));
  }

  List<String> mediaNames() {
    final dir = Directory('${site.path}/media');
    if (!dir.existsSync()) return [];
    return [
      for (final e in dir.listSync())
        e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
    ]..sort();
  }

  Future<List<String>> fetch(Downloader d, {int? maxBytes}) => maxBytes == null
      ? fetchMedia(repoRoot: repo, siteOut: site, download: d)
      : fetchMedia(
          repoRoot: repo,
          siteOut: site,
          download: d,
          maxBytes: maxBytes,
        );

  group('fetchMedia', () {
    test('sem results.json: [] e nada criado em media/', () async {
      expect(await fetch(_fake(_goodFiles())), isEmpty);
      expect(Directory('${site.path}/media').existsSync(), isFalse);
    });

    test('results.json sem video: []', () async {
      writeResults(_results(video: false));
      expect(await fetch(_fake(_goodFiles())), isEmpty);
      expect(Directory('${site.path}/media').existsSync(), isFalse);
    });

    test('com vídeo e bytes certos: os três arquivos, nada mais', () async {
      writeResults(_results());
      final written = await fetch(_fake(_goodFiles()));
      expect(written, hasLength(3));
      expect(mediaNames(), [
        'poster.jpg',
        'side-by-side.mp4',
        'side-by-side.webm',
      ]);
      final media = '${site.path}/media';
      expect(File('$media/side-by-side.mp4').readAsBytesSync(), _mp4);
      expect(File('$media/side-by-side.webm').readAsBytesSync(), _webm);
      expect(File('$media/poster.jpg').readAsBytesSync(), _poster);
      for (final p in written) {
        expect(File(p).existsSync(), isTrue, reason: p);
      }
    });

    test('sha divergente no webm: StateError e nada do webm sobra', () async {
      final wrong = _sha(utf8.encode('outra coisa'));
      writeResults(_results(webmSha: wrong));
      await expectLater(
        fetch(_fake(_goodFiles())),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('side-by-side.webm'),
              contains(wrong),
              contains(_sha(_webm)),
            ),
          ),
        ),
      );
      expect(mediaNames(), isNot(contains('side-by-side.webm')));
      expect(mediaNames().where((n) => n.contains('.part')), isEmpty);

      // De novo, com o hash certo: funciona.
      writeResults(_results());
      expect(await fetch(_fake(_goodFiles())), hasLength(3));
      expect(mediaNames(), [
        'poster.jpg',
        'side-by-side.mp4',
        'side-by-side.webm',
      ]);
    });

    test('download que lança no meio: nenhum arquivo daquele item', () async {
      writeResults(_results());
      await expectLater(
        fetch(_fake(_goodFiles(), fails: {_urls['webm']!})),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('side-by-side.webm'),
          ),
        ),
      );
      expect(mediaNames(), isNot(contains('side-by-side.webm')));
      expect(mediaNames().where((n) => n.contains('.part')), isEmpty);
    });

    test('siteOut sem CNAME: StateError e nada escrito', () async {
      File('${site.path}/CNAME').deleteSync();
      writeResults(_results());
      await expectLater(fetch(_fake(_goodFiles())), throwsStateError);
      expect(site.listSync(), isEmpty);
    });

    test('sem CNAME é erro mesmo sem results.json', () async {
      File('${site.path}/CNAME').deleteSync();
      await expectLater(fetch(_fake(_goodFiles())), throwsStateError);
      expect(site.listSync(), isEmpty);
    });

    test('resposta maior que maxBytes: StateError', () async {
      writeResults(_results());
      await expectLater(
        fetch(_fake(_goodFiles()), maxBytes: 4),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('side-by-side.mp4'),
          ),
        ),
      );
      expect(mediaNames().where((n) => n != 'side-by-side.mp4'), isEmpty);
      expect(mediaNames(), isNot(contains('side-by-side.mp4')));
    });

    test(
      'media/ que é link simbólico: StateError, nada escrito fora',
      () async {
        writeResults(_results());
        final elsewhere = Directory('${tmp.path}/fora')..createSync();
        Link('${site.path}/media').createSync(elsewhere.path);
        await expectLater(fetch(_fake(_goodFiles())), throwsStateError);
        expect(elsewhere.listSync(), isEmpty);
      },
    );
  });

  group('httpDownloader', () {
    late HttpServer server;
    late Uri base;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://127.0.0.1:${server.port}');
      server.listen((req) async {
        final res = req.response;
        switch (req.uri.path) {
          case '/ok':
            res.add(_mp4);
          case '/redir':
            res
              ..statusCode = HttpStatus.found
              ..headers.set('location', '/ok');
          case '/loop':
            res
              ..statusCode = HttpStatus.found
              ..headers.set('location', '/loop');
          case '/to-ftp':
            res
              ..statusCode = HttpStatus.found
              ..headers.set('location', 'ftp://example.com/x');
          case '/big':
            res.add(List.filled(1000, 7));
          case '/big-chunked':
            res.headers.chunkedTransferEncoding = true;
            for (var i = 0; i < 10; i++) {
              res.add(List.filled(100, 7));
              await res.flush();
            }
          case '/slow':
            await Future<void>.delayed(const Duration(seconds: 2));
            res.add(_mp4);
          default:
            res.statusCode = HttpStatus.notFound;
        }
        await res.close();
      });
    });
    tearDown(() => server.close(force: true));

    Downloader local({int maxBytes = 1 << 20, Duration? timeout}) =>
        downloaderForSchemes(
          const {'http'},
          maxBytes: maxBytes,
          timeout: timeout ?? const Duration(seconds: 10),
        );

    test('200: devolve os bytes', () async {
      expect(await local()(base.resolve('/ok')), _mp4);
    });

    test('segue redirecionamento', () async {
      expect(await local()(base.resolve('/redir')), _mp4);
    });

    test('status ≠ 200: StateError', () async {
      await expectLater(local()(base.resolve('/nada')), throwsStateError);
    });

    test('redirecionamento em laço: StateError', () async {
      await expectLater(local()(base.resolve('/loop')), throwsStateError);
    });

    test('redirecionamento para esquema não permitido: StateError', () async {
      await expectLater(local()(base.resolve('/to-ftp')), throwsStateError);
    });

    test('maior que maxBytes (com e sem Content-Length): StateError', () async {
      await expectLater(
        local(maxBytes: 500)(base.resolve('/big')),
        throwsStateError,
      );
      await expectLater(
        local(maxBytes: 500)(base.resolve('/big-chunked')),
        throwsStateError,
      );
    });

    test('estoura o tempo: StateError', () async {
      await expectLater(
        local(timeout: const Duration(milliseconds: 200))(
          base.resolve('/slow'),
        ),
        throwsStateError,
      );
    });

    test('httpDownloader recusa http (só https), sem rede', () async {
      await expectLater(
        httpDownloader()(base.resolve('/ok')),
        throwsStateError,
      );
    });
  });
}
