import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:docs_check/docs_check.dart' show docLanguages, markdownPathsIn;
import 'package:site/site.dart';
import 'package:site/src/landing.dart' show renderLanding;
import 'package:test/test.dart';

import 'support/fixture_repo.dart';

/// O repositório real (os testes rodam em `tool/site`).
final Directory _realRepo = Directory('../..');

/// Se o `node` roda (`node --version`).
bool _hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

/// Pula o teste com Node real se faltar `node` ou o `npm ci`, só fora do CI
/// (com `CI` definida roda e falha).
final Object _nodeSkip =
    (_hasNode() &&
            Directory('${_realRepo.path}/tool/site/highlight/node_modules')
                .existsSync()) ||
        Platform.environment.containsKey('CI')
    ? false
    : 'sem node ou sem npm ci em tool/site/highlight';

/// Luminância relativa (WCAG 2) de `#rrggbb`.
double _luminance(String hex) {
  double channel(int i) {
    final c = int.parse(hex.substring(1 + 2 * i, 3 + 2 * i), radix: 16) / 255;
    return c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(0) + 0.7152 * channel(1) + 0.0722 * channel(2);
}

/// Razão de contraste WCAG entre duas cores `#rrggbb`.
double _contrast(String a, String b) {
  final (x, y) = (_luminance(a), _luminance(b));
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// Realçador falso: cada bloco vira um `<span class="tok">` com o código
/// escapado; [calls] guarda os lotes recebidos.
Highlighter _fake(List<List<CodeBlock>> calls) => (blocks) async {
  calls.add(blocks);
  return [
    for (final b in blocks)
      '<span class="tok">${const HtmlEscape(HtmlEscapeMode.element).convert(b.code)}</span>',
  ];
};

const String _threeBlocks = '''
<h2>Exemplo</h2>
<pre><code class="language-dart">final a = 1;
</code></pre>
<pre data-metadata="title=&quot;pubspec.yaml&quot;"><code class="language-yaml">name: x
</code></pre>
<pre><code>texto puro
</code></pre>
''';

void main() {
  group('highlightHtml', () {
    test('troca cada bloco e chama o realçador uma vez só', () async {
      final calls = <List<CodeBlock>>[];
      final html = await highlightHtml(_threeBlocks, _fake(calls));
      expect(calls, hasLength(1));
      // O bloco sem linguagem não vai ao realçador (F17).
      expect([for (final b in calls.single) b.lang], ['dart', 'yaml']);
      expect(calls.single[0].code, 'final a = 1;\n');
      expect(calls.single[0].title, isNull);
      expect(calls.single[1].title, 'pubspec.yaml');
      expect(
        html,
        contains(
          '<pre class="shiki"><code class="language-dart">'
          '<span class="tok">final a = 1;\n</span></code></pre>',
        ),
      );
      expect(
        html,
        contains('<code class="language-yaml"><span class="tok">name: x\n'),
      );
      // O título da cerca continua no <pre> (a moldura da Task 5 o lê).
      expect(
        html,
        contains(
          '<pre class="shiki" data-metadata="title=&quot;pubspec.yaml&quot;">',
        ),
      );
      // Texto puro: sem cor, igual ao que entrou.
      expect(html, contains('<pre><code>texto puro\n</code></pre>'));
      expect('class="tok"'.allMatches(html), hasLength(2));
      expect(html, contains('<h2>Exemplo</h2>'));
    });

    test('text, txt e plaintext não vão ao realçador', () async {
      final calls = <List<CodeBlock>>[];
      const html =
          '<pre><code class="language-text">a</code></pre>'
          '<pre><code class="language-txt">b</code></pre>'
          '<pre><code class="language-plaintext">c</code></pre>';
      expect(await highlightHtml(html, _fake(calls)), html);
      expect(calls, isEmpty);
    });

    test('código com < & e aspas chega escapado', () async {
      final calls = <List<CodeBlock>>[];
      const html =
          '<pre><code class="language-dart">a&lt;b &amp;&amp; &quot;c&quot; '
          '&#39;d&#39;\n</code></pre>';
      final out = await highlightHtml(html, _fake(calls));
      expect(calls.single.single.code, 'a<b && "c" \'d\'\n');
      expect(out, isNot(contains('<b')));
      expect(out, contains('a&lt;b &amp;&amp; "c" \'d\''));
    });

    test('atributos do <pre> da landing ficam (foco e região)', () async {
      const html =
          '<pre tabindex="0" role="region" aria-label="Código">'
          '<code class="language-dart">x</code></pre>';
      final out = await highlightHtml(html, _fake([]));
      expect(
        out,
        '<pre class="shiki" tabindex="0" role="region" aria-label="Código">'
        '<code class="language-dart"><span class="tok">x</span></code></pre>',
      );
    });

    test('erro do realçador derruba o build', () async {
      Future<List<String>> throwing(List<CodeBlock> _) async =>
          throw StateError('falhou');
      await expectLater(
        highlightHtml(_threeBlocks, throwing),
        throwsA(isA<StateError>()),
      );
      // Resposta com outro tamanho também.
      Future<List<String>> short(List<CodeBlock> _) async => ['só um'];
      await expectLater(
        highlightHtml(_threeBlocks, short),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('nodeHighlighter', () {
    test('node ausente: StateError citando npm ci', () async {
      final h = nodeHighlighter(
        _realRepo.path,
        nodeExecutable: '/caminho/que/nao/existe/node',
      );
      await expectLater(
        h(const [CodeBlock(lang: 'dart', code: 'x')]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('node'), contains('npm ci')),
          ),
        ),
      );
    });

    test('script que sai sem ler o stdin: StateError com a dica, não '
        'Broken pipe', () async {
      // `false` ignora os argumentos e sai com 1 sem ler a entrada; o lote
      // passa do buffer do pipe.
      final h = nodeHighlighter(_realRepo.path, nodeExecutable: 'false');
      await expectLater(
        h([CodeBlock(lang: 'dart', code: 'x' * (8 << 20))]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('npm ci'),
          ),
        ),
      );
    });

    test('processo que não termina: StateError por tempo esgotado', () async {
      final tmp = Directory.systemTemp.createTempSync('site_hl_timeout_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final slow = File('${tmp.path}/slow.sh')
        ..writeAsStringSync('#!/bin/sh\nexec sleep 30\n');
      Process.runSync('chmod', ['+x', slow.path]);
      final h = nodeHighlighter(
        _realRepo.path,
        nodeExecutable: slow.path,
        timeout: const Duration(milliseconds: 500),
      );
      final watch = Stopwatch()..start();
      await expectLater(
        h(const [CodeBlock(lang: 'dart', code: 'x')]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('tempo'),
          ),
        ),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('lote vazio não chama o node', () async {
      final h = nodeHighlighter(
        _realRepo.path,
        nodeExecutable: '/caminho/que/nao/existe/node',
      );
      expect(await h(const []), isEmpty);
    });

    test('integração: Shiki real colore dart com as duas cores e falha em '
        'linguagem desconhecida', () async {
      final h = nodeHighlighter(_realRepo.path);
      final out = await h(const [
        CodeBlock(lang: 'dart', code: 'final a = 1 < 2 && "x" == \'y\';\n'),
        CodeBlock(lang: 'sh', code: 'flutter pub add galley'),
      ]);
      expect(out, hasLength(2));
      expect(out[0], contains('<span'));
      expect(out[0], contains('--shiki-light:'));
      expect(out[0], contains('--shiki-dark:'));
      expect(out[0], isNot(contains('<pre')));
      expect(out[0], isNot(contains('< 2')));
      expect(out[0], endsWith('\n'));
      expect(out[1], isNot(endsWith('\n')));
      // Texto visível idêntico ao código.
      expect(
        decodeEntities(out[0].replaceAll(RegExp('<[^>]*>'), '')),
        'final a = 1 < 2 && "x" == \'y\';\n',
      );
      await expectLater(
        h(const [CodeBlock(lang: 'linguagem-inventada', code: 'x')]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('linguagem-inventada'),
          ),
        ),
      );
    }, skip: _nodeSkip);

    test(
      'integração: contraste AA de todo token dos guias e da landing',
      () async {
        // Todos os blocos reais: guias en/pt-BR e as páginas da landing.
        final blocks = <CodeBlock>[
          for (final lang in docLanguages)
            for (final file in markdownPathsIn(
              Directory('${_realRepo.path}/doc/$lang'),
            ))
              ...extractBlocks(
                renderGuide(
                  File('${_realRepo.path}/doc/$lang/$file').readAsStringSync(),
                  lang: lang,
                  fromFile: file,
                  commit: 'abc',
                ).html,
              ),
          for (final page in renderLanding(_realRepo))
            ...extractBlocks(page.html),
        ];
        expect(blocks.length, greaterThan(50));
        final html = (await nodeHighlighter(_realRepo.path)(blocks)).join();
        // Fundos do código (site.css: --code-bg) e da seleção, por tema.
        const backgrounds = {
          'light': ['#f3f8fc', '#cdeefe'],
          'dark': ['#12243a'],
        };
        final problems = <String>[];
        for (final MapEntry(key: theme, value: bgs) in backgrounds.entries) {
          final colors = {
            for (final m in RegExp(
              '--shiki-$theme:(#[0-9A-Fa-f]{6})\\b',
            ).allMatches(html))
              m[1]!.toLowerCase(),
          };
          expect(colors, isNotEmpty, reason: theme);
          for (final color in colors) {
            for (final bg in bgs) {
              final ratio = _contrast(color, bg);
              if (ratio < 4.5) {
                problems.add(
                  '$theme $color sobre $bg: ${ratio.toStringAsFixed(2)}',
                );
              }
            }
          }
        }
        expect(problems, isEmpty);
      },
      skip: _nodeSkip,
    );
  });

  group('build', () {
    late Directory tmp;
    late Directory repo;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('site_highlight_');
      repo = createFixtureRepo(tmp);
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('uma chamada só por build, com guias e landing', () async {
      final calls = <List<CodeBlock>>[];
      final out = Directory('${tmp.path}/out');
      await buildSite(
        repoRoot: repo,
        out: out,
        commit: 'abc',
        highlighter: _fake(calls),
      );
      expect(calls, hasLength(1));
      // Guia en com um bloco dart + quick start da landing en e pt-BR.
      expect(calls.single, hasLength(3));
      final guide = File('${out.path}/docs/en/getting-started/index.html')
          .readAsStringSync();
      expect(
        guide,
        contains(
          '<pre class="shiki"><code class="language-dart"><span class="tok">'
          'final a = 1 &lt; 2 &amp;&amp; 3 &gt; 2;',
        ),
      );
      for (final path in ['index.html', 'pt-BR/index.html']) {
        final html = File('${out.path}/$path').readAsStringSync();
        expect(
          html,
          contains('<pre class="shiki" tabindex="0" role="region" aria-label='),
          reason: path,
        );
        expect(html, contains('<span class="tok">'), reason: path);
      }
    });

    test('erro no realçador: nada é escrito', () async {
      final out = Directory('${tmp.path}/out');
      await expectLater(
        buildSite(
          repoRoot: repo,
          out: out,
          commit: 'abc',
          highlighter: (_) async => throw StateError('shiki caiu'),
        ),
        throwsA(isA<StateError>()),
      );
      expect(out.existsSync(), isFalse);
    });

    test('CLI: erro do realçador vira saída 1 com a mensagem', () async {
      final err = StringBuffer();
      final code = await runSite(
        ['--commit', 'abc', '--out', '${tmp.path}/out', '--repo', repo.path],
        out: StringBuffer(),
        err: err,
        highlighter: (_) async => throw StateError('shiki caiu'),
      );
      expect(code, 1);
      expect('$err', contains('shiki caiu'));
    });
  });

  group('CSS', () {
    final css = File(
      '${_realRepo.path}/tool/site/landing/landing-assets/site.css',
    ).readAsStringSync();

    test('tema duplo por data-theme', () {
      expect(
        css,
        matches(RegExp(r'\.shiki span\s*\{[^}]*color:\s*var\(--shiki-light\)')),
      );
      expect(
        css,
        matches(
          RegExp(
            r'\[data-theme="dark"\] \.shiki span\s*\{[^}]*'
            r'color:\s*var\(--shiki-dark\)',
          ),
        ),
      );
      expect(css, contains('--shiki-light-font-style'));
      expect(css, contains('--shiki-dark-font-style'));
      expect(css, isNot(contains('prefers-color-scheme')));
    });

    test('fundo do código acompanha o tema (claro no claro)', () {
      final light = RegExp(r':root \{([^}]*)\}').firstMatch(css)![1]!;
      final dark = RegExp(r':root\[data-theme="dark"\] \{([^}]*)\}')
          .firstMatch(css)![1]!;
      expect(light, contains('--code-bg: var(--bg-soft)'));
      expect(dark, contains('--code-bg: var(--command)'));
      for (final sheet in ['docs.css', 'landing.css']) {
        final text = File(
          '${_realRepo.path}/tool/site/landing/landing-assets/$sheet',
        ).readAsStringSync();
        expect(
          text,
          contains('background-color: var(--code-bg)'),
          reason: sheet,
        );
        expect(text, isNot(contains('color: #e8f0f7')), reason: sheet);
      }
    });
  });
}
