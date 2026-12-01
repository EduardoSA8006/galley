import 'dart:typed_data';

import '../data/zip/zip_limits.dart';

/// De onde o livro foi aberto, para o worker em isolate reabri-lo.
///
/// Carrega os [limits] da abertura original: a reabertura usa exatamente
/// esses limites. Os diagnósticos da reabertura são descartados (não se
/// repetem no isolate raiz, que já recebeu os da abertura original).
sealed class EpubOrigin {
  /// Cria a origem com os [limits] da abertura original.
  const EpubOrigin(this.limits);

  /// Limites de zip usados na abertura original.
  final ZipLimits limits;
}

/// Livro aberto de um arquivo em [path].
final class EpubFileOrigin extends EpubOrigin {
  /// Cria a origem de arquivo.
  const EpubFileOrigin(this.path, {ZipLimits limits = const ZipLimits()})
    : super(limits);

  /// Caminho do arquivo `.epub`.
  final String path;
}

/// Livro aberto de bytes em memória.
final class EpubBytesOrigin extends EpubOrigin {
  /// Cria a origem de bytes.
  const EpubBytesOrigin(this.bytes, {ZipLimits limits = const ZipLimits()})
    : super(limits);

  /// Bytes do `.epub` (os mesmos passados à abertura, sem cópia).
  final Uint8List bytes;
}
