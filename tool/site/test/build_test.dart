import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart';
import 'package:site/site.dart';
import 'package:site/src/landing.dart'
    show
        codeFrameChrome,
        readLandingStrings,
        readPackageVersion,
        readSiteChrome,
        siteValues;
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
        containsAll([
          'landing-assets/copy.js',
          'landing-assets/landing.css',
          'landing-assets/site.css',
          'landing-assets/docs.css',
        ]),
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

  test('os guias aplicam o tema antes da pintura', () async {
    final out = await build('tema');
    final html = read(out, 'docs/en/getting-started/index.html');
    for (final needle in [
      "localStorage.getItem('galley-theme')",
      'try',
      'catch',
    ]) {
      expect(html, contains(needle), reason: needle);
    }
    expect(
      html.indexOf("localStorage.getItem('galley-theme')"),
      lessThan(html.indexOf('rel="stylesheet"')),
    );
  });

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

  /// Guias de docs gerados (en e pt-BR), relativos à saída.
  const docPages = [
    'docs/en/index.html',
    'docs/en/getting-started/index.html',
    'docs/en/reading/index.html',
    'docs/pt-BR/index.html',
    'docs/pt-BR/getting-started/index.html',
    'docs/pt-BR/reading/index.html',
  ];

  /// O trecho de [html] que começa em [open] e vai até `</tag>`, inclusive.
  String element(String html, String open, String tag) {
    final start = html.indexOf(open);
    expect(start, isNonNegative, reason: open);
    final end = html.indexOf('</$tag>', start);
    return html.substring(start, end + '</$tag>'.length);
  }

  test(
    'as páginas de docs usam o CSS, as fontes e o script da landing',
    () async {
      final out = await build('out');
      for (final path in docPages) {
        final html = read(out, path);
        expect(
          html,
          contains(
            '<link rel="stylesheet" href="/landing-assets/site.css">\n'
            '<link rel="stylesheet" href="/landing-assets/docs.css">',
          ),
          reason: path,
        );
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
        // Só um script externo, o do botão de copiar, opcional (defer); o outro é o do tema, inline.
        expectOnlyThemeAndCopyScripts(html, reason: path);
        expect(
          html,
          contains('<script src="/landing-assets/copy.js" defer></script>'),
        );
        expect(html, isNot(contains('<style')), reason: path);
        expect(
          html,
          isNot(contains(RegExp(r'\son[a-z]+=', caseSensitive: false))),
        );
      }
      // O rótulo da região de código que rola vem da tabela de textos, na
      // língua (os do botão de copiar já vêm na moldura de cada bloco).
      expect(
        read(out, 'docs/en/reading/index.html'),
        contains('<body class="docs" data-code-label="Code">'),
      );
      expect(
        read(out, 'docs/pt-BR/reading/index.html'),
        contains('<body class="docs" data-code-label="Código">'),
      );
      // As fontes saem de site.css, comum às docs e à landing, com reserva de
      // sistema.
      final css = read(out, 'landing-assets/site.css');
      expect(css, contains('font-family: "Galley Sans"'));
      expect(css, contains('font-family: "Galley Mono"'));
      expect(css, contains('url("fonts/galley-sans.woff2")'));
      expect(css, contains('url("fonts/galley-mono.woff2")'));
      expect(css, contains('font-display: swap'));
      expect(css, contains('"Galley Sans", system-ui'));
      expect(css, contains('"Galley Mono", ui-monospace'));
      for (final file in [
        'landing-assets/docs.css',
        'landing-assets/fonts/galley-sans.woff2',
        'landing-assets/fonts/galley-mono.woff2',
        'landing-assets/fonts/OFL.txt',
      ]) {
        expect(File('${out.path}/$file').existsSync(), isTrue, reason: file);
      }
    },
  );

  test('guia: ícones no cabeçalho, nome acessível e ícones do botão de copiar', () async {
    final out = await build('out');
    final strings = readLandingStrings(repo);
    for (final lang in ['en', 'pt-BR']) {
      final html = read(out, 'docs/$lang/getting-started/index.html');
      final known = {
        'pub.dev',
        'GitHub',
        strings[lang]!['theme_label'],
        strings[lang]!['code_copy_label'],
      };
      var iconOnly = 0;
      for (final m in RegExp(
        r'<(a|button)\b([^>]*)>([\s\S]*?)</\1>',
      ).allMatches(html.substring(html.indexOf('<body')))) {
        final text = m[3]!
            .replaceAll(RegExp(r'<svg\b[\s\S]*?</svg>'), '')
            .replaceAll(RegExp('<[^>]*>'), '')
            .trim();
        if (text.isNotEmpty || m[3]!.contains('<img')) continue;
        iconOnly++;
        final label = RegExp(r'aria-label="([^"]+)"').firstMatch(m[2]!)?[1];
        expect(known, contains(label), reason: '$lang: ${m[0]}');
        expect(m[2], contains('data-tip="$label"'), reason: '$lang: ${m[0]}');
      }
      // pub.dev, GitHub, tema e o copiar do único bloco do guia.
      expect(iconOnly, lang == 'en' ? 4 : 3, reason: lang);
      final header = RegExp(r'<header class="site-header">[\s\S]*?</header>')
          .firstMatch(html)![0]!;
      expect('class="theme-toggle'.allMatches(header), hasLength(1));
      expect(
        header,
        contains(
          RegExp(
            '<button type="button" class="theme-toggle icon-btn" '
            'aria-pressed="false" aria-label="${strings[lang]!['theme_label']}"',
          ),
        ),
        reason: lang,
      );
      final docsLabel = strings[lang]!['docs_label'];
      expect(
        html,
        contains(RegExp('<a class="nav-docs"[^>]*data-tip="$docsLabel"')),
        reason: lang,
      );
      // O botão de copiar de cada bloco já vem no HTML, com os dois ícones.
      expect(html, isNot(contains('<template id="copy-icons">')));
      if (lang == 'en') {
        final copy = RegExp(
          r'<button\b[^>]*class="copy icon-btn"[^>]*>[\s\S]*?</button>',
        ).firstMatch(html)![0]!;
        expect(copy, contains('icon-copy'));
        expect(copy, contains('icon-check'));
      }
    }
  });

  test('cabeçalho e rodapé das docs são os da landing', () async {
    final out = await build('out');
    for (final (lang, home, other) in [
      ('en', 'index.html', 'pt-BR'),
      ('pt-BR', 'pt-BR/index.html', 'en'),
    ]) {
      final landing = read(out, home);
      final docs = read(out, 'docs/$lang/getting-started/index.html');
      // Rodapé idêntico ao da landing na mesma língua.
      expect(
        element(docs, '<footer class="site-footer">', 'footer'),
        element(landing, '<footer class="site-footer">', 'footer'),
        reason: lang,
      );
      // Cabeçalho idêntico, exceto a troca de língua, que leva ao mesmo
      // guia na outra língua.
      final landingHeader = element(
        landing,
        '<header class="site-header">',
        'header',
      );
      final docsHeader = element(
        docs,
        '<header class="site-header">',
        'header',
      );
      final landingSwitch = lang == 'en' ? '/pt-BR/' : '/';
      expect(
        docsHeader,
        landingHeader.replaceFirst(
          '<a class="nav-lang" href="$landingSwitch" hreflang="$other"',
          '<a class="nav-lang" href="/docs/$other/getting-started/" hreflang="$other"',
        ),
        reason: lang,
      );
      expect(docsHeader, isNot(landingHeader), reason: lang);
      // A marca leva à home da língua; a versão vem do pubspec.
      final homeHref = lang == 'en' ? '/' : '/pt-BR/';
      expect(docsHeader, contains('<a class="brand" href="$homeHref">'));
      expect(docsHeader, contains('>$fixtureVersion</span>'));
      expect(
        docsHeader,
        contains('<a class="nav-docs" href="/docs/$lang/" data-tip='),
      );
    }
    // No índice das docs, a troca de língua leva ao índice da outra.
    expect(
      read(out, 'docs/pt-BR/index.html'),
      contains(
        '<a class="nav-lang" href="/docs/en/" hreflang="en" lang="en" aria-label="English (EN)">',
      ),
    );
  });

  test(
    'o <main> das docs é o Markdown renderizado, com qualquer molde',
    () async {
      // O conteúdo de cada guia é o Markdown renderizado sem a primeira
      // linha (o link de troca de língua, que no site fica no cabeçalho): o
      // molde só envolve o <main>.
      String mainOf(String html) => element(html, '<main>\n', 'main');
      String expected(String path) {
        final [_, lang, ...rest] = path.split('/');
        final file = rest.length == 1 ? 'README.md' : '${rest.first}.md';
        final other = lang == 'en' ? 'pt-BR' : 'en';
        final [first, ...body] = File('${repo.path}/doc/$lang/$file')
            .readAsLinesSync();
        expect(
          first,
          matches(RegExp('^\\[[^\\]]+\\]\\(\\.\\./$other/$file\\)\$')),
        );
        final page = renderGuide(
          body.join('\n'),
          lang: lang,
          fromFile: file,
          commit: 'abc',
        );
        final values = siteValues(
          readLandingStrings(repo),
          lang,
          readPackageVersion(repo),
        );
        final framed = frameCodeBlocks(
          page.html,
          codeFrameChrome({...values, ...readSiteChrome(repo).icons}),
        );
        return '<main>\n$framed\n</main>';
      }

      final com = await build('com');
      for (final path in docPages) {
        final main = mainOf(read(com, path));
        expect(main, expected(path), reason: path);
        expect(main, startsWith('<main>\n<h1 '), reason: path);
      }
      // Com um molde mínimo (sem cabeçalho, rodapé, CSS nem script), o <main>
      // e o manifesto saem iguais.
      File('${repo.path}/tool/site/template.html').writeAsStringSync(
        '<!DOCTYPE html>\n<title>{{title}}</title>\n'
        '<main>\n{{content}}\n</main>\n',
      );
      final sem = await build('sem');
      for (final path in docPages) {
        expect(mainOf(read(sem, path)), mainOf(read(com, path)), reason: path);
      }
      expect(read(sem, 'docs/manifest.json'), read(com, 'docs/manifest.json'));
    },
  );

  group('o link de troca de língua do topo do guia fica de fora', () {
    String render(String markdown, {String lang = 'en'}) => renderGuide(
      markdown,
      lang: lang,
      fromFile: 'reading.md',
      commit: 'abc',
    ).html;

    test('sai quando é só o link para o mesmo guia na outra língua', () {
      expect(
        render('[Português](../pt-BR/reading.md)\n\n# Reading\n'),
        '<h1 id="reading">Reading</h1>',
      );
      expect(
        render('\n\n[English](../en/reading.md)\n# Leitura\n', lang: 'pt-BR'),
        '<h1 id="leitura">Leitura</h1>',
      );
    });

    test('fica quando não é exatamente esse link', () {
      for (final markdown in [
        // Outro guia, âncora, mesma língua, mais texto, dois links.
        '[Português](../pt-BR/search.md)\n\n# Reading\n',
        '[Português](../pt-BR/reading.md#leitura)\n\n# Reading\n',
        '[Same](../en/reading.md)\n\n# Reading\n',
        '[Português](../pt-BR/reading.md), em tradução.\n\n# Reading\n',
        '[A](../pt-BR/reading.md) [B](../pt-BR/reading.md)\n\n# Reading\n',
        // Fora do topo.
        '# Reading\n\n[Português](../pt-BR/reading.md)\n',
      ]) {
        expect(render(markdown), contains('<a href="'), reason: markdown);
      }
    });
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
    // Nenhum realce: o único script externo é o do botão de copiar.
    expect(
      html,
      contains('<pre><code class="language-dart" id="CodeBlock-1">final a'),
    );
    expectOnlyThemeAndCopyScripts(html);
    expect(html, contains('<script src="/landing-assets/copy.js" defer>'));
  });

  test('id do bloco de código não colide com a âncora de um título', () async {
    final guide = File('${repo.path}/doc/en/getting-started.md');
    guide.writeAsStringSync('${guide.readAsStringSync()}\n## Code 1\n');
    final html = read(await build('out'), 'docs/en/getting-started/index.html');
    expect(html, contains('id="code-1"')); // a âncora do título
    final ids = RegExp(r' id="([^"]+)"')
        .allMatches(html)
        .map((m) => m[1])
        .toList();
    expect(ids.where((id) => id == 'code-1'), hasLength(1));
    expect(ids, contains('CodeBlock-1'));
    expect(ids.toSet(), hasLength(ids.length));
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
