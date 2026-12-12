import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:docs_check/docs_check.dart' show docLanguages, markdownPathsIn;
import 'package:site/site.dart';
import 'package:site/src/icons.dart' show iconValues;
import 'package:site/src/landing.dart'
    show codeFrameChrome, readLandingStrings, renderLanding, siteValues;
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
          '<pre class="shiki"><code class="language-dart" id="CodeBlock-1">'
          '<span class="tok">final a = 1 &lt; 2 &amp;&amp; 3 &gt; 2;',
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
      // Um estilo só para o bloco (a moldura), comum a guias e landing.
      expect(css, contains('background-color: var(--code-bg)'));
      for (final sheet in ['docs.css', 'landing.css']) {
        final text = File(
          '${_realRepo.path}/tool/site/landing/landing-assets/$sheet',
        ).readAsStringSync();
        expect(text, isNot(contains('color: #e8f0f7')), reason: sheet);
      }
    });
  });

  group('moldura de IDE', () {
    final strings = readLandingStrings(_realRepo);
    final icons = iconValues(_realRepo);
    CodeFrameChrome chromeOf(String lang) =>
        codeFrameChrome({...siteValues(strings, lang, '0'), ...icons});

    /// O texto da aba de cada moldura de [html], em ordem.
    List<String> tabs(String html) => [
      for (final m in RegExp(
        r'<span class="code-tab">([^<]*)</span>',
      ).allMatches(html))
        m[1]!,
    ];

    String guide(String markdown) =>
        renderGuide(markdown, lang: 'en', fromFile: 'a.md', commit: 'abc').html;

    test('aba mostra title da cerca, senão a linguagem', () {
      const markdown = '''
```dart title="main.dart"
void main() {}
```

```yaml
name: x
```

```sh
flutter pub add galley
```

```json
{}
```

```
texto puro
```
''';
      expect(tabs(frameCodeBlocks(guide(markdown), chromeOf('en'))), [
        'main.dart',
        'YAML',
        'Shell',
        'JSON',
        'Text',
      ]);
      expect(
        tabs(frameCodeBlocks(guide(markdown), chromeOf('pt-BR'))).last,
        'Texto',
      );
      expect(languageName('zsh', textLabel: 'Text'), 'Shell');
      expect(languageName('shell', textLabel: 'Text'), 'Shell');
      expect(languageName('dart', textLabel: 'Text'), 'Dart');
      expect(languageName('txt', textLabel: 'Texto'), 'Texto');
      expect(languageName('kotlin', textLabel: 'Text'), 'Kotlin');
      expect(languageName('inventada', textLabel: 'Text'), 'Inventada');
    });

    test('nomes de exibição das linguagens comuns do Shiki', () {
      const names = {
        'toml': 'TOML',
        'sql': 'SQL',
        'php': 'PHP',
        'jsx': 'JSX',
        'tsx': 'TSX',
        'rust': 'Rust',
        'rs': 'Rust',
        'kotlin': 'Kotlin',
        'kt': 'Kotlin',
        'swift': 'Swift',
        'java': 'Java',
        'c': 'C',
        'cpp': 'C++',
        'csharp': 'C#',
        'cs': 'C#',
        'go': 'Go',
        'python': 'Python',
        'py': 'Python',
        'ruby': 'Ruby',
        'rb': 'Ruby',
        'html': 'HTML',
        'css': 'CSS',
        'xml': 'XML',
        'bash': 'Bash',
        'powershell': 'PowerShell',
        'ps1': 'PowerShell',
        'markdown': 'Markdown',
        'md': 'Markdown',
        'gradle': 'Gradle',
        'groovy': 'Groovy',
      };
      for (final MapEntry(:key, :value) in names.entries) {
        expect(languageName(key, textLabel: 'Text'), value, reason: key);
      }
    });

    test('ícones uma vez por página: sprite e <use> em cada quadro', () {
      final html = frameCodeBlocks(
        guide('```dart\na\n```\n\n```dart\nb\n```\n\n```sh\nc\n```\n'),
        chromeOf('en'),
      );
      expect('class="code-frame"'.allMatches(html), hasLength(3));
      for (final name in ['copy', 'check']) {
        expect('<symbol id="i-$name"'.allMatches(html), hasLength(1));
        expect('<use href="#i-$name"/>'.allMatches(html), hasLength(3));
        // O desenho só no símbolo, não em cada botão.
        expect('class="icon icon-$name"'.allMatches(html), hasLength(3));
      }
      expect(
        '<path'.allMatches(html),
        hasLength(
          '<path'.allMatches(icons['icon_copy']! + icons['icon_check']!).length,
        ),
      );
      final sprite = RegExp(r'<svg class="icon-sprite"[^>]*>[\s\S]*?</svg>')
          .firstMatch(html)![0]!;
      expect(sprite, contains('aria-hidden="true"'));
      // Sem ocupar espaço: o atributo hidden não esconde <svg> no Chrome.
      expect(sprite, contains('width="0" height="0"'));
      expect(html.indexOf(sprite), lessThan(html.indexOf('code-frame')));
      for (final m in RegExp(
        r'<svg class="icon icon-[^>]*>',
      ).allMatches(html)) {
        expect(m[0], contains('aria-hidden="true"'));
        expect(m[0], contains('focusable="false"'));
        expect(m[0], contains('stroke="currentColor"'));
      }
      // Página sem bloco: sem sprite.
      expect(frameCodeBlocks('<p>x</p>', chromeOf('en')), '<p>x</p>');
    });

    test('o título malicioso é escapado', () {
      final html = frameCodeBlocks(
        guide('```dart title="<img src=x onerror=alert(1)>"\nx\n```\n'),
        chromeOf('en'),
      );
      expect(html, isNot(contains('<img')));
      expect(tabs(html).single, '&lt;img src=x onerror=alert(1)&gt;');
      // O metadado cru da cerca não vai para a página.
      expect(html, isNot(contains('data-metadata')));
    });

    test('quadro: aba, botão no canto e o <pre> com o id no <code>', () {
      final frame = codeFrame(
        lang: 'dart',
        highlighted:
            '<pre class="shiki"><code class="language-dart">x</code></pre>',
        id: 'CodeBlock-7',
        chrome: chromeOf('en'),
      );
      expect(
        frame,
        startsWith(
          '<figure class="code-frame"><div class="code-bar">'
          '<span class="code-tab">Dart</span>'
          '<button type="button" class="copy icon-btn" hidden '
          'data-copy-target="CodeBlock-7" data-copied-label="Copied" '
          'aria-label="Copy code" data-tip="Copy code">',
        ),
      );
      expect(frame, contains('<use href="#i-copy"/>'));
      expect(frame, contains('<use href="#i-check"/>'));
      expect(
        frame,
        endsWith(
          '</button><span class="copy-status visually-hidden" role="status" '
          'aria-live="polite"></span></div>'
          '<pre class="shiki"><code class="language-dart" id="CodeBlock-7">x'
          '</code></pre></figure>',
        ),
      );
    });

    test('ids em sequência por página, um quadro por bloco', () {
      final html = frameCodeBlocks(
        guide('```dart\na\n```\n\n```dart\nb\n```\n'),
        chromeOf('en'),
      );
      expect('class="code-frame"'.allMatches(html), hasLength(2));
      expect(html, contains('id="CodeBlock-1"'));
      expect(html, contains('id="CodeBlock-2"'));
      expect(html, contains('data-copy-target="CodeBlock-2"'));
    });
  });

  group('moldura no build', () {
    late Directory tmp;
    late Directory repo;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('site_frame_');
      repo = createFixtureRepo(tmp);
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test(
      'botão de copiar: oculto sem JS, com rótulo nas duas línguas',
      () async {
        final out = Directory('${tmp.path}/out');
        File('${repo.path}/doc/pt-BR/reading.md').writeAsStringSync(
          '[English](../en/reading.md)\n\n# Leitura\n\n'
          '```dart\nfinal b = 2;\n```\n',
        );
        await buildSite(
          repoRoot: repo,
          out: out,
          commit: 'abc',
          highlighter: _fake([]),
        );
        for (final (path, label, copied) in [
          ('docs/en/getting-started/index.html', 'Copy code', 'Copied'),
          ('docs/pt-BR/reading/index.html', 'Copiar código', 'Copiado'),
        ]) {
          final html = File('${out.path}/$path').readAsStringSync();
          final button = RegExp(r'<button\b[^>]*class="copy icon-btn"[^>]*>')
              .firstMatch(html)?[0];
          expect(button, isNotNull, reason: path);
          expect(button, matches(RegExp(r'\shidden[\s>]')), reason: path);
          expect(button, contains('aria-label="$label"'), reason: path);
          expect(button, contains('data-tip="$label"'), reason: path);
          expect(button, contains('data-copied-label="$copied"'), reason: path);
          expect(html, contains('aria-live="polite"'), reason: path);
          expect(html, contains('class="code-frame"'), reason: path);
          // Realce e moldura juntos: o <pre class="shiki"> dentro do quadro.
          expect(
            html,
            contains(
              '</div><pre class="shiki"><code class="language-dart" '
              'id="CodeBlock-1"><span class="tok">',
            ),
            reason: path,
          );
          // Um botão por bloco, já no HTML (sem o molde de ícones do JS).
          expect(html, isNot(contains('copy-icons')), reason: path);
          expect(html, isNot(contains('data-copy-label=')), reason: path);
        }
      },
    );

    test('sem realçador (testes) a moldura sai igual', () async {
      final out = Directory('${tmp.path}/out');
      await buildSite(repoRoot: repo, out: out, commit: 'abc');
      final html = File('${out.path}/docs/en/getting-started/index.html')
          .readAsStringSync();
      expect(html, contains('<span class="code-tab">Dart</span>'));
      for (final path in ['index.html', 'pt-BR/index.html']) {
        final landing = File('${out.path}/$path').readAsStringSync();
        expect('class="code-frame"'.allMatches(landing), hasLength(1));
      }
    });
  });

  test('um parser só de bloco de código para realce e moldura', () {
    for (final name in ['highlight.dart', 'code_frame.dart']) {
      final source = File('${_realRepo.path}/tool/site/lib/src/$name')
          .readAsStringSync();
      expect(source, isNot(contains('<pre((?:')), reason: name);
      expect(source, isNot(contains('data-metadata="')), reason: name);
      expect(source, isNot(contains('&quot;')), reason: name);
    }
  });

  group('copy.js', () {
    final js = File(
      '${_realRepo.path}/tool/site/landing/landing-assets/copy.js',
    ).readAsStringSync();

    test('um caminho só: o botão vem do HTML, sem .code-block', () {
      expect(js, isNot(contains('createElement')));
      expect(js, isNot(contains('copy-icons')));
      expect(js, isNot(contains('code-block')));
      expect(js, contains('navigator.clipboard'));
    });

    test(
      'copy.js copia só o código',
      () {
        const harness = r'''
function run(withClipboard) {
  const copied = [];
  const handlers = {};
  const status = { textContent: '' };
  const code = { textContent: '  final a = 1;\nprint(a);\n\n' };
  const bar = { querySelector: (q) => (q === '.copy-status' ? status : null) };
  const button = {
    hidden: true,
    dataset: { copyTarget: 'CodeBlock-1', copiedLabel: 'Copied', tip: 'Copy code' },
    parentElement: bar,
    addEventListener: (t, f) => { handlers[t] = f; },
  };
  global.document = {
    documentElement: { classList: { add() {}, remove() {} } },
    addEventListener() {},
    querySelector: () => null,
    activeElement: null,
    body: { dataset: { codeLabel: 'Code' }, classList: { contains: () => false } },
    getElementById: (id) => (id === 'CodeBlock-1' ? code : null),
    querySelectorAll: (q) => (q === 'button[data-copy-target]' ? [button] : []),
  };
  global.window = { addEventListener() {} };
  // O Node tem um navigator global só de leitura: troca pela definição.
  Object.defineProperty(globalThis, 'navigator', {
    configurable: true,
    writable: true,
    value: withClipboard
      ? { clipboard: { writeText: (t) => { copied.push(t); return { then: (f) => f() }; } } }
      : {},
  });
  global.setTimeout = () => 0;
  global.clearTimeout = () => {};
  (0, eval)(process.argv[1]);
  if (handlers.click) handlers.click();
  return [button.hidden, copied, button.dataset.copied || null, status.textContent];
}
console.log(JSON.stringify([run(true), run(false)]));
''';
        final result = Process.runSync('node', ['-e', harness, js]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect(
          (result.stdout as String).trim(),
          // Só uma quebra de linha final sai; a indentação da 1ª linha fica.
          r'[[false,["  final a = 1;\nprint(a);\n"],"true","Copied"],'
          '[true,[],null,""]]',
        );
      },
      skip: _hasNode() || Platform.environment.containsKey('CI')
          ? false
          : 'sem node',
    );
  });

  test(
    'integração: o copy.js copia do HTML real do Shiki o código exato',
    () async {
      const source =
          '  // indentado na 1ª linha\n'
          'final a = 1 < 2 && "x" == \'y\';\n'
          '\tprint(a);';
      final strings = readLandingStrings(_realRepo);
      final framed = frameCodeBlocks(
        '<pre><code class="language-dart">'
        '${const HtmlEscape(HtmlEscapeMode.element).convert('$source\n')}'
        '</code></pre>',
        codeFrameChrome({
          ...siteValues(strings, 'en', '0'),
          ...iconValues(_realRepo),
        }),
      );
      final html = await highlightHtml(framed, nodeHighlighter(_realRepo.path));
      final inner = RegExp(r'<code [^>]*id="CodeBlock-1">([\s\S]*?)</code>')
          .firstMatch(html)![1]!;
      expect(inner, contains('--shiki-light:'));
      final js = File(
        '${_realRepo.path}/tool/site/landing/landing-assets/copy.js',
      ).readAsStringSync();
      // textContent do <code>: o texto dos nós (tags fora, entidades
      // decodificadas), como o navegador o dá.
      const harness = r'''
const inner = process.argv[2];
const text = inner.replace(/<[^>]*>/g, '')
  .replace(/&#x([0-9a-f]+);/gi, (_, h) => String.fromCodePoint(parseInt(h, 16)))
  .replace(/&#([0-9]+);/g, (_, d) => String.fromCodePoint(+d))
  .replace(/&lt;/g, '<').replace(/&gt;/g, '>')
  .replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&amp;/g, '&');
const copied = [];
const handlers = {};
const button = {
  hidden: true,
  dataset: { copyTarget: 'CodeBlock-1', copiedLabel: 'Copied', tip: 'Copy code' },
  parentElement: { querySelector: () => null },
  addEventListener: (t, f) => { handlers[t] = f; },
};
global.document = {
  documentElement: { classList: { add() {}, remove() {} } },
  addEventListener() {},
  querySelector: () => null,
  activeElement: null,
  body: { dataset: {}, classList: { contains: () => false } },
  getElementById: (id) => (id === 'CodeBlock-1' ? { textContent: text } : null),
  querySelectorAll: (q) => (q === 'button[data-copy-target]' ? [button] : []),
};
global.window = { addEventListener() {} };
Object.defineProperty(globalThis, 'navigator', {
  configurable: true,
  value: { clipboard: { writeText: (t) => { copied.push(t); return { then: () => {} }; } } },
});
(0, eval)(process.argv[1]);
handlers.click();
process.stdout.write(JSON.stringify(copied));
''';
      final result = Process.runSync('node', ['-e', harness, js, inner]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(jsonDecode(result.stdout as String), [source]);
    },
    skip: _nodeSkip,
  );

  group('CSS da moldura', () {
    String sheet(String name) =>
        File('${_realRepo.path}/tool/site/landing/landing-assets/$name')
            .readAsStringSync();
    final site = sheet('site.css');

    /// As variáveis `--x: valor;` de um bloco de [css].
    Map<String, String> vars(String block) => {
      for (final m in RegExp(r'(--[\w-]+):\s*([^;]+);').allMatches(block))
        m[1]!: m[2]!.trim(),
    };

    /// Cor `#rrggbb` de [name] no tema, seguindo `var(--…)`.
    String resolve(String name, Map<String, String> theme) {
      var value = theme[name]!;
      while (value.startsWith('var(')) {
        value = theme[RegExp(r'var\((--[\w-]+)\)').firstMatch(value)![1]!]!;
      }
      if (value.length == 4) {
        value =
            '#${[for (final c in value.substring(1).split('')) '$c$c'].join()}';
      }
      return value.toLowerCase();
    }

    test('aba e ícone com contraste AA nos dois temas', () {
      final light = vars(RegExp(r':root \{([^}]*)\}').firstMatch(site)![1]!);
      final dark = {
        ...light,
        ...vars(
          RegExp(r':root\[data-theme="dark"\] \{([^}]*)\}')
              .firstMatch(site)![1]!,
        ),
      };
      for (final (theme, values) in [('light', light), ('dark', dark)]) {
        final bar = resolve('--code-bar', values);
        final tab = resolve('--code-tab', values);
        final tabInk = resolve('--code-tab-ink', values);
        final iconInk = resolve('--code-icon', values);
        final focus = resolve('--accent', values);
        expect(
          _contrast(tabInk, tab),
          greaterThanOrEqualTo(4.5),
          reason: theme,
        );
        expect(_contrast(iconInk, bar), greaterThanOrEqualTo(3), reason: theme);
        expect(_contrast(focus, bar), greaterThanOrEqualTo(3), reason: theme);
      }
    });

    test('barra destacada do fundo da página e da faixa do quick start', () {
      final light = vars(RegExp(r':root \{([^}]*)\}').firstMatch(site)![1]!);
      final dark = {
        ...light,
        ...vars(
          RegExp(r':root\[data-theme="dark"\] \{([^}]*)\}')
              .firstMatch(site)![1]!,
        ),
      };
      for (final (theme, values) in [('light', light), ('dark', dark)]) {
        final bar = resolve('--code-bar', values);
        for (final behind in ['--bg', '--bg-soft', '--code-tab']) {
          expect(
            _contrast(bar, resolve(behind, values)),
            greaterThan(1.1),
            reason: '$theme: barra sobre $behind',
          );
        }
      }
    });

    test(
      'barra, aba e botão; rolagem só no código; estilo antigo removido',
      () {
        expect(site, contains('.code-frame'));
        expect(site, matches(RegExp(r'\.code-bar\s*\{[^}]*display:\s*flex')));
        expect(
          site,
          matches(RegExp(r'\.code-frame pre\s*\{[^}]*overflow-x:\s*auto')),
        );
        expect(
          site,
          matches(
            RegExp(
              r'\.code-frame pre\s*\{[^}]*background-color:\s*var\(--code-bg\)',
            ),
          ),
        );
        expect(site, contains('.code-frame .copy:focus-visible'));
        expect(
          site,
          matches(
            RegExp(
              r'\.icon-sprite\s*\{[^}]*position:\s*absolute;[^}]*'
              r'width:\s*0;[^}]*height:\s*0',
            ),
          ),
        );
        // Dica alinhada à borda final do botão, sem o deslocamento central.
        expect(
          site,
          matches(
            RegExp(
              r'\.code-frame \.copy\[data-tip\]::after\s*\{[^}]*'
              r'inset-inline:\s*auto 0;[^}]*transform:\s*none',
            ),
          ),
        );
        // Lados lógicos (RTL).
        expect(site, contains('margin-inline-start: auto'));
        for (final name in ['site.css', 'docs.css', 'landing.css']) {
          final css = sheet(name);
          expect(css, isNot(contains('.code-block')), reason: name);
          expect(css, isNot(contains('.code-scroll')), reason: name);
        }
      },
    );
  });
}
