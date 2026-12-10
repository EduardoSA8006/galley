// Subcomando `dart run site media` (D5): baixa a mídia do vídeo listada no
// `results.json`, confere o sha256 e grava em `<site>/media/` nos caminhos
// fixos da D6. Sem `results.json` ou sem `video`, não faz nada.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'results.dart';

/// Baixa o conteúdo de [url]. Erro: lança (qualquer exceção).
typedef Downloader = Future<List<int>> Function(Uri url);

/// Teto padrão por arquivo (50 MiB).
const int defaultMaxMediaBytes = 50 * 1024 * 1024;

const int _maxRedirects = 5;

/// Baixa a mídia do vídeo de `results.json` para `<siteOut>/media/` e devolve
/// os caminhos gravados (vazio se não há `results.json` ou `video`).
///
/// `StateError` se [siteOut] não tem `CNAME` (conferido antes de tudo), se
/// `media/` não é uma pasta comum, se um download falha, passa de [maxBytes]
/// ou tem sha256 divergente. Cada arquivo vai para um temporário na mesma
/// pasta e só é renomeado depois do sha conferido; em erro, o temporário é
/// apagado.
Future<List<String>> fetchMedia({
  required Directory repoRoot,
  required Directory siteOut,
  required Downloader download,
  int maxBytes = defaultMaxMediaBytes,
}) async {
  if (!File('${siteOut.path}/CNAME').existsSync()) {
    throw StateError(
      '${siteOut.path} não parece um site gerado (sem CNAME); nada baixado',
    );
  }
  final video = readResults(repoRoot)?.video;
  if (video == null) return const [];

  final media = Directory('${siteOut.path}/media');
  final type = FileSystemEntity.typeSync(media.path, followLinks: false);
  if (type == FileSystemEntityType.notFound) {
    media.createSync();
  } else if (type != FileSystemEntityType.directory) {
    throw StateError('${media.path} existe e não é uma pasta comum');
  }

  final written = <String>[];
  for (final ref in [video.mp4, video.webm, video.poster]) {
    written.add(await _fetchOne(ref, media, download, maxBytes));
  }
  return written;
}

Future<String> _fetchOne(
  MediaRef ref,
  Directory media,
  Downloader download,
  int maxBytes,
) async {
  // Só `/media/<nome>`, sem subpasta nem `..`: nada fora de `media/`.
  const prefix = '/media/';
  final name = ref.localPath.startsWith(prefix)
      ? ref.localPath.substring(prefix.length)
      : '';
  if (!RegExp(r'^[a-z0-9-]+\.[a-z0-9]+$').hasMatch(name)) {
    throw StateError('${ref.localPath}: caminho local inválido');
  }

  final List<int> bytes;
  try {
    bytes = await download(ref.url);
  } catch (e) {
    throw StateError('${ref.localPath}: download de ${ref.url} falhou: $e');
  }
  if (bytes.length > maxBytes) {
    throw StateError(
      '${ref.localPath}: ${bytes.length} bytes, acima do teto de $maxBytes',
    );
  }

  final target = File('${media.path}/$name');
  final temp = File(
    '${media.path}/.$name.part-${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    temp.createSync(exclusive: true);
    temp.writeAsBytesSync(bytes, flush: true);
    final got = sha256.convert(bytes).toString();
    if (got != ref.sha256) {
      throw StateError(
        '${ref.localPath}: sha256 esperado ${ref.sha256}, obtido $got',
      );
    }
    temp.renameSync(target.path);
  } finally {
    if (temp.existsSync()) temp.deleteSync();
  }
  return target.path;
}

/// [Downloader] por `HttpClient`, só `https`: segue até 5 redirecionamentos
/// (todos `https`), status ≠ 200, resposta acima de [maxBytes] ou tempo
/// acima de [timeout] → `StateError`.
Downloader httpDownloader({
  Duration timeout = const Duration(minutes: 2),
  int maxBytes = defaultMaxMediaBytes,
}) =>
    downloaderForSchemes(const {'https'}, timeout: timeout, maxBytes: maxBytes);

/// Como [httpDownloader], com os esquemas aceitos em [schemes]. Só para os
/// testes (servidor local em `http`); fora deles, use [httpDownloader].
Downloader downloaderForSchemes(
  Set<String> schemes, {
  required Duration timeout,
  required int maxBytes,
}) => (url) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..autoUncompress = false;
  try {
    return await _get(client, url, schemes, maxBytes).timeout(
      timeout,
      onTimeout: () => throw StateError('$url: tempo esgotado ($timeout)'),
    );
  } finally {
    client.close(force: true);
  }
};

Future<List<int>> _get(
  HttpClient client,
  Uri url,
  Set<String> schemes,
  int maxBytes,
) async {
  var current = url;
  for (var hop = 0; ; hop++) {
    if (!schemes.contains(current.scheme) ||
        current.host.isEmpty ||
        current.userInfo.isNotEmpty) {
      throw StateError('$current: URL recusada (esquemas aceitos: $schemes)');
    }
    final request = await client.getUrl(current);
    request.followRedirects = false;
    final response = await request.close();
    if (response.isRedirect) {
      await response.drain<void>();
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location == null)
        throw StateError('$current: redireciona sem destino');
      if (hop >= _maxRedirects) {
        throw StateError('$url: mais de $_maxRedirects redirecionamentos');
      }
      current = current.resolve(location);
      continue;
    }
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw StateError('$current: status ${response.statusCode}');
    }
    if (response.contentLength > maxBytes) {
      throw StateError(
        '$current: ${response.contentLength} bytes, acima do teto de $maxBytes',
      );
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > maxBytes) {
        throw StateError('$current: acima do teto de $maxBytes bytes');
      }
    }
    return builder.takeBytes();
  }
}
