// Conferência do manifesto publicado no site contra o esperado.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'at_commit.dart';
import 'manifest.dart';

/// URL do manifesto publicado.
const String defaultManifestUrl =
    'https://galley.eduardoalves.online/docs/manifest.json';

/// Maior corpo aceito (o manifesto real tem poucos KiB).
const int _maxBody = 4 * 1024 * 1024;

/// Baixa o manifesto de [url] e compara com o `doc/` do commit que o site
/// carimba, obtido por [expectedFor] (que devolve `null`, explicando em
/// [out], se esse `doc/` não estiver disponível). Escreve o resultado em
/// [out]. Devolve 0 se igual, 1 se divergente (páginas ausentes, sobrando
/// ou com hash diferente) e 2 se o site ou o manifesto está indisponível
/// (status HTTP ≠ 200, rede, JSON inválido, `v` ≠ 1, [timeout] esgotado) ou
/// se o `doc/` do commit publicado está indisponível. Nunca lança: o motivo vai para [out].
///
/// Informa também, sem mudar o código, se o `commit` publicado não é
/// ancestral do `HEAD` de [repoRoot] ou está atrás dele.
Future<int> checkRemote({
  required Uri url,
  required Future<Map<String, Object>?> Function(String commit) expectedFor,
  required Directory repoRoot,
  Duration timeout = const Duration(seconds: 10),
  required StringSink out,
}) async {
  out.writeln('manifesto publicado: $url');
  final Map<String, Object> published;
  try {
    final result = await _download(url, timeout);
    switch (result) {
      case _Unavailable(:final reason):
        out.writeln('indisponível: $reason');
        return 2;
      case _Published(:final manifest):
        published = manifest;
    }
  } catch (e) {
    out.writeln('indisponível: erro inesperado: $e');
    return 2;
  }

  final commit = published['commit']! as String;
  out.writeln('commit publicado: $commit');
  out.writeln(await _commitNote(commit, repoRoot));

  final expected = await expectedFor(commit);
  if (expected == null) {
    out.writeln('indisponível: doc/ do commit publicado indisponível');
    return 2;
  }

  final diff = diffManifest(expected, published);
  _writeList(out, 'ausentes no site', diff.missing);
  _writeList(out, 'sobrando no site', diff.extra);
  _writeList(out, 'hash diferente', diff.changed);
  final same =
      diff.missing.isEmpty && diff.extra.isEmpty && diff.changed.isEmpty;
  out.writeln(same ? 'resultado: igual' : 'resultado: divergente');
  return same ? 0 : 1;
}

sealed class _Download {}

final class _Unavailable extends _Download {
  _Unavailable(this.reason);
  final String reason;
}

final class _Published extends _Download {
  _Published(this.manifest);
  final Map<String, Object> manifest;
}

/// Baixa e valida o manifesto; o [timeout] vale para a conexão e para a
/// resposta inteira (servidor que aceita e nunca termina de responder).
Future<_Download> _download(Uri url, Duration timeout) async {
  if (url.scheme != 'http' && url.scheme != 'https') {
    return _Unavailable('URL sem http(s): $url');
  }
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = 'docs_check';
  try {
    final (status, bytes) = await _get(client, url).timeout(timeout);
    if (status != HttpStatus.ok) return _Unavailable('HTTP $status');
    if (bytes == null) {
      return _Unavailable('resposta maior que $_maxBody bytes');
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (e) {
      return _Unavailable('o corpo não é JSON válido (${e.message})');
    }
    return _validate(json);
  } on TimeoutException {
    return _Unavailable(
      'sem resposta completa em ${timeout.inMilliseconds} ms',
    );
  } on SocketException catch (e) {
    return _Unavailable('rede: ${e.message} ${e.osError?.message ?? ''}');
  } on HandshakeException catch (e) {
    return _Unavailable('TLS: ${e.message}');
  } on HttpException catch (e) {
    return _Unavailable('HTTP: ${e.message}');
  } finally {
    client.close(force: true);
  }
}

/// Status e corpo (`null` se passa de [_maxBody]).
Future<(int, List<int>?)> _get(HttpClient client, Uri url) async {
  final request = await client.getUrl(url);
  final response = await request.close();
  final bytes = <int>[];
  await for (final chunk in response) {
    bytes.addAll(chunk);
    if (bytes.length > _maxBody) return (response.statusCode, null);
  }
  return (response.statusCode, bytes);
}

/// Confere o formato `v: 1`: `commit` texto e `pages` como língua →
/// arquivo → hash, tudo texto. Uma língua ausente é aceita (vira páginas
/// ausentes na comparação).
_Download _validate(Object? json) {
  if (json is! Map<String, Object?>) {
    return _Unavailable('formato desconhecido: o JSON não é um objeto');
  }
  final version = json['v'];
  if (version != manifestVersion) {
    return _Unavailable(
      'formato desconhecido: v = $version (esperado $manifestVersion)',
    );
  }
  final commit = json['commit'];
  if (commit is! String) {
    return _Unavailable('formato desconhecido: "commit" não é texto');
  }
  final pages = json['pages'];
  if (pages is! Map<String, Object?>) {
    return _Unavailable('formato desconhecido: "pages" não é um objeto');
  }
  final typed = <String, Map<String, String>>{};
  for (final MapEntry(key: lang, value: files) in pages.entries) {
    if (files is! Map<String, Object?>) {
      return _Unavailable('formato desconhecido: pages["$lang"] não é objeto');
    }
    final hashes = <String, String>{};
    for (final MapEntry(key: path, value: hash) in files.entries) {
      if (hash is! String) {
        return _Unavailable(
          'formato desconhecido: hash de $lang/$path não é texto',
        );
      }
      hashes[path] = hash;
    }
    typed[lang] = hashes;
  }
  return _Published({'v': manifestVersion, 'commit': commit, 'pages': typed});
}

/// Situação do [commit] publicado em relação ao `HEAD` de [repoRoot].
Future<String> _commitNote(String commit, Directory repoRoot) async {
  // O valor vem da rede: só um sha chega à linha de comando do git.
  if (!isCommitSha(commit)) {
    return 'aviso: o commit publicado não é um sha; ancestralidade não conferida';
  }
  try {
    final ancestor = await Process.run('git', [
      'merge-base',
      '--is-ancestor',
      commit,
      'HEAD',
    ], workingDirectory: repoRoot.path);
    if (ancestor.exitCode == 1) {
      return 'aviso: o commit publicado não é ancestral do HEAD';
    }
    if (ancestor.exitCode != 0) {
      return 'aviso: o commit publicado não é ancestral do HEAD '
          '(desconhecido no repositório local: '
          '${(ancestor.stderr as String).trim()})';
    }
    final count = await Process.run('git', [
      'rev-list',
      '--count',
      '$commit..HEAD',
    ], workingDirectory: repoRoot.path);
    final behind = int.tryParse((count.stdout as String).trim());
    if (count.exitCode != 0 || behind == null) {
      return 'aviso: não foi possível contar os commits desde o publicado';
    }
    return behind == 0
        ? 'o commit publicado é o HEAD'
        : 'aviso: o commit publicado é ancestral do HEAD e está $behind '
              'commit(s) atrás';
  } on ProcessException catch (e) {
    return 'aviso: git indisponível (${e.message}); ancestralidade não '
        'conferida';
  }
}

void _writeList(StringSink out, String title, List<String> items) {
  out.writeln('$title (${items.length}):');
  for (final item in items) {
    out.writeln('  $item');
  }
}
