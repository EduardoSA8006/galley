/// Os livros do medidor: originais do corpus público (Project Gutenberg,
/// domínio público), sem edição, conferidos por `sha256`.
library;

import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

/// Um livro do medidor e a página em que o app de teste abre.
final class MeterBook {
  /// Cria o livro.
  const MeterBook({
    required this.id,
    required this.corpusId,
    required this.sha256,
    required this.url,
    required this.spineIndex,
    required this.prefix,
  });

  /// `small` ou `large`.
  final String id;

  /// Nome do arquivo no cache do corpus.
  final String corpusId;

  /// `sha256` do arquivo, em hexadecimal.
  final String sha256;

  /// De onde baixar: a cópia na release do corpus.
  final Uri url;

  /// Item do spine em que o app abre.
  final int spineIndex;

  /// Os 40 primeiros caracteres do texto da página, sem espaços repetidos.
  final String prefix;
}

const String _mirror =
    'https://github.com/EduardoSA8006/galley/releases/download/corpus-v1';

/// Os livros, do menor para o maior. O item 0 dos dois é uma capa só de
/// imagem: o app abre no 1.
final List<MeterBook> meterBooks = List.unmodifiable([
  MeterBook(
    id: 'small',
    corpusId: 'pg-frankenstein',
    sha256: '4af39abf2fce568360b493c01d3d1a1be8cdf01ab2d819cac58c32b9320af4d6',
    url: Uri.parse('$_mirror/pg-frankenstein.epub'),
    spineIndex: 1,
    prefix: 'The Project Gutenberg eBook of Frankenst',
  ),
  MeterBook(
    id: 'large',
    corpusId: 'pg-war-and-peace',
    sha256: '7b032ea0ead55ad5ce2d00ef05761dc63497d9b27d0f278f8d05f696961782fa',
    url: Uri.parse('$_mirror/pg-war-and-peace.epub'),
    spineIndex: 1,
    prefix: 'The Project Gutenberg eBook of War and P',
  ),
]);

/// Baixa os bytes de `url`.
typedef Download = Future<List<int>> Function(Uri url);

/// O arquivo de [b] em [cache], conferido por `sha256`: o que já está lá, a
/// cópia de [corpusCache] ou o baixado de [MeterBook.url], nessa ordem.
Future<File> fetchBook(
  MeterBook b, {
  required Directory cache,
  Directory? corpusCache,
  Download? download,
}) async {
  bool matches(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString() == b.sha256;

  final target = File(p.join(cache.path, '${b.corpusId}.epub'));
  if (target.existsSync() && matches(await target.readAsBytes())) return target;

  List<int>? bytes;
  if (corpusCache != null) {
    final copy = File(p.join(corpusCache.path, 'dl', '${b.corpusId}.epub'));
    if (copy.existsSync()) {
      final found = await copy.readAsBytes();
      if (matches(found)) bytes = found;
    }
  }
  if (bytes == null) {
    bytes = await (download ?? _download)(b.url);
    if (!matches(bytes)) {
      throw StateError(
        'livro ${b.id}: o arquivo baixado não tem o sha256 esperado',
      );
    }
  }
  await cache.create(recursive: true);
  final partial = File('${target.path}.parcial');
  await partial.writeAsBytes(bytes, flush: true);
  return partial.rename(target.path);
}

Future<List<int>> _download(Uri url) async {
  final client = HttpClient();
  try {
    final response = await (await client.getUrl(url)).close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('resposta ${response.statusCode}', uri: url);
    }
    return [await for (final chunk in response) ...chunk];
  } finally {
    client.close();
  }
}
