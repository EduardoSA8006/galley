import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart' show regionsOf;
import 'package:site/site.dart';
import 'package:site/src/landing.dart';
import 'package:site/src/template_fill.dart';
import 'package:test/test.dart';

import 'support/fixture_repo.dart';

/// O repositório real (os testes rodam em `tool/site`).
final Directory _realRepo = Directory('../..');

const String _site = 'https://galley.eduardoalves.online';

/// Se o `node` roda (`node --version`).
bool _hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  late Directory tmp;
  late Directory repo;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('site_landing_');
    repo = createFixtureRepo(tmp);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File stringsFile(Directory root) =>
      File('${root.path}/tool/site/landing/strings.json');

  Map<String, Map<String, Object?>> rawStrings(Directory root) => {
    for (final MapEntry(:key, :value) in (jsonDecode(
      stringsFile(root).readAsStringSync(),
    ) as Map<String, Object?>).entries)
      key: value! as Map<String, Object?>,
  };

  void writeStrings(Map<String, Map<String, Object?>> strings) =>
      stringsFile(repo).writeAsStringSync(jsonEncode(strings));

  Map<String, String> pages(Directory root) => {
    for (final file in renderLanding(root)) file.path: file.html,
  };

  /// Conteúdo do bloco de código do quick start, ainda escapado.
  String quickStartBlock(String html) {
    final blocks = RegExp(
      r'<pre\b[^>]*><code class="language-dart"[^>]*>([\s\S]*?)</code></pre>',
    ).allMatches(html).toList();
    expect(blocks, hasLength(1));
    return blocks.single[1]!;
  }

  /// As tags `<a …>` e `<link …>` de [html] com `href`.
  List<String> tagsWithHref(String html) => [
    for (final m in RegExp(r'<(?:a|link)\b[^>]*>').allMatches(html))
      if (m[0]!.contains('href="')) m[0]!,
  ];

  String hrefOf(String tag) => RegExp(r'\bhref="([^"]*)"').firstMatch(tag)![1]!;

  String? hreflangOf(String tag) =>
      RegExp(r'\bhreflang="([^"]*)"').firstMatch(tag)?[1];

  test('renderLanding devolve en, pt-BR e 404, nessa ordem', () {
    expect(
      [for (final f in renderLanding(repo)) f.path],
      ['index.html', 'pt-BR/index.html', '404.html'],
    );
  });

  group('textos', () {
    test('as duas línguas têm as mesmas chaves', () {
      final strings = readLandingStrings(_realRepo);
      expect(strings.keys, unorderedEquals(['en', 'pt-BR']));
      expect(strings['en']!.keys.toSet(), strings['pt-BR']!.keys.toSet());
    });

    test('chave faltando em uma língua é erro com o nome da chave', () {
      final strings = rawStrings(repo);
      strings['pt-BR']!.remove('headline');
      writeStrings(strings);
      expect(
        () => readLandingStrings(repo),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(
              contains('tool/site/landing/strings.json'),
              contains('pt-BR'),
              contains('headline'),
            ),
          ),
        ),
      );
    });

    test('chave igual a valor calculado é erro', () {
      final strings = rawStrings(repo);
      for (final lang in strings.values) {
        lang['version'] = '1.0.0';
      }
      writeStrings(strings);
      expect(
        () => readLandingStrings(repo),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('strings.json'), contains('version')),
          ),
        ),
      );
    });

    test('chave fora do padrão, valor não-string e língua a mais são erro', () {
      final original = stringsFile(repo).readAsStringSync();
      for (final change in <void Function(Map<String, Map<String, Object?>>)>[
        (s) => s.values.forEach((l) => l['Tagline'] = 'x'),
        (s) => s.values.forEach((l) => l['tag-line'] = 'x'),
        (s) => s.values.forEach((l) => l['count'] = 3),
        (s) => s['fr'] = {...s['en']!},
        (s) => s.remove('pt-BR'),
      ]) {
        stringsFile(repo).writeAsStringSync(original);
        final strings = rawStrings(repo);
        change(strings);
        writeStrings(strings);
        expect(
          () => readLandingStrings(repo),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'message',
              contains('tool/site/landing/strings.json:'),
            ),
          ),
        );
      }
      stringsFile(repo).writeAsStringSync('[');
      expect(() => readLandingStrings(repo), throwsStateError);
    });

    test('valor é escapado, exceto chave terminada em _html', () {
      final strings = rawStrings(repo);
      strings['en']!['headline'] = 'a <b> & "c"';
      strings['en']!['extra_html'] = '<em>ok</em>';
      strings['pt-BR']!['extra_html'] = '<em>ok</em>';
      writeStrings(strings);
      final en = pages(repo)['index.html']!;
      expect(en, contains('a &lt;b&gt; &amp; &quot;c&quot;'));
      expect(en, isNot(contains('<b>')));
    });
  });

  test('rotas e língua', () {
    final out = pages(repo);
    final en = out['index.html']!;
    final pt = out['pt-BR/index.html']!;
    expect(en, contains('<html lang="en">'));
    expect(pt, contains('<html lang="pt-BR">'));
    for (final (html, canonical, locale) in [
      (en, '$_site/', 'en_US'),
      (pt, '$_site/pt-BR/', 'pt_BR'),
    ]) {
      expect(
        html,
        contains('<link rel="alternate" hreflang="en" href="$_site/">'),
      );
      expect(
        html,
        contains(
          '<link rel="alternate" hreflang="pt-BR" href="$_site/pt-BR/">',
        ),
      );
      expect(
        html,
        contains('<link rel="alternate" hreflang="x-default" href="$_site/">'),
      );
      expect(html, contains('<link rel="canonical" href="$canonical">'));
      expect(html, contains('<meta property="og:url" content="$canonical">'));
      expect(
        html,
        contains(
          '<meta property="og:image" '
          'content="$_site/logo/galley-social-preview.png">',
        ),
      );
      expect(html, contains('<meta property="og:locale" content="$locale">'));
      expect(
        html,
        contains('<meta name="twitter:card" content="summary_large_image">'),
      );
      expect(
        html,
        contains(
          '<meta name="twitter:image" '
          'content="$_site/logo/galley-social-preview.png">',
        ),
      );
      expect(html, contains('<meta name="description" content="'));
      expect(html, contains('<title>'));
      expect(html, isNot(contains('{{')));
    }
  });

  test('links na língua certa (Review Focus 3)', () {
    final out = pages(repo);
    for (final (path, lang, other, otherHome) in [
      ('index.html', 'en', 'pt-BR', '/pt-BR/'),
      ('pt-BR/index.html', 'pt-BR', 'en', '/'),
    ]) {
      final tags = tagsWithHref(out[path]!);
      for (final tag in tags) {
        final href = hrefOf(tag);
        if (!href.startsWith('/docs/')) continue;
        // A outra língua das docs só num <a hreflang> dela (ruling P3).
        final ok =
            href.startsWith('/docs/$lang/') ||
            (tag.startsWith('<a ') &&
                hreflangOf(tag) == other &&
                href.startsWith('/docs/$other/'));
        expect(ok, isTrue, reason: '$path: $tag');
      }
      // A única ida para a página da outra língua é a troca de idioma.
      final toOther = [
        for (final tag in tags)
          if (hrefOf(tag) == otherHome ||
              (otherHome != '/' && hrefOf(tag).startsWith(otherHome)))
            tag,
      ];
      expect(toOther, hasLength(1), reason: path);
      expect(toOther.single, startsWith('<a '));
      expect(hreflangOf(toOther.single), other);
    }
    // Na en, nenhum link interno para /pt-BR/ fora a troca (já contado); na
    // pt-BR, os links para a própria página ficam em /pt-BR/.
    expect(out['pt-BR/index.html'], contains('href="/docs/pt-BR/"'));
    expect(out['index.html'], contains('href="/docs/en/"'));
    expect(out['pt-BR/index.html'], contains('href="/docs/pt-BR/stability/"'));
    expect(out['index.html'], contains('href="/docs/en/stability/"'));
  });

  group('quick start igual ao trecho (Review Focus 1)', () {
    test('repositório de teste', () {
      for (final html in pages(repo).entries.take(2).map((e) => e.value)) {
        final block = quickStartBlock(html);
        expect(block, contains('&lt;int&gt;'));
        expect(block, contains('&amp;&amp;'));
        expect(block, isNot(contains('<int>')));
        expect(block, isNot(contains('<')));
        expect(
          decodeEntities(block),
          regionsOf(fixtureQuickStart)['quick-start'],
        );
      }
    });

    test('repositório real', () {
      final region = regionsOf(
        File('${_realRepo.path}/doc/snippets/quick_start.dart')
            .readAsStringSync(),
      )['quick-start'];
      expect(region, isNotNull);
      for (final html in pages(_realRepo).entries.take(2).map((e) => e.value)) {
        final block = quickStartBlock(html);
        expect(block, contains('State&lt;BookReader&gt;'));
        expect(decodeEntities(block), region);
      }
      expect(quickStartCode(_realRepo), region);
    });

    test('sem a região quick-start é erro', () {
      File('${repo.path}/doc/snippets/quick_start.dart')
          .writeAsStringSync('// nada\n');
      expect(() => quickStartCode(repo), throwsStateError);
    });
  });

  test('versão do pubspec', () {
    expect(readPackageVersion(repo), fixtureVersion);
    for (final html in pages(repo).entries.take(2).map((e) => e.value)) {
      expect(html, contains(fixtureVersion));
    }
    File('${repo.path}/pubspec.yaml')
        .writeAsStringSync('name: galley\n# version: 1.0.0\n');
    expect(() => readPackageVersion(repo), throwsStateError);
    expect(() => renderLanding(repo), throwsStateError);
  });

  test('funciona sem JS', () {
    for (final html in pages(repo).entries.take(2).map((e) => e.value)) {
      expectOnlyThemeAndCopyScripts(html);
      expect(
        html,
        contains('<script src="/landing-assets/copy.js" defer></script>'),
      );
      expect(
        html,
        isNot(contains(RegExp(r'\son[a-z]+=', caseSensitive: false))),
      );
      final buttons = RegExp(r'<button\b[^>]*>').allMatches(html).toList();
      expect(buttons, isNotEmpty);
      for (final button in buttons) {
        expect(button[0], contains(' hidden'));
      }
      final withoutScripts = html.replaceAll(
        RegExp(r'<script\b[\s\S]*?</script>'),
        '',
      );
      expect(withoutScripts, contains('flutter pub add galley'));
    }
  });

  test(
    'imagens com alt e tamanho; assets da landing existem na saída',
    () async {
      final out = Directory('${tmp.path}/out');
      await buildSite(repoRoot: repo, out: out, commit: 'abc');
      for (final path in ['index.html', 'pt-BR/index.html', '404.html']) {
        final html = File('${out.path}/$path').readAsStringSync();
        for (final m in RegExp(r'<img\b[^>]*>').allMatches(html)) {
          final tag = m[0]!;
          expect(tag, matches(RegExp(r'\balt="')), reason: tag);
          expect(tag, matches(RegExp(r'\bwidth="\d+"')), reason: tag);
          expect(tag, matches(RegExp(r'\bheight="\d+"')), reason: tag);
        }
        final refs = [
          for (final m in RegExp(
            r'\b(?:src|href)="(/landing-assets/[^"]*)"',
          ).allMatches(html))
            m[1]!,
          // Candidatos do srcset (variantes de 400 px da vitrine).
          for (final m in RegExp(r'\bsrcset="([^"]*)"').allMatches(html))
            for (final candidate in m[1]!.split(','))
              candidate.trim().split(' ').first,
        ];
        expect(refs, isNotEmpty, reason: path);
        for (final ref in refs) {
          expect(
            File('${out.path}$ref').existsSync(),
            isTrue,
            reason: '$path: $ref',
          );
        }
      }
    },
  );

  group('sem números sem dados', () {
    test('a guarda acha números de desempenho', () {
      expect(performanceFigures('<p>3× faster, 20 % less, 120 ms</p>'), [
        '3×',
        '20 %',
        '120 ms',
      ]);
      expect(performanceFigures('<meta name="d" content="2.5 MB smaller">'), [
        '2.5 MB',
      ]);
      expect(
        performanceFigures(
          '<p>beta 0.x, version 0.1.0, 5 languages</p>'
          '<pre><code>60 fps</code></pre><code>3x</code>',
        ),
        isEmpty,
      );
    });

    test('nas páginas', () {
      for (final root in [repo, _realRepo]) {
        final out = pages(root);
        for (final path in ['index.html', 'pt-BR/index.html', '404.html']) {
          expect(performanceFigures(out[path]!), isEmpty, reason: path);
        }
      }
    });

    test('nos textos reais', () {
      final forbidden = [
        for (final p in [
          r'\bfast(er|est)?\b',
          r'\blightweight\b',
          r'\bblazing\b',
          r'\brápid[oa]s?\b',
          r'\bveloz\b',
          r'\bleves?\b',
          r'\bcyrillic\b',
          r'\bgreek\b',
          r'\bcirílico\b',
          r'\bgrego\b',
          'several times',
          'várias vezes',
        ])
          RegExp(p, caseSensitive: false, unicode: true),
      ];
      for (final MapEntry(key: lang, value: strings) in readLandingStrings(
        _realRepo,
      ).entries) {
        for (final MapEntry(:key, :value) in strings.entries) {
          for (final pattern in forbidden) {
            expect(
              pattern.hasMatch(value),
              isFalse,
              reason: '$lang.$key: ${pattern.pattern}',
            );
          }
          expect(performanceFigures(value), isEmpty, reason: '$lang.$key');
        }
      }
    });
  });

  test('textos literais exigidos', () {
    final strings = readLandingStrings(_realRepo);
    // A frase de posicionamento sai em duas chaves (a segunda em destaque).
    expect(
      '${strings['en']!['headline']} ${strings['en']!['headline_accent']}',
      'A native EPUB reader for Flutter. Pure Dart, no WebView.',
    );
    expect(strings['en']!['switch_label'], 'Português');
    expect(strings['pt-BR']!['switch_label'], 'English');
    expect(
      strings['en']!['scripts_line'],
      'Latin, horizontal CJK with ruby, Arabic and Hebrew (RTL/bidi), '
      'hyphenation in 5 languages',
    );
    expect(
      strings['pt-BR']!['scripts_line'],
      'Escrita latina, CJK horizontal com ruby, árabe e hebraico (RTL/bidi), '
      'hifenização em 5 idiomas',
    );
    expect(
      strings['en']!['benchmarks_pending'],
      'Benchmarks against other Flutter EPUB readers are being measured on '
      'a real device. Results will be published here.',
    );
    expect(
      strings['pt-BR']!['benchmarks_pending'],
      'Os benchmarks contra outros leitores de EPUB para Flutter estão sendo '
      'medidos em um aparelho real. Os resultados serão publicados aqui.',
    );
    for (final lang in ['en', 'pt-BR']) {
      for (var i = 1; i <= 8; i++) {
        expect(strings[lang]!['feature_$i'], isNotEmpty, reason: '$lang $i');
      }
    }
    final en = pages(_realRepo)['index.html']!;
    expect(en, contains('<p>${strings['en']!['benchmarks_pending']}</p>'));
    expect(en, isNot(contains('<video')));
  });

  test('todas as páginas aplicam o tema antes da pintura', () {
    for (final MapEntry(:key, :value) in pages(repo).entries) {
      for (final needle in [
        "localStorage.getItem('galley-theme')",
        'try',
        'catch',
      ]) {
        expect(value, contains(needle), reason: '$key: $needle');
      }
      expect(
        value.indexOf("localStorage.getItem('galley-theme')"),
        lessThan(value.indexOf('rel="stylesheet"')),
        reason: key,
      );
    }
  });

  test('as folhas de estilo não seguem o sistema', () {
    final dir = Directory('${_realRepo.path}/tool/site/landing/landing-assets');
    final sheets = [
      for (final f in dir.listSync())
        if (f is File && f.path.endsWith('.css')) f,
    ];
    expect(sheets, isNotEmpty);
    for (final sheet in sheets) {
      final css = sheet.readAsStringSync();
      expect(css, isNot(contains('prefers-color-scheme')), reason: sheet.path);
      expect(
        css,
        isNot(contains('color-scheme: light dark')),
        reason: sheet.path,
      );
    }
    final site = File('${dir.path}/site.css').readAsStringSync();
    expect(site, contains('[data-theme="dark"]'));
    expect(site, contains('color-scheme: light'));
    final dark = RegExp(r':root\[data-theme="dark"\]\s*\{([^}]*)\}')
        .firstMatch(site);
    expect(dark, isNotNull);
    expect(dark![1], contains('color-scheme: dark'));
  });

  test('no escuro as folhas brancas ficam só com a sombra (impeccable)', () {
    // Fio de 1 px + sombra larga em toda a fileira é assinatura de UI
    // genérica: no fundo marinho a folha branca já se destaca, então o fio
    // fica só na página de tema escuro, que sumiria sem ele.
    final css = File(
      '${_realRepo.path}/tool/site/landing/landing-assets/landing.css',
    ).readAsStringSync();
    expect(
      css,
      matches(
        RegExp(
          r'\[data-theme="dark"\] \.pages img,\s*\[data-theme="dark"\] '
          r'\.gallery img\s*\{\s*border-width:\s*0;',
        ),
      ),
    );
    expect(
      css,
      matches(
        RegExp(
          r'\[data-theme="dark"\] \.gallery \.page-dark\s*\{[^}]*'
          r'border-width:\s*1px',
        ),
      ),
    );
  });

  test(
    'no celular o botão de tema da 404 fica na linha da marca (impeccable)',
    () {
      // A 404 só tem o botão de tema na navegação; a regra do celular que põe
      // a navegação numa linha inteira o deixava órfão embaixo da marca.
      final notFound = File(
        '${_realRepo.path}/tool/site/landing/not-found.html',
      ).readAsStringSync();
      expect(notFound, contains('<nav class="nav-solo" aria-label="Main">'));
      final site = File(
        '${_realRepo.path}/tool/site/landing/landing-assets/site.css',
      ).readAsStringSync();
      final phone = site.substring(site.indexOf('@media (max-width: 47.5rem)'));
      expect(
        phone,
        matches(RegExp(r'\.site-header \.nav-solo\s*\{\s*width:\s*auto;')),
      );
    },
  );

  test('404 com a identidade nova', () {
    // A base comum (site.css) antes do CSS da landing, nas três páginas.
    for (final MapEntry(:key, :value) in pages(repo).entries) {
      expect(
        value,
        contains(
          '<link rel="stylesheet" href="/landing-assets/site.css">\n'
          '<link rel="stylesheet" href="/landing-assets/landing.css">',
        ),
        reason: key,
      );
    }
    final html = pages(repo)['404.html']!;
    for (final href in ['/docs/en/', '/docs/pt-BR/', '/', '/pt-BR/']) {
      expect(html, contains('href="$href"'), reason: href);
    }
    // Não é o template das docs.
    final template = File('${repo.path}/tool/site/template.html')
        .readAsStringSync();
    expect(html, isNot(contains('<body class="docs"')));
    expect(template, contains('<body class="docs"'));
    expect(html, isNot(contains('{{')));
  });

  test('fileira do hero em carrossel: a cópia é decorativa', () {
    List<String> attr(String html, String name) => [
      for (final m in RegExp(r'<img\b[^>]*>').allMatches(html))
        RegExp('\\b$name="([^"]*)"').firstMatch(m[0]!)![1]!,
    ];
    for (final html in pages(_realRepo).entries.take(2).map((e) => e.value)) {
      final track = RegExp(r'<div class="pages-track">([\s\S]*?)</div>')
          .firstMatch(html)![1]!;
      final lists = RegExp(r'<ul\b([^>]*)>([\s\S]*?)</ul>')
          .allMatches(track)
          .toList();
      expect(lists, hasLength(2));
      final (first, copy) = (lists[0], lists[1]);
      expect(first[1], contains('aria-label="'));
      expect(first[1], isNot(contains('aria-hidden')));
      expect(copy[1], ' aria-hidden="true"');
      // Mesmas páginas, na mesma ordem, para a emenda não saltar.
      expect(attr(copy[2]!, 'src'), attr(first[2]!, 'src'));
      final heroAlts = attr(first[2]!, 'alt');
      expect(heroAlts, everyElement(isNotEmpty));
      expect(heroAlts.toSet(), hasLength(heroAlts.length));
      expect(attr(copy[2]!, 'alt'), everyElement(isEmpty));
      // A galeria descreve as mesmas páginas com outro texto.
      final gallery = RegExp(r'<ul class="gallery">([\s\S]*?)</ul>')
          .firstMatch(html)![1]!;
      final galleryAlts = attr(gallery, 'alt');
      expect(galleryAlts, everyElement(isNotEmpty));
      expect(galleryAlts.toSet().intersection(heroAlts.toSet()), isEmpty);
      // Fora a cópia, alt vazio só no logo ao lado do nome "Galley".
      final rest = html.replaceFirst(copy[0]!, '');
      for (final m in RegExp(
        r'<img\b[^>]*\balt=""[^>]*>\n(.*)',
      ).allMatches(rest)) {
        expect(m[1], contains('>Galley</span>'), reason: m[0]);
      }
    }
  });

  test('carrossel com controle de pausa só em CSS, nas duas línguas', () {
    final strings = readLandingStrings(_realRepo);
    final out = pages(_realRepo);
    for (final (path, lang) in [
      ('index.html', 'en'),
      ('pt-BR/index.html', 'pt-BR'),
    ]) {
      final html = out[path]!;
      final pause = strings[lang]!['pause_label']!;
      expect(pause, isNotEmpty);
      // A caixa vem antes da fileira (seletor de irmão `~`) e se nomeia
      // pelo `label` de texto fixo (nome acessível = texto visível).
      const input =
          '<input type="checkbox" id="pages-pause" '
          'class="pages-pause visually-hidden">';
      expect(input.allMatches(html), hasLength(1), reason: path);
      expect(
        html.indexOf(input),
        lessThan(html.indexOf('<div class="pages">')),
        reason: path,
      );
      // Só ícones (pausar e tocar) à vista; o texto fica para o leitor de tela.
      expect(
        html,
        contains(
          RegExp(
            '<label for="pages-pause" class="pages-toggle" '
            'data-tip="${RegExp.escape(pause)}" '
            'data-tip-checked="${RegExp.escape(strings[lang]!['play_label']!)}">'
            r'<svg [^>]*icon-pause[\s\S]*?</svg>'
            r'<svg [^>]*icon-play[\s\S]*?</svg>'
            '<span class="visually-hidden">${RegExp.escape(pause)}</span>'
            '</label>',
          ),
        ),
        reason: path,
      );
    }
    expect(
      strings['en']!['pause_label'],
      isNot(strings['pt-BR']!['pause_label']),
    );
  });

  test('404: imagens sem alt só na fileira decorativa ou ao lado do nome', () {
    final html = pages(_realRepo)['404.html']!;
    final still = RegExp(
      r'<div class="pages pages-still" aria-hidden="true">[\s\S]*?</div>',
    ).firstMatch(html)![0]!;
    final rest = html.replaceFirst(still, '');
    for (final m in RegExp(r'<img\b[^>]*>\n?(.*)').allMatches(rest)) {
      if (!m[0]!.contains('alt=""')) continue;
      expect(m[1], contains('>Galley</span>'), reason: m[0]);
    }
  });

  test('marca leva à página da língua; código rolável focável', () {
    final out = pages(repo);
    expect(out['index.html'], contains('<a class="brand" href="/">'));
    expect(
      out['pt-BR/index.html'],
      contains('<a class="brand" href="/pt-BR/">'),
    );
    for (final html in [out['index.html']!, out['pt-BR/index.html']!]) {
      expect(
        html,
        contains(
          RegExp(r'<pre tabindex="0" role="region" aria-label="[^"]+">'),
        ),
      );
    }
  });

  test('blocos da landing usam o mesmo componente', () {
    final out = pages(_realRepo);
    for (final (path, label) in [
      ('index.html', 'Copy code'),
      ('pt-BR/index.html', 'Copiar código'),
    ]) {
      final html = out[path]!;
      final frame = RegExp(r'<figure class="code-frame">[\s\S]*?</figure>')
          .allMatches(html)
          .map((m) => m[0]!)
          .toList();
      expect(frame, hasLength(1), reason: path);
      expect(frame.single, contains('<span class="code-tab">Dart</span>'));
      expect(frame.single, contains('aria-label="$label"'), reason: path);
      // O <pre> rolável continua focável e rotulado dentro do quadro.
      expect(
        frame.single,
        contains(
          RegExp(r'<pre tabindex="0" role="region" aria-label="[^"]+">'),
        ),
        reason: path,
      );
      expect(frame.single, contains('id="CodeBlock-1"'), reason: path);
      // Os comandos de uma linha (instalação) ficam sem moldura.
      expect(html, contains('<code id="install-command">'), reason: path);
      expect(html, isNot(contains('code-scroll')), reason: path);
    }
  });

  group('ícones', () {
    /// O HTML de [path] sem o `<head>`.
    String body(String html) => html.substring(html.indexOf('<body'));

    /// Os trechos `<a …>…</a>` de [html] com `href` que contêm [needle].
    List<String> links(String html, String needle) => [
      for (final m in RegExp(r'<a\b[^>]*>[\s\S]*?</a>').allMatches(html))
        if (m[0]!.contains(needle)) m[0]!,
    ];

    bool hasIcon(String html, String name) => html.contains('icon-$name"');

    test('ícones nos lugares do adendo', () {
      final strings = readLandingStrings(_realRepo);
      final out = pages(_realRepo);
      for (final (path, lang) in [
        ('index.html', 'en'),
        ('pt-BR/index.html', 'pt-BR'),
      ]) {
        final s = strings[lang]!;
        final html = body(out[path]!);
        final header = RegExp(r'<header class="site-header">[\s\S]*?</header>')
            .firstMatch(html)![0]!;
        final footer = RegExp(r'<footer class="site-footer">[\s\S]*?</footer>')
            .firstMatch(html)![0]!;
        // Barra do topo: livro + texto, Dart, GitHub, idioma + sigla.
        final docs = links(header, 'href="/docs/$lang/"').single;
        expect(hasIcon(docs, 'book-open'), isTrue, reason: path);
        // Sem o texto (celular, zoom), o ícone continua com dica.
        expect(docs, contains('data-tip="${s['docs_label']}"'), reason: path);
        expect(docs, contains('>${s['docs_label']}</span>'), reason: path);
        expect(
          hasIcon(links(header, 'pub.dev/packages/galley').single, 'dart'),
          isTrue,
          reason: path,
        );
        expect(
          hasIcon(
            links(header, 'github.com/EduardoSA8006/galley').single,
            'github',
          ),
          isTrue,
          reason: path,
        );
        final switcher = links(header, 'hreflang=').single;
        expect(hasIcon(switcher, 'languages'), isTrue, reason: path);
        expect(switcher, contains('>${s['lang_short']}</span>'), reason: path);
        expect(
          switcher,
          contains('aria-label="${s['switch_label']} (${s['lang_short']})"'),
          reason: path,
        );
        // Copy da instalação e do início rápido: ícone de copiar e de certo.
        final copies = RegExp(
          r'<button\b[^>]*class="copy[^>]*>[\s\S]*?</button>',
        ).allMatches(html).map((m) => m[0]!).toList();
        // Instalação, comando do início rápido e a moldura do código.
        expect(copies, hasLength(3), reason: path);
        for (final copy in copies) {
          expect(hasIcon(copy, 'copy'), isTrue, reason: path);
          expect(hasIcon(copy, 'check'), isTrue, reason: path);
        }
        // Pausar: pausar e tocar.
        expect(hasIcon(html, 'pause'), isTrue, reason: path);
        expect(hasIcon(html, 'play'), isTrue, reason: path);
        // Rodapé: pub.dev, GitHub e licença, ícone pequeno + texto.
        expect(
          hasIcon(links(footer, 'pub.dev/packages/galley').single, 'dart'),
          isTrue,
          reason: path,
        );
        expect(
          hasIcon(links(footer, 'EduardoSA8006/galley">').single, 'github'),
          isTrue,
          reason: path,
        );
        final license = links(footer, '/blob/main/LICENSE').single;
        expect(hasIcon(license, 'scale'), isTrue, reason: path);
        expect(license, contains('${s['license_label']}'), reason: path);
        final notice = links(footer, '/blob/main/NOTICE').single;
        expect(hasIcon(notice, 'file-text'), isTrue, reason: path);
        expect(notice, isNot(contains('icon-external-link')), reason: path);
        // O ícone vem antes do texto.
        expect(
          license.indexOf('<svg'),
          lessThan(license.indexOf('${s['license_label']}')),
          reason: path,
        );
        // O tema (sol e lua) é da tarefa seguinte; aqui nenhum ícone vazio.
        expect(html, isNot(contains('{{icon_')), reason: path);
      }
    });

    test('nome acessível preservado em controle só com ícone', () {
      final strings = readLandingStrings(_realRepo);
      final out = pages(_realRepo);
      for (final (path, lang) in [
        ('index.html', 'en'),
        ('pt-BR/index.html', 'pt-BR'),
        ('404.html', 'en'),
      ]) {
        final html = body(out[path]!);
        final known = {
          'pub.dev',
          'GitHub',
          strings[lang]!['copy_label'],
          strings[lang]!['code_copy_label'],
          strings[lang]!['theme_label'],
        };
        final controls = RegExp(r'<(a|button)\b([^>]*)>([\s\S]*?)</\1>')
            .allMatches(html);
        var iconOnly = 0;
        for (final m in controls) {
          final text = m[3]!
              .replaceAll(RegExp(r'<svg\b[\s\S]*?</svg>'), '')
              .replaceAll(RegExp('<[^>]*>'), '')
              .trim();
          if (text.isNotEmpty) continue;
          if (m[3]!.contains('<img')) continue;
          iconOnly++;
          final label = RegExp(r'aria-label="([^"]+)"').firstMatch(m[2]!)?[1];
          final tip = RegExp(r'data-tip="([^"]+)"').firstMatch(m[2]!)?[1];
          expect(label, isNotNull, reason: '$path: ${m[0]}');
          expect(known, contains(label), reason: '$path: ${m[0]}');
          expect(tip, label, reason: '$path: ${m[0]}');
        }
        if (path != '404.html') expect(iconOnly, 6, reason: path);
      }
    });

    test('o botão de tema está no cabeçalho de landing e 404', () {
      final out = pages(_realRepo);
      for (final (path, label) in [
        ('index.html', 'Dark theme'),
        ('pt-BR/index.html', 'Tema escuro'),
        ('404.html', 'Dark theme'),
      ]) {
        final header = RegExp(r'<header class="site-header">[\s\S]*?</header>')
            .firstMatch(body(out[path]!))![0]!;
        expect(
          'class="theme-toggle'.allMatches(header),
          hasLength(1),
          reason: path,
        );
        final button = RegExp(
          r'<button\b[^>]*theme-toggle[^>]*>[\s\S]*?</button>',
        ).firstMatch(header)![0]!;
        expect(button, contains('type="button"'), reason: path);
        expect(button, contains('aria-pressed="false"'), reason: path);
        expect(button, matches(RegExp(r'<button\b[^>]*\shidden[\s>]')));
        expect(button, contains('aria-label="$label"'), reason: path);
        expect(button, contains('data-tip="$label"'), reason: path);
        expect(button, contains('icon-btn'), reason: path);
        expect(hasIcon(button, 'moon'), isTrue, reason: path);
        expect(hasIcon(button, 'sun'), isTrue, reason: path);
        expect(
          out[path],
          contains('<script src="/landing-assets/copy.js" defer></script>'),
          reason: path,
        );
      }
    });

    test('strings: theme_label nas duas línguas', () {
      final strings = readLandingStrings(_realRepo);
      expect(strings['en']!['theme_label'], 'Dark theme');
      expect(strings['pt-BR']!['theme_label'], 'Tema escuro');
    });

    test('strings: dica do tema e da pausa descrevem a ação do clique', () {
      final strings = readLandingStrings(_realRepo);
      expect(strings['en']!['theme_light_label'], 'Light theme');
      expect(strings['pt-BR']!['theme_light_label'], 'Tema claro');
      expect(strings['en']!['play_label'], 'Play pages');
      expect(strings['pt-BR']!['play_label'], 'Tocar páginas');
    });

    test(
      'botão de tema: aria-label fixo, dica inicial e a do estado escuro',
      () {
        final strings = readLandingStrings(_realRepo);
        final out = pages(_realRepo);
        for (final (path, lang) in [
          ('index.html', 'en'),
          ('pt-BR/index.html', 'pt-BR'),
          ('404.html', 'en'),
        ]) {
          final button = RegExp(
            r'<button type="button" class="theme-toggle[^>]*>',
          ).firstMatch(out[path]!)![0]!;
          final s = strings[lang]!;
          expect(
            button,
            contains('aria-label="${s['theme_label']}"'),
            reason: path,
          );
          expect(
            button,
            contains('data-tip="${s['theme_label']}"'),
            reason: path,
          );
          expect(
            button,
            contains('data-tip-pressed="${s['theme_light_label']}"'),
            reason: path,
          );
        }
      },
    );

    test(
      'copy.js troca a dica do tema ao alternar',
      () {
        final js = File(
          '${_realRepo.path}/tool/site/landing/landing-assets/copy.js',
        ).readAsStringSync();
        const harness = r'''
const handlers = {};
const attrs = {};
const button = {
  hidden: true,
  dataset: { tip: 'Dark theme', tipPressed: 'Light theme' },
  setAttribute: (k, v) => { attrs[k] = v; },
  addEventListener: (t, f) => { handlers[t] = f; },
};
const html = { classList: { add() {}, remove() {} }, dataset: {} };
global.document = {
  documentElement: html,
  addEventListener() {},
  querySelector: (q) => (q === '.theme-toggle' ? button : null),
  activeElement: null,
  body: { dataset: {}, classList: { contains: () => false } },
  querySelectorAll: () => [],
};
global.window = { addEventListener() {} };
global.localStorage = { setItem() {} };
Object.defineProperty(globalThis, 'navigator', { configurable: true, writable: true, value: {} });
(0, eval)(process.argv[1]);
const seen = [[attrs['aria-pressed'], button.dataset.tip]];
handlers.click();
seen.push([attrs['aria-pressed'], button.dataset.tip]);
handlers.click();
seen.push([attrs['aria-pressed'], button.dataset.tip]);
console.log(JSON.stringify(seen));
''';
        final result = Process.runSync('node', ['-e', harness, js]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          (result.stdout as String).trim(),
          '[["false","Dark theme"],["true","Light theme"],["false","Dark theme"]]',
        );
      },
      skip: Process.runSync('node', ['--version']).exitCode == 0
          ? false
          : 'sem node',
    );

    test('dica da pausa troca por CSS quando a caixa está marcada', () {
      final css = File(
        '${_realRepo.path}/tool/site/landing/landing-assets/site.css',
      ).readAsStringSync();
      expect(
        css,
        matches(
          RegExp(
            r'\.pages-pause:checked ~ \.pages-toggle\[data-tip-checked\]::after'
            r'\s*\{[^}]*content:\s*attr\(data-tip-checked\)',
          ),
        ),
      );
    });

    test('estilo do botão de tema', () {
      final css = File(
        '${_realRepo.path}/tool/site/landing/landing-assets/site.css',
      ).readAsStringSync();
      expect(css, contains('.theme-toggle:focus-visible'));
      expect(css, contains('.theme-toggle[hidden]'));
      expect(css, contains('[data-theme="dark"] .theme-toggle .icon-moon'));
    });

    test(
      'copy.js: o botão de tema aparece, alterna, grava e tolera storage que lança',
      () {
        final js = File(
          '${_realRepo.path}/tool/site/landing/landing-assets/copy.js',
        ).readAsStringSync();
        expect(js, contains('galley-theme'));
        const harness = r'''
function run(throwing) {
  const handlers = {};
  const stored = {};
  const attrs = {};
  const toggle = {
    hidden: true,
    dataset: { tip: 'Dark theme', tipPressed: 'Light theme' },
    setAttribute: (k, v) => { attrs[k] = v; },
    addEventListener: (t, f) => { handlers[t] = f; },
  };
  const root = { dataset: {}, classList: { add() {}, remove() {} } };
  global.localStorage = {
    setItem: (k, v) => {
      if (throwing) throw new Error('SecurityError');
      stored[k] = v;
    },
  };
  global.document = {
    documentElement: root,
    addEventListener() {},
    querySelector: (q) => (q === '.theme-toggle' ? toggle : null),
    activeElement: null,
    body: { dataset: {}, classList: { contains: () => false } },
    getElementById: () => null,
    querySelectorAll: () => [],
  };
  global.window = { addEventListener() {} };
  global.navigator = {};
  (0, eval)(process.argv[1]);
  const out = [toggle.hidden, attrs['aria-pressed']];
  handlers.click();
  out.push(root.dataset.theme, attrs['aria-pressed'], stored['galley-theme']);
  handlers.click();
  out.push(root.dataset.theme, attrs['aria-pressed'], stored['galley-theme']);
  return out;
}
console.log(JSON.stringify([run(false), run(true)]));
''';
        final result = Process.runSync('node', ['-e', harness, js]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          (result.stdout as String).trim(),
          '[[false,"false","dark","true","dark",null,"false","light"],'
          '[false,"false","dark","true",null,null,"false",null]]',
        );
      },
      skip: _hasNode() || Platform.environment.containsKey('CI')
          ? false
          : 'sem node',
    );

    test(
      'copy.js: com o escuro já aplicado pelo <head>, o botão aparece '
      'pressionado e o clique volta ao claro',
      () {
        final js = File(
          '${_realRepo.path}/tool/site/landing/landing-assets/copy.js',
        ).readAsStringSync();
        const harness = r'''
const handlers = {};
const stored = {};
const attrs = {};
const toggle = {
  hidden: true,
  dataset: { tip: 'Dark theme', tipPressed: 'Light theme' },
  setAttribute: (k, v) => { attrs[k] = v; },
  addEventListener: (t, f) => { handlers[t] = f; },
};
// O script do <head> já leu "dark" do storage e marcou o <html>.
const root = { dataset: { theme: 'dark' }, classList: { add() {}, remove() {} } };
global.localStorage = { setItem: (k, v) => { stored[k] = v; } };
global.document = {
  documentElement: root,
  addEventListener() {},
  querySelector: (q) => (q === '.theme-toggle' ? toggle : null),
  activeElement: null,
  body: { dataset: {}, classList: { contains: () => false } },
  getElementById: () => null,
  querySelectorAll: () => [],
};
global.window = { addEventListener() {} };
global.navigator = {};
(0, eval)(process.argv[1]);
const out = [toggle.hidden, attrs['aria-pressed'], root.dataset.theme];
handlers.click();
out.push(root.dataset.theme, attrs['aria-pressed'], stored['galley-theme']);
console.log(JSON.stringify(out));
''';
        final result = Process.runSync('node', ['-e', harness, js]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          (result.stdout as String).trim(),
          '[false,"true","dark",null,"false","light"]',
        );
      },
      skip: _hasNode() || Platform.environment.containsKey('CI')
          ? false
          : 'sem node',
    );

    test('alvo de toque do controle só com ícone', () {
      final css = File(
        '${_realRepo.path}/tool/site/landing/landing-assets/site.css',
      ).readAsStringSync();
      final rule = RegExp(r'\.icon-btn\s*\{([^}]*)\}').firstMatch(css);
      expect(rule, isNotNull);
      for (final prop in ['min-width', 'min-height']) {
        final value = RegExp('$prop:\\s*([\\d.]+)rem').firstMatch(rule![1]!);
        expect(value, isNotNull, reason: prop);
        expect(double.parse(value![1]!), greaterThanOrEqualTo(1.5));
      }
      // A dica do Documentation só existe onde o texto some (celular).
      expect(css, contains('.nav-docs[data-tip]::after'));
      // No bloco do celular a dica é ancorada no link, alinhada à esquerda
      // (sem isso cai fora da tela).
      final mobile = RegExp(r'@media \(max-width: 47\.5rem\) \{([\s\S]*?)\n\}')
          .firstMatch(css)![1]!;
      expect(
        mobile,
        matches(RegExp(r'\.nav-docs\s*\{[^}]*position:\s*relative')),
      );
      expect(
        mobile,
        matches(
          RegExp(
            r'\.nav-docs\[data-tip\]::after\s*\{[^}]*left:\s*0;'
            r'[^}]*transform:\s*none',
          ),
        ),
      );
      expect(css, contains('[data-tip]'));
      expect(css, contains('attr(data-tip)'));
      expect(css, contains(':focus-visible'));
    });

    test('o copy.js não apaga o ícone e a dica fecha com Esc', () {
      final js = File(
        '${_realRepo.path}/tool/site/landing/landing-assets/copy.js',
      ).readAsStringSync();
      expect(js, isNot(contains('button.textContent')));
      expect(js, contains('dataset.copied'));
      expect(js, contains("'Escape'"));
    });

    test(
      'Esc: a dica só volta quando o controle muda, não ao mexer dentro dele',
      () {
        final js = File(
          '${_realRepo.path}/tool/site/landing/landing-assets/copy.js',
        ).readAsStringSync();
        const harness = r'''
const handlers = {};
const classes = new Set();
const control = { id: 'control', closest() { return control; } };
const inner = { id: 'svg', closest() { return control; } };
const other = { id: 'other', closest() { return null; } };
global.document = {
  documentElement: { classList: {
    add: (c) => classes.add(c), remove: (c) => classes.delete(c) } },
  addEventListener: (t, f) => { handlers[t] = f; },
  querySelector: (q) => (q === '.theme-toggle' ? null : control),
  activeElement: other,
  body: { dataset: {}, classList: { contains: () => false } },
  getElementById: () => null,
  querySelectorAll: () => [],
};
global.window = { addEventListener() {} };
global.navigator = {};
eval(process.argv[1]);
const out = [];
handlers.keydown({ key: 'Escape' });
out.push(classes.has('tips-off'));
handlers.pointerover({ target: inner });
out.push(classes.has('tips-off'));
handlers.pointerover({ target: other });
out.push(classes.has('tips-off'));
console.log(JSON.stringify(out));
''';
        final result = Process.runSync('node', ['-e', harness, js]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect((result.stdout as String).trim(), '[true,true,false]');
      },
      // Sem node, local: pula. No CI (CI definida) roda e falha, não pula.
      skip: _hasNode() || Platform.environment.containsKey('CI')
          ? false
          : 'sem node',
    );
  });

  group('fillTemplate', () {
    test('preenche numa passada só', () {
      expect(
        fillTemplate('{{a}}-{{b}}', {'a': '{{b}}', 'b': 'x'}, name: 'm.html'),
        '{{b}}-x',
      );
    });

    test('marcador sem valor nomeia o molde', () {
      expect(
        () => fillTemplate('{{a}}', {}, name: 'molde.html'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'molde.html: marcador sem valor: {{a}}',
          ),
        ),
      );
    });
  });

  test('docs inalteradas: a página de guia sai do template.html', () async {
    final out = Directory('${tmp.path}/out');
    await buildSite(repoRoot: repo, out: out, commit: 'abc');
    final template = File('${repo.path}/tool/site/template.html')
        .readAsStringSync();
    final page = renderGuide(
      File('${repo.path}/doc/en/getting-started.md').readAsStringSync(),
      lang: 'en',
      fromFile: 'getting-started.md',
      commit: 'abc',
    );
    // Cabeçalho e rodapé comuns à landing; a troca de língua leva ao mesmo
    // guia em português.
    final values = {
      ...siteValues(readLandingStrings(repo), 'en', readPackageVersion(repo)),
      'switch_href': '/docs/pt-BR/getting-started/',
    };
    expect(
      File('${out.path}/docs/en/getting-started/index.html').readAsStringSync(),
      fillTemplate(template, {
        ...values,
        ...fillSiteChrome(readSiteChrome(repo), values),
        'title': const HtmlEscape().convert(page.title!),
        // Cada bloco na moldura de IDE, na língua do guia.
        'content': frameCodeBlocks(
          page.html,
          codeFrameChrome({...values, ...readSiteChrome(repo).icons}),
        ),
      }, name: 'template.html'),
    );
  });
}
