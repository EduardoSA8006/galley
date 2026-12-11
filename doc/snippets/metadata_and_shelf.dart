import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/widgets.dart';
import 'package:galley/galley.dart';

// #docregion metadata
String describe(EpubBook book) {
  final metadata = book.metadata;
  final authors = metadata.authors.map((author) => author.name).join(', ');
  final series = metadata.series;
  final number = series?.positionLabel ?? series?.position?.toString();
  return [
    metadata.title ?? '',
    authors,
    if (series != null) '${series.name} #${number ?? '?'}',
  ].join(' · ');
}
// #enddocregion metadata

// #docregion cover
Future<Widget?> coverOf(EpubBook book) async {
  final cover = await book.readCover();
  if (cover == null || !cover.isRaster) return null;
  return Image.memory(cover.bytes, fit: BoxFit.cover);
}
// #enddocregion cover

// #docregion read-info
Future<EpubInfo> scan(String path) {
  return Isolate.run(() => EpubBook.readInfo(path, withCover: true));
}
// #enddocregion read-info

// #docregion json
String encodeInfo(EpubInfo info) => jsonEncode(info.toJson());

EpubInfo? decodeInfo(String saved) {
  try {
    final json = jsonDecode(saved);
    return json is Map<String, Object?> ? EpubInfo.fromJson(json) : null;
  } on FormatException {
    return null;
  }
}
// #enddocregion json

// #docregion edition-key
Future<bool> isSameEdition(String path, String savedFingerprint) async {
  final info = await EpubBook.readInfo(path);
  return info.contentFingerprint == savedFingerprint;
}
// #enddocregion edition-key
