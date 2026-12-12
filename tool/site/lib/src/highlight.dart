// Realce de código na geração do site: os blocos `<pre><code>` dos guias e
// da landing vão ao Shiki (Node, `tool/site/highlight/highlight.mjs`) numa
// chamada só por build e voltam com spans coloridos pelas variáveis
// `--shiki-light`/`--shiki-dark`, que o `site.css` amarra ao `data-theme`.
// Nenhum JS de realce no navegador.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Bloco de código a realçar: linguagem da cerca, código cru (sem escape de
/// HTML) e o `title="…"` da cerca, se houver.
class CodeBlock {
  const CodeBlock({required this.lang, required this.code, this.title});

  final String lang;
  final String code;
  final String? title;
}

/// Realça os [CodeBlock]s numa chamada só e devolve, na mesma ordem, o HTML
/// do conteúdo de cada `<code>` (spans coloridos, texto escapado).
typedef Highlighter = Future<List<String>> Function(List<CodeBlock> blocks);

/// Linguagens de texto puro: não vão ao realçador (bloco sem cor). As demais
/// precisam de gramática no Shiki, senão o build falha.
const Set<String> plainLanguages = {'', 'text', 'txt', 'plaintext'};

/// O [Highlighter] real: `node tool/site/highlight/highlight.mjs` de
/// [repoRoot], com o lote em JSON no stdin e os HTMLs em JSON no stdout.
///
/// [StateError] (com o stderr e a dica do `npm ci`) se o [nodeExecutable]
/// não rodar, se o script sair com código != 0 ou se a resposta não tiver
/// um HTML por bloco, ou se não terminar em [timeout] (o processo é
/// encerrado). Lote vazio não chama o Node.
Highlighter nodeHighlighter(
  String repoRoot, {
  String nodeExecutable = 'node',
  Duration timeout = const Duration(seconds: 60),
}) {
  const dir = 'tool/site/highlight';
  const hint =
      'instale as dependências com '
      '`npm ci --ignore-scripts --prefix $dir` (Node e npm no PATH)';
  return (blocks) async {
    if (blocks.isEmpty) return const [];
    final script = File('$repoRoot/$dir/highlight.mjs').absolute.path;
    final Process process;
    try {
      process = await Process.start(nodeExecutable, [script]);
    } on ProcessException catch (e) {
      throw StateError(
        'realce de código: não deu para rodar "$nodeExecutable" '
        '(${e.message}); $hint',
      );
    }
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    // Se o processo sai sem ler a entrada (Node quebrado, script ausente),
    // a escrita falha com "Broken pipe": quem decide é o código de saída e o
    // stderr, sempre com a dica.
    IOException? writeError;
    Future<int> run() async {
      try {
        process.stdin.add(
          utf8.encode(
            jsonEncode([
              for (final b in blocks) {'lang': b.lang, 'code': b.code},
            ]),
          ),
        );
        await process.stdin.close();
      } on IOException catch (e) {
        writeError = e;
      }
      return process.exitCode;
    }

    final int code;
    try {
      code = await run().timeout(timeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
      throw StateError(
        'realce de código: $dir/highlight.mjs não terminou no tempo '
        '(${timeout.inSeconds} s) e foi encerrado; $hint',
      );
    }
    final (out, err) = (await stdout, await stderr);
    if (code != 0 || writeError != null) {
      final detail = [
        err.trim(),
        if (writeError != null) 'escrita no stdin: $writeError',
      ].where((t) => t.isNotEmpty).join('; ');
      throw StateError(
        'realce de código: $dir/highlight.mjs saiu com $code: '
        '$detail\n$hint',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(out);
    } on FormatException catch (e) {
      throw StateError('realce de código: resposta inválida: ${e.message}');
    }
    if (decoded is! List ||
        decoded.length != blocks.length ||
        decoded.any((h) => h is! String)) {
      throw StateError(
        'realce de código: esperados ${blocks.length} HTMLs, veio outra coisa',
      );
    }
    return decoded.cast<String>();
  };
}

/// `<pre …><code …>código</code></pre>` como o pacote `markdown` e a landing
/// o escrevem: grupos 1 = atributos do `<pre>`, 2 = do `<code>`, 3 = código.
final RegExp _block = RegExp(
  r'<pre((?:\s[^>]*)?)><code((?:\s[^>]*)?)>([\s\S]*?)</code></pre>',
);
final RegExp _languageClass = RegExp(r'\bclass="[^"]*\blanguage-([^\s"]+)');
final RegExp _metadata = RegExp(r'\sdata-metadata="([^"]*)"');
final RegExp _title = RegExp(r'\btitle="([^"]*)"');

/// Os blocos de [html] que vão ao realçador, em ordem (os de
/// [plainLanguages] ficam de fora).
List<CodeBlock> extractBlocks(String html) => [
  for (final m in _block.allMatches(html))
    if (_blockOf(m) case final block?) block,
];

CodeBlock? _blockOf(Match m) {
  final lang = _languageClass.firstMatch(m[2]!)?[1] ?? '';
  if (plainLanguages.contains(lang)) return null;
  final metadata = _metadata.firstMatch(m[1]!)?[1];
  final title = metadata == null
      ? null
      : _title.firstMatch(_decode(metadata))?[1];
  return CodeBlock(lang: lang, code: _decode(m[3]!), title: title);
}

/// [html] com cada bloco de [extractBlocks] trocado, em ordem, pelo HTML
/// realçado de [highlighted]: `<pre class="shiki" …>` (os demais atributos
/// do `<pre>` e do `<code>` ficam). [StateError] se faltar ou sobrar HTML.
String applyHighlights(String html, List<String> highlighted) {
  var i = 0;
  final result = html.replaceAllMapped(_block, (m) {
    if (_blockOf(m) == null) return m[0]!;
    if (i >= highlighted.length) {
      throw StateError('realce de código: faltam blocos realçados');
    }
    final pre = m[1]!;
    final classed = pre.contains(RegExp(r'\sclass="'))
        ? pre.replaceFirst(RegExp(r'\sclass="'), ' class="shiki ')
        : ' class="shiki"$pre';
    return '<pre$classed><code${m[2]}>${highlighted[i++]}</code></pre>';
  });
  if (i != highlighted.length) {
    throw StateError(
      'realce de código: ${highlighted.length} blocos realçados para $i',
    );
  }
  return result;
}

/// Realça todas as [pages] (HTML) com uma chamada só a [highlighter], na
/// mesma ordem. Erro do realçador → o erro sobe (o build falha).
Future<List<String>> highlightPages(
  List<String> pages,
  Highlighter highlighter,
) async {
  final perPage = [for (final page in pages) extractBlocks(page)];
  final all = [for (final blocks in perPage) ...blocks];
  if (all.isEmpty) return pages;
  final highlighted = await highlighter(all);
  if (highlighted.length != all.length) {
    throw StateError(
      'realce de código: esperados ${all.length} HTMLs, '
      'vieram ${highlighted.length}',
    );
  }
  var offset = 0;
  return [
    for (var p = 0; p < pages.length; p++)
      applyHighlights(
        pages[p],
        highlighted.sublist(offset, offset += perPage[p].length),
      ),
  ];
}

/// Atalho de [highlightPages] para uma página só.
Future<String> highlightHtml(String html, Highlighter highlighter) async =>
    (await highlightPages([html], highlighter)).single;

/// Desfaz o escape de HTML do pacote `markdown` e da landing (`&lt;`,
/// `&amp;`, `&quot;`, `&#39;`, numéricas…), numa passada só.
String _decode(String text) => text.replaceAllMapped(
  RegExp(r'&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);'),
  (m) {
    final entity = m[1]!;
    if (entity.startsWith('#')) {
      final code = entity[1] == 'x' || entity[1] == 'X'
          ? int.tryParse(entity.substring(2), radix: 16)
          : int.tryParse(entity.substring(1));
      return code == null || code > 0x10FFFF
          ? m[0]!
          : String.fromCharCode(code);
    }
    return const {
          'amp': '&',
          'lt': '<',
          'gt': '>',
          'quot': '"',
          'apos': "'",
        }[entity] ??
        m[0]!;
  },
);
