// Tamanho do APK (spec §10.8): um valor determinístico por host, lido do
// diretório central do zip (tamanho comprimido de cada entrada).

import 'dart:io';
import 'dart:typed_data';

/// Tamanhos em bytes: arquivo inteiro e entradas comprimidas por grupo.
final class ApkSize {
  const ApkSize({
    required this.fileBytes,
    required this.libBytes,
    required this.dexBytes,
    required this.assetsBytes,
  });

  final int fileBytes;

  /// `lib/<abi>/` da ABI medida.
  final int libBytes;

  /// `classes*.dex`.
  final int dexBytes;

  /// `assets/`.
  final int assetsBytes;
}

final _dexName = RegExp(r'^classes\d*\.dex$');

/// Mede [apk] (split da ABI [abi], ex.: `armeabi-v7a`) pelo diretório central. Zip inválido ou zip64 → [FormatException].
ApkSize measureApk(File apk, {required String abi}) {
  final bytes = apk.readAsBytesSync();
  final data = ByteData.sublistView(bytes);

  // Fim do diretório central (EOCD, 0x06054b50): procura de trás para frente
  // (pode haver comentário de até 64 KiB).
  var eocd = -1;
  final lowest = bytes.length - 22 - 0xFFFF;
  for (var i = bytes.length - 22; i >= 0 && i >= lowest; i--) {
    if (data.getUint32(i, Endian.little) == 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) {
    throw FormatException('APK sem fim de diretório central', apk.path);
  }

  final count = data.getUint16(eocd + 10, Endian.little);
  var pos = data.getUint32(eocd + 16, Endian.little);
  if (count == 0xFFFF || pos == 0xFFFFFFFF) {
    throw FormatException('APK zip64 não suportado', apk.path);
  }

  var lib = 0, dex = 0, assets = 0;
  for (var i = 0; i < count; i++) {
    if (pos + 46 > bytes.length ||
        data.getUint32(pos, Endian.little) != 0x02014b50) {
      throw FormatException(
        'entrada corrompida no diretório central',
        apk.path,
      );
    }
    final compressed = data.getUint32(pos + 20, Endian.little);
    final nameLen = data.getUint16(pos + 28, Endian.little);
    final extraLen = data.getUint16(pos + 30, Endian.little);
    final commentLen = data.getUint16(pos + 32, Endian.little);
    final name = String.fromCharCodes(
      bytes.sublist(pos + 46, pos + 46 + nameLen),
    );
    if (name.startsWith('lib/$abi/')) {
      lib += compressed;
    } else if (_dexName.hasMatch(name)) {
      dex += compressed;
    } else if (name.startsWith('assets/')) {
      assets += compressed;
    }
    pos += 46 + nameLen + extraLen + commentLen;
  }
  return ApkSize(
    fileBytes: bytes.length,
    libBytes: lib,
    dexBytes: dex,
    assetsBytes: assets,
  );
}

/// Bytes da saída de `apkanalyzer apk download-size`, ou `null` se não houver
/// um número na saída. `apk-download-bytes` gera afirmação: quem chama deve
/// tratar `null` como falha, não como zero.
int? parseDownloadSize(String apkanalyzerOut) {
  final m = RegExp(
    r'^\s*(\d+)\s*$',
    multiLine: true,
  ).firstMatch(apkanalyzerOut);
  return m == null ? null : int.parse(m.group(1)!);
}

/// Diferença de `fileBytes` de cada host contra o `baseline` (o próprio
/// `baseline` fica de fora); deltas de download, lib e dex saem dos [ApkSize]
/// quando o relatório precisar. Sem `baseline` → [StateError].
Map<String, int> apkDeltas(Map<String, ApkSize> byHost) {
  final base = byHost['baseline'];
  if (base == null) throw StateError('apkDeltas: host "baseline" ausente');
  return {
    for (final e in byHost.entries)
      if (e.key != 'baseline') e.key: e.value.fileBytes - base.fileBytes,
  };
}
