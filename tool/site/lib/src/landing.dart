// Landing do site (`/` em inglês, `/pt-BR/` em português e a 404): um molde
// só (`landing/page.html`) preenchido pela tabela de textos
// (`landing/strings.json`) e por valores calculados no build (D3).
import 'dart:convert';
import 'dart:io';

import 'package:docs_check/docs_check.dart' show regionsOf;

import 'code_frame.dart';
import 'icons.dart';
import 'results.dart';
import 'template_fill.dart';

/// Página gerada: caminho relativo à saída e HTML.
typedef LandingFile = ({String path, String html});

/// Caminho, no site, da cópia de `tool/site/landing/landing-assets/`.
const String landingAssetsPrefix = '/landing-assets/';

/// Pasta da landing, relativa à raiz do repositório.
const String landingDir = 'tool/site/landing';

const String _stringsPath = '$landingDir/strings.json';
const String _siteUrl = 'https://galley.eduardoalves.online';

/// Línguas da landing, na ordem das páginas.
const List<String> _languages = ['en', 'pt-BR'];

/// Chaves calculadas no build (D3); a tabela de textos não pode repeti-las.
const Set<String> _computedKeys = {
  'lang',
  'og_locale',
  'canonical_url',
  'alternate_en_url',
  'alternate_pt_url',
  'switch_href',
  'home_href',
  'docs_href',
  'stability_href',
  'version',
  'quick_start',
  'benchmarks',
  'video',
  'claims',
  'claim_text',
  'measured_on',
  'measured_date',
  'methodology_url',
  'video_poster',
  'video_webm',
  'video_mp4',
  'video_caption',
  'site_header',
  'site_footer',
  'theme_init',
};

/// Prefixo dos valores `icon_<nome>` (ver `iconValues`), calculados no build.
const String _iconPrefix = 'icon_';

final RegExp _keyPattern = RegExp(r'^[a-z0-9_]+$');

/// Texto escapado para elemento e atributo entre aspas simples ou duplas.
const HtmlEscape _textEscape = HtmlEscape(
  HtmlEscapeMode(escapeLtGt: true, escapeQuot: true, escapeApos: true),
);

/// Código escapado para dentro de `<pre><code>`.
const HtmlEscape _codeEscape = HtmlEscape(HtmlEscapeMode.element);

/// As páginas da landing de [repoRoot]: `index.html` (en),
/// `pt-BR/index.html` e `404.html`, nessa ordem.
///
/// Lê tudo (inclusive o `results.json`, se existir) antes de devolver: erro de entrada → [StateError] (D4), sem
/// página nenhuma.
List<LandingFile> renderLanding(Directory repoRoot) {
  final strings = readLandingStrings(repoRoot);
  final version = readPackageVersion(repoRoot);
  final quickStart = _codeEscape.convert(quickStartCode(repoRoot));
  final page = _readLanding(repoRoot, 'page.html');
  final chrome = readSiteChrome(repoRoot);
  final results = readResults(repoRoot);
  final benchmarksPending = _readLanding(
    repoRoot,
    'partials/benchmarks-pending.html',
  );
  final videoPending = _readLanding(repoRoot, 'partials/video-pending.html');
  final notFound = _readLanding(repoRoot, 'not-found.html');
  final benchmarksPartial = results == null
      ? null
      : _readLanding(repoRoot, 'partials/benchmarks.html');
  final claimPartial = results == null
      ? null
      : _readLanding(repoRoot, 'partials/claim.html');
  final videoPartial = results?.video == null
      ? null
      : _readLanding(repoRoot, 'partials/video.html');

  LandingFile render(String lang, String path) {
    final values = <String, String>{
      ...siteValues(strings, lang, version),
      'quick_start': quickStart,
    };
    values.addAll(fillSiteChrome(chrome, values));
    if (results == null) {
      values['benchmarks'] = fillTemplate(
        benchmarksPending,
        values,
        name: '$landingDir/partials/benchmarks-pending.html',
      ).trimRight();
    } else {
      final claims = [
        for (final claim in results.claims)
          fillTemplate(claimPartial!, {
            'claim_text': _textEscape.convert(claim.text(lang)),
          }, name: '$landingDir/partials/claim.html').trimRight(),
      ].join('\n');
      values['benchmarks'] = fillTemplate(benchmarksPartial!, {
        ...values,
        'claims': claims,
        'measured_on': _textEscape.convert(results.measuredOn),
        'measured_date': _textEscape.convert(results.date),
        'methodology_url': _textEscape.convert(
          results.methodologyUrl.toString(),
        ),
      }, name: '$landingDir/partials/benchmarks.html').trimRight();
    }
    final video = results?.video;
    if (video == null) {
      values['video'] = fillTemplate(
        videoPending,
        values,
        name: '$landingDir/partials/video-pending.html',
      ).trimRight();
    } else {
      values['video'] = fillTemplate(videoPartial!, {
        ...values,
        'video_poster': _textEscape.convert(video.poster.localPath),
        'video_webm': _textEscape.convert(video.webm.localPath),
        'video_mp4': _textEscape.convert(video.mp4.localPath),
        'video_caption': _textEscape.convert(video.caption(lang)),
      }, name: '$landingDir/partials/video.html').trimRight();
    }
    return (
      path: path,
      html: frameCodeBlocks(
        fillTemplate(page, values, name: '$landingDir/page.html'),
        codeFrameChrome(values),
      ),
    );
  }

  return [
    render('en', 'index.html'),
    render('pt-BR', 'pt-BR/index.html'),
    (
      path: '404.html',
      html: fillTemplate(notFound, {
        'theme_init': chrome.themeInit,
        ...chrome.icons,
      }, name: '$landingDir/not-found.html'),
    ),
  ];
}

/// Os textos de [lang] da tabela [strings] (escapados, exceto as chaves
/// terminadas em `_html`), os valores calculados de [lang] e a [version]:
/// o que a landing e as docs têm em comum para preencher moldes.
Map<String, String> siteValues(
  Map<String, Map<String, String>> strings,
  String lang,
  String version,
) => {
  for (final MapEntry(:key, :value) in strings[lang]!.entries)
    key: key.endsWith('_html') ? value : _textEscape.convert(value),
  ..._computedValues(lang),
  'version': _textEscape.convert(version),
};

/// Moldes do cabeçalho e do rodapé comuns à landing e às docs
/// (`landing/partials/site-header.html` e `site-footer.html`), crus.
typedef SiteChrome = ({
  String header,
  String footer,
  String themeInit,
  Map<String, String> icons,
});

/// Lê os moldes de [SiteChrome] de [repoRoot]; arquivo ausente →
/// [StateError].
SiteChrome readSiteChrome(Directory repoRoot) => (
  header: _readLanding(repoRoot, 'partials/site-header.html'),
  footer: _readLanding(repoRoot, 'partials/site-footer.html'),
  themeInit: _readLanding(repoRoot, 'partials/theme-init.html').trimRight(),
  icons: iconValues(repoRoot),
);

/// `site_header`, `site_footer`, `theme_init` (o script do `<head>` que
/// aplica o tema escolhido, já pronto) e os `icon_<nome>` (SVG inline): os
/// moldes de [chrome] preenchidos com [values] (ver [siteValues]) e os
/// ícones, sem a quebra de linha final.
Map<String, String> fillSiteChrome(
  SiteChrome chrome,
  Map<String, String> values,
) => {
  'theme_init': chrome.themeInit,
  ...chrome.icons,
  'site_header': fillTemplate(chrome.header, {
    ...values,
    ...chrome.icons,
  }, name: '$landingDir/partials/site-header.html').trimRight(),
  'site_footer': fillTemplate(chrome.footer, {
    ...values,
    ...chrome.icons,
  }, name: '$landingDir/partials/site-footer.html').trimRight(),
};

/// Textos e ícones da moldura dos blocos de código a partir dos [values] de
/// uma língua (ver [siteValues] e [fillSiteChrome]): `code_copy_label`,
/// `copied_label`, `code_text_label`, `icon_copy` e `icon_check`.
CodeFrameChrome codeFrameChrome(Map<String, String> values) {
  String value(String key) =>
      values[key] ?? (throw StateError('moldura do código: falta "$key"'));
  return (
    copyLabel: value('code_copy_label'),
    copiedLabel: value('copied_label'),
    textLabel: value('code_text_label'),
    copyIcon: value('icon_copy'),
    checkIcon: value('icon_check'),
  );
}

/// Valores calculados de [lang] que não dependem de arquivo (D3).
Map<String, String> _computedValues(String lang) {
  final en = lang == 'en';
  return {
    'lang': lang,
    'og_locale': en ? 'en_US' : 'pt_BR',
    'canonical_url': en ? '$_siteUrl/' : '$_siteUrl/pt-BR/',
    'alternate_en_url': '$_siteUrl/',
    'alternate_pt_url': '$_siteUrl/pt-BR/',
    'switch_href': en ? '/pt-BR/' : '/',
    'home_href': en ? '/' : '/pt-BR/',
    'docs_href': '/docs/$lang/',
    'stability_href': '/docs/$lang/stability/',
  };
}

/// A tabela de textos (`tool/site/landing/strings.json`), por língua.
///
/// [StateError] se o JSON for inválido, se faltar ou sobrar língua, se uma
/// língua não tiver as chaves da outra, se uma chave fugir de
/// `^[a-z0-9_]+$`, se um valor não for string ou se uma chave repetir um
/// valor calculado (D3).
Map<String, Map<String, String>> readLandingStrings(Directory repoRoot) {
  final Object? decoded;
  try {
    decoded = jsonDecode(_readFile(repoRoot, _stringsPath));
  } on FormatException catch (e) {
    throw StateError('$_stringsPath: JSON inválido: ${e.message}');
  }
  if (decoded is! Map<String, Object?>) {
    throw StateError('$_stringsPath: esperado um objeto por língua');
  }
  final problems = <String>[];
  final languages = decoded.keys.toSet();
  if (languages.length != _languages.length ||
      !languages.containsAll(_languages)) {
    throw StateError(
      '$_stringsPath: línguas esperadas ${_languages.join(', ')}; '
      'encontradas ${languages.join(', ')}',
    );
  }
  final result = <String, Map<String, String>>{};
  for (final lang in _languages) {
    final block = decoded[lang];
    if (block is! Map<String, Object?>) {
      throw StateError('$_stringsPath: "$lang" não é um objeto');
    }
    final strings = <String, String>{};
    for (final MapEntry(:key, :value) in block.entries) {
      if (!_keyPattern.hasMatch(key)) {
        problems.add('$lang: chave fora de ^[a-z0-9_]+\$: "$key"');
      } else if (_computedKeys.contains(key) || key.startsWith(_iconPrefix)) {
        problems.add('$lang: "$key" é um valor calculado no build');
      } else if (value is! String) {
        problems.add('$lang: "$key" não é string');
      } else {
        strings[key] = value;
      }
    }
    result[lang] = strings;
  }
  final all = {for (final lang in _languages) ...decoded[lang]! as Map};
  for (final lang in _languages) {
    final block = decoded[lang]! as Map<String, Object?>;
    final missing = [
      for (final key in all.keys)
        if (!block.containsKey(key)) key as String,
    ]..sort();
    if (missing.isNotEmpty) {
      problems.add('$lang: chaves faltando: ${missing.join(', ')}');
    }
  }
  if (problems.isNotEmpty) {
    throw StateError('$_stringsPath: ${problems.join('; ')}');
  }
  return result;
}

/// A versão do pacote (`version:` do `pubspec.yaml` da raiz).
String readPackageVersion(Directory repoRoot) {
  final match = RegExp(
    r'^version:\s*(\S+)',
    multiLine: true,
  ).firstMatch(_readFile(repoRoot, 'pubspec.yaml'));
  if (match == null) throw StateError('pubspec.yaml: sem "version:"');
  return match[1]!;
}

/// A região `quick-start` de `doc/snippets/quick_start.dart`, como o
/// `docs_check` a lê (sem a indentação comum, com `\n` final).
String quickStartCode(Directory repoRoot) {
  const path = 'doc/snippets/quick_start.dart';
  final Map<String, String> regions;
  try {
    regions = regionsOf(_readFile(repoRoot, path));
  } on FormatException catch (e) {
    throw StateError('$path: ${e.message}');
  }
  final code = regions['quick-start'];
  if (code == null) throw StateError('$path: sem a região quick-start');
  return code;
}

/// Os arquivos de `tool/site/landing/landing-assets/`, relativos a ela, em ordem;
/// caminhos com segmento oculto (`.algo`) ficam de fora.
List<String> landingAssets(Directory repoRoot) {
  final dir = Directory('${repoRoot.path}/$landingDir/landing-assets');
  if (!dir.existsSync()) return const [];
  return [
      for (final entity in dir.listSync(recursive: true, followLinks: false))
        if (entity is File) entity.path.substring(dir.path.length + 1),
    ].where((path) => !path.split('/').any((s) => s.startsWith('.'))).toList()
    ..sort();
}

String _readLanding(Directory repoRoot, String name) =>
    _readFile(repoRoot, '$landingDir/$name');

String _readFile(Directory repoRoot, String path) {
  final file = File('${repoRoot.path}/$path');
  if (!file.existsSync()) throw StateError('$path: arquivo não encontrado');
  return file.readAsStringSync();
}
