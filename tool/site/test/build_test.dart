import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart';
import 'package:site/site.dart';
import 'package:test/test.dart';

import 'support/fixture_repo.dart';

void main() {
  late Directory tmp;
  late Directory repo;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('site_build_');
    repo = createFixtureRepo(tmp);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<Directory> build(String name, {String commit = 'abc'}) async {
    final out = Directory('${tmp.path}/$name');
    await buildSite(repoRoot: repo, out: out, commit: commit);
    return out;
  }

  String read(Directory out, String path) =>
      File('${out.path}/$path').readAsStringSync();

  /// Caminhos de todos os arquivos de [dir], relativos a ele, em ordem.
  List<String> files(Directory dir) => [
    for (final entity in dir.listSync(recursive: true))
      if (entity is File) entity.path.substring(dir.path.length + 1),
  ]..sort();

  test(
    'as páginas e os arquivos do site existem nos caminhos da saída',
    () async {
      // Material da impeccable na pasta da landing e dentro de landing-assets/:
      // nada disso vai para a saída.
      for (final path in [
        'PRODUCT.md',
        'DESIGN.md',
        '.impeccable/config.json',
        'landing-assets/.impeccable/x.json',
      ]) {
        File('${repo.path}/tool/site/landing/$path')
          ..createSync(recursive: true)
          ..writeAsStringSync('{}');
      }
      final out = await build('out');
      // landing-assets/ listado do repositório de teste (nunca lista fixa), sem os
      // caminhos com segmento oculto.
      final assets = Directory('${repo.path}/tool/site/landing/landing-assets');
      expect(
        files(out),
        [
          '404.html',
          'CNAME',
          'docs/en/getting-started/index.html',
          'docs/en/index.html',
          'docs/en/reading/index.html',
          'docs/manifest.json',
          'docs/pt-BR/getting-started/index.html',
          'docs/pt-BR/index.html',
          'docs/pt-BR/reading/index.html',
          'index.html',
          for (final path in files(assets))
            if (!path.split('/').any((s) => s.startsWith('.')))
              'landing-assets/$path',
          'logo/logo.png',
          'pt-BR/index.html',
        ]..sort(),
      );
      expect(
        files(out),
        containsAll(['landing-assets/copy.js', 'landing-assets/landing.css']),
      );
      for (final path in files(out)) {
        expect(
          path,
          isNot(matches(r'(^|/)(PRODUCT\.md|DESIGN\.md|\.impeccable)(/|$)')),
          reason: path,
        );
      }
      for (final path in files(assets)) {
        if (path.split('/').any((s) => s.startsWith('.'))) continue;
        expect(
          File('${out.path}/landing-assets/$path').readAsBytesSync(),
          File('${assets.path}/$path').readAsBytesSync(),
          reason: path,
        );
      }
      expect(File('${out.path}/logo/logo.png').readAsBytesSync(), [
        0x89,
        0x50,
        0x4E,
        0x47,
        1,
        2,
        3,
      ]);
    },
  );

  test('CNAME com o domínio do site', () async {
    final out = await build('out');
    expect(read(out, 'CNAME'), 'galley.eduardoalves.online\n');
  });

  test('manifesto igual ao do docs_check', () async {
    final out = await build('out');
    expect(
      read(out, 'docs/manifest.json'),
      encodeManifest(
        buildManifest(Directory('${repo.path}/doc'), commit: 'abc'),
      ),
    );
  });

  test('as páginas de docs usam as fontes da landing', () async {
    final out = await build('out');
    for (final path in [
      'docs/en/index.html',
      'docs/en/getting-started/index.html',
      'docs/pt-BR/index.html',
    ]) {
      final html = read(out, path);
      expect(html, contains('font-family: "Galley Sans"'), reason: path);
      expect(html, contains('font-family: "Galley Mono"'), reason: path);
      expect(html, contains('url("/landing-assets/fonts/galley-sans.woff2")'));
      expect(html, contains('url("/landing-assets/fonts/galley-mono.woff2")'));
      expect(html, contains('font-display: swap'), reason: path);
      // Só a sans é pré-carregada (a mono aparece em trechos de código).
      expect(
        html,
        contains(
          '<link rel="preload" href="/landing-assets/fonts/galley-sans.woff2"'
          ' as="font" type="font/woff2" crossorigin>',
        ),
        reason: path,
      );
      expect(
        html,
        isNot(contains('preload" href="/landing-assets/fonts/galley-mono')),
      );
      // A pilha de sistema continua como reserva.
      expect(html, contains('"Galley Sans", system-ui'), reason: path);
      expect(html, contains('"Galley Mono", ui-monospace'), reason: path);
    }
    // Os arquivos servidos nessas URLs existem na saída.
    expect(
      File('${out.path}/landing-assets/fonts/galley-sans.woff2').existsSync(),
      isTrue,
    );
    expect(
      File('${out.path}/landing-assets/fonts/galley-mono.woff2').existsSync(),
      isTrue,
    );
    expect(
      File('${out.path}/landing-assets/fonts/OFL.txt').existsSync(),
      isTrue,
    );
  });

  test('o manifesto não depende do molde (só do Markdown)', () async {
    final com = read(await build('com'), 'docs/manifest.json');
    final molde = File('${repo.path}/tool/site/template.html');
    // Molde sem nenhuma referência de fonte: o manifesto sai igual.
    molde.writeAsStringSync(
      molde
          .readAsStringSync()
          .split('\n')
          .where((l) => !l.contains('@font-face') && !l.contains('preload'))
          .join('\n')
          .replaceAll('"Galley Sans", ', '')
          .replaceAll('"Galley Mono", ', ''),
    );
    final sem = read(await build('sem'), 'docs/manifest.json');
    expect(sem, com);
  });

  test('os href e src foram reescritos', () async {
    final html = read(await build('out'), 'docs/en/getting-started/index.html');
    expect(html, contains('href="/docs/en/reading/#pages"'));
    expect(html, contains('href="/docs/en/"'));
    expect(
      html,
      contains(
        'href="https://github.com/EduardoSA8006/galley/blob/abc/'
        'benchmark/README.md"',
      ),
    );
    expect(html, contains('href="/docs/pt-BR/getting-started/"'));
    // O markdown codifica o não ASCII do destino; o navegador decodifica a
    // âncora antes de procurar o id.
    expect(
      html,
      contains(
        'href="/docs/pt-BR/getting-started/'
        '#${Uri.encodeFull('seleção-destaques-e-notas')}"',
      ),
    );
    expect(html, contains('href="https://pub.dev/packages/galley"'));
    expect(html, contains('href="#example-1"'));
    expect(html, contains('src="/logo/logo.png" alt="logo"'));
    // HTML cru no Markdown também.
    expect(html, contains('<img src="/logo/logo.png" alt="Galley">'));
    expect(html, isNot(contains('../logo/')));
    // Nenhum `.md` sobra, fora os links para o GitHub.
    expect(
      html,
      isNot(contains(RegExp(r'href="(?!https://github\.com/)[^"]*\.md'))),
    );
  });

  test('o id dos títulos é o githubSlug do texto renderizado', () async {
    final html = read(await build('out'), 'docs/en/getting-started/index.html');
    final ids = [
      for (final m in RegExp(r'<h[1-6] id="([^"]*)"').allMatches(html)) m[1],
    ];
    final seen = <String, int>{};
    expect(ids, [
      for (final text in [
        'Getting started',
        'Seleção, destaques e notas',
        'GalleyLayout units',
        'Example',
        'Example',
        "What's new?",
        'Linked title & more',
      ])
        githubSlug(text, seen),
    ]);
    expect(ids, [
      'getting-started',
      'seleção-destaques-e-notas',
      'galleylayout-units',
      'example',
      'example-1',
      'whats-new',
      'linked-title--more',
    ]);
  });

  test('título, língua, troca de língua e índice no template', () async {
    final out = await build('out');
    final en = read(out, 'docs/en/getting-started/index.html');
    expect(en, contains('<html lang="en">'));
    expect(en, contains('<title>Getting started</title>'));
    expect(en, contains('href="/docs/pt-BR/getting-started/"'));
    expect(en, contains('href="/docs/en/"'));
    expect(en, isNot(contains('{{')));

    for (final path in [
      'docs/pt-BR/index.html',
      'docs/pt-BR/getting-started/index.html',
      'docs/pt-BR/reading/index.html',
    ]) {
      expect(read(out, path), contains('<html lang="pt-BR">'), reason: path);
    }
    final pt = read(out, 'docs/pt-BR/getting-started/index.html');
    expect(pt, contains('<title>Primeiros passos</title>'));
    expect(pt, contains('href="/docs/en/getting-started/"'));
    expect(pt, contains('href="/docs/pt-BR/"'));
  });

  test('código sem realce e com o texto escapado', () async {
    final html = read(await build('out'), 'docs/en/getting-started/index.html');
    expect(html, contains('final a = 1 &lt; 2 &amp;&amp; 3 &gt; 2;'));
    expect(html, isNot(contains('<script')));
  });

  test('determinismo: o mesmo commit dá os mesmos bytes', () async {
    final a = await build('a');
    final b = await build('b');
    expect(files(b), files(a));
    for (final path in files(a)) {
      expect(
        File('${b.path}/$path').readAsBytesSync(),
        File('${a.path}/$path').readAsBytesSync(),
        reason: path,
      );
    }
    // Regerar por cima da saída anterior também não deixa sobra.
    File('${a.path}/docs/en/old/index.html')
      ..createSync(recursive: true)
      ..writeAsStringSync('velho');
    await buildSite(repoRoot: repo, out: a, commit: 'abc');
    expect(files(a), files(b));
  });

  test('o commit entra no manifesto e nos links para o GitHub', () async {
    final out = await build('out', commit: 'f00d');
    final manifest =
        jsonDecode(read(out, 'docs/manifest.json')) as Map<String, Object?>;
    expect(manifest['commit'], 'f00d');
    expect(
      read(out, 'docs/en/getting-started/index.html'),
      contains('/galley/blob/f00d/benchmark/README.md'),
    );
  });

  test('recusa apagar uma pasta de saída que não é um site', () async {
    final out = Directory('${tmp.path}/other')..createSync();
    File('${out.path}/important.txt').writeAsStringSync('não apague');
    await expectLater(
      buildSite(repoRoot: repo, out: out, commit: 'abc'),
      throwsA(isA<StateError>()),
    );
    expect(File('${out.path}/important.txt').existsSync(), isTrue);
  });

  test('erro na landing não apaga nem escreve a saída anterior', () async {
    final out = await build('out');
    final before = files(out);
    File('${repo.path}/tool/site/landing/strings.json').writeAsStringSync('{');
    await expectLater(
      buildSite(repoRoot: repo, out: out, commit: 'outro'),
      throwsA(isA<StateError>()),
    );
    expect(files(out), before);
    expect(read(out, 'docs/manifest.json'), contains('"abc"'));
  });
}
