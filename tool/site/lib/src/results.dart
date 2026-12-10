import 'dart:convert';
import 'dart:io';

/// Caminho (a partir da raiz do repositório) do `results.json` da landing.
const String resultsPath = 'tool/site/landing/results.json';

/// Caminhos fixos da mídia no site publicado (D6).
const String videoMp4Path = '/media/side-by-side.mp4';
const String videoWebmPath = '/media/side-by-side.webm';

const _posterExtensions = ['jpg', 'jpeg', 'png', 'webp'];

/// Arquivo de mídia remoto, com o hash esperado e o caminho local no site.
final class MediaRef {
  const MediaRef({
    required this.url,
    required this.sha256,
    required this.localPath,
  });

  final Uri url;
  final String sha256;

  /// Onde o arquivo fica no site (`/media/...`).
  final String localPath;
}

/// Vídeo lado a lado opcional, com a legenda nas duas línguas.
final class LandingVideo {
  const LandingVideo({
    required this.mp4,
    required this.webm,
    required this.poster,
    required this.captionEn,
    required this.captionPt,
  });

  final MediaRef mp4;
  final MediaRef webm;
  final MediaRef poster;
  final String captionEn;
  final String captionPt;

  /// Legenda na língua da página: `en` ou `pt-BR`.
  String caption(String lang) => lang == 'pt-BR' ? captionPt : captionEn;
}

/// Uma afirmação publicada, com o texto nas duas línguas.
final class LandingClaim {
  const LandingClaim({required this.id, required this.en, required this.pt});

  final String id;
  final String en;
  final String pt;

  /// Texto na língua da página: `en` ou `pt-BR`.
  String text(String lang) => lang == 'pt-BR' ? pt : en;
}

/// Resultados medidos que a landing publica (formato v1).
final class LandingResults {
  const LandingResults({
    required this.campaign,
    required this.measuredOn,
    required this.date,
    required this.methodologyUrl,
    required this.claims,
    this.video,
  });

  final String campaign;
  final String measuredOn;
  final String date;
  final Uri methodologyUrl;
  final List<LandingClaim> claims;
  final LandingVideo? video;
}

/// Lê e valida o `results.json`. Erro: `FormatException('$path: <campo>: ...')`.
LandingResults parseResults(String source, {String path = resultsPath}) {
  // BOM no início não faz parte do JSON.
  if (source.startsWith('﻿')) source = source.substring(1);
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException catch (e) {
    throw FormatException('$path: json: ${e.message}');
  }
  final p = _Parser(path);
  final root = p.object(decoded, '(raiz)', const {
    'v',
    'campaign',
    'measuredOn',
    'date',
    'methodologyUrl',
    'claims',
    'video',
  });

  final v = root['v'];
  if (v is! int || v != 1) p.fail('v', 'deve ser o inteiro 1');
  final campaign = p.text(root, 'campaign');
  final measuredOn = p.text(root, 'measuredOn');
  final date = p.text(root, 'date');
  p.checkDate(date);
  final methodologyUrl = p.httpsUrl(root['methodologyUrl'], 'methodologyUrl');

  final rawClaims = root['claims'];
  if (rawClaims is! List || rawClaims.isEmpty) {
    p.fail('claims', 'deve ser uma lista não vazia');
  }
  final ids = <String>{};
  final claims = <LandingClaim>[];
  for (var i = 0; i < rawClaims.length; i++) {
    final name = 'claims[$i]';
    final c = p.object(rawClaims[i], name, const {'id', 'en', 'pt'});
    final id = p.text(c, 'id', prefix: name);
    if (!RegExp(r'^[a-z0-9-]+$').hasMatch(id)) {
      p.fail('$name.id', r'deve casar ^[a-z0-9-]+$');
    }
    if (!ids.add(id)) p.fail('$name.id', 'repetido: "$id"');
    claims.add(
      LandingClaim(
        id: id,
        en: p.text(c, 'en', prefix: name),
        pt: p.text(c, 'pt', prefix: name),
      ),
    );
  }

  LandingVideo? video;
  if (root.containsKey('video')) {
    final vm = p.object(root['video'], 'video', const {
      'mp4',
      'webm',
      'poster',
      'caption',
    });
    final caption = p.object(vm['caption'], 'video.caption', const {
      'en',
      'pt',
    });
    video = LandingVideo(
      mp4: p.media(vm, 'mp4', videoMp4Path),
      webm: p.media(vm, 'webm', videoWebmPath),
      poster: p.poster(vm),
      captionEn: p.text(caption, 'en', prefix: 'video.caption'),
      captionPt: p.text(caption, 'pt', prefix: 'video.caption'),
    );
  }

  return LandingResults(
    campaign: campaign,
    measuredOn: measuredOn,
    date: date,
    methodologyUrl: methodologyUrl,
    claims: List.unmodifiable(claims),
    video: video,
  );
}

/// `null` se o arquivo não existe; senão o `parseResults`, com a
/// `FormatException` convertida em `StateError` (D4).
LandingResults? readResults(Directory repoRoot) {
  final file = File('${repoRoot.path}/$resultsPath');
  if (!file.existsSync()) return null;
  try {
    return parseResults(file.readAsStringSync());
  } on FormatException catch (e) {
    throw StateError(e.message);
  }
}

final class _Parser {
  _Parser(this.path);

  final String path;

  Never fail(String field, String reason) =>
      throw FormatException('$path: $field: $reason');

  Map<String, Object?> object(Object? value, String name, Set<String> allowed) {
    if (value is! Map<String, Object?>) {
      fail(name, 'deve ser um objeto');
    }
    for (final key in value.keys) {
      if (!allowed.contains(key)) {
        fail(name == '(raiz)' ? key : '$name.$key', 'chave desconhecida');
      }
    }
    return value;
  }

  String text(Map<String, Object?> o, String key, {String? prefix}) {
    final name = prefix == null ? key : '$prefix.$key';
    final value = o[key];
    if (value is! String || value.trim().isEmpty) {
      fail(name, 'deve ser um texto não vazio');
    }
    return value;
  }

  void checkDate(String date) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date);
    if (m == null) fail('date', 'deve ter o formato AAAA-MM-DD');
    final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
    final parsed = DateTime.utc(y, mo, d);
    if (parsed.year != y || parsed.month != mo || parsed.day != d) {
      fail('date', 'data inexistente: $date');
    }
  }

  Uri httpsUrl(Object? value, String name) {
    final uri = value is String ? Uri.tryParse(value) : null;
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      fail(name, 'deve ser uma URL https com host e sem usuário');
    }
    return uri;
  }

  String _sha(Object? value, String name) {
    if (value is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
      fail(name, 'deve ter 64 caracteres hexadecimais minúsculos');
    }
    return value;
  }

  MediaRef media(Map<String, Object?> video, String name, String localPath) {
    final o = object(video[name], 'video.$name', const {'url', 'sha256'});
    return MediaRef(
      url: httpsUrl(o['url'], 'video.$name.url'),
      sha256: _sha(o['sha256'], 'video.$name.sha256'),
      localPath: localPath,
    );
  }

  MediaRef poster(Map<String, Object?> video) {
    final o = object(video['poster'], 'video.poster', const {'url', 'sha256'});
    final url = httpsUrl(o['url'], 'video.poster.url');
    final last = url.pathSegments.isEmpty ? '' : url.pathSegments.last;
    final dot = last.lastIndexOf('.');
    final ext = dot < 0 ? '' : last.substring(dot + 1).toLowerCase();
    if (!_posterExtensions.contains(ext)) {
      fail(
        'video.poster.url',
        'extensão deve ser ${_posterExtensions.join(', ')}',
      );
    }
    return MediaRef(
      url: url,
      sha256: _sha(o['sha256'], 'video.poster.sha256'),
      localPath: '/media/poster.$ext',
    );
  }
}
