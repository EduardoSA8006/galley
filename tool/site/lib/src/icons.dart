// Ícones do site: SVGs de `tool/site/icons/` (Lucide para a interface,
// Simple Icons para as marcas) embutidos no HTML na geração, sem fonte de
// ícones e sem JS.
import 'dart:io';

/// Pasta dos SVGs vendorizados, relativa à raiz do repositório.
const String iconsDir = 'tool/site/icons';

/// Pacotes de origem, na ordem de busca; o desenho de marca é cheio
/// (`fill`), o de interface é de traço (`stroke`).
const List<String> _packs = ['lucide', 'simple-icons'];

final RegExp _namePattern = RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$');
final RegExp _svgPattern = RegExp(r'<svg\b([^>]*)>([\s\S]*?)</svg>');
final RegExp _attrPattern = RegExp(r'([\w:-]+)\s*=\s*"([^"]*)"');

/// O SVG `<name>` de [repoRoot] pronto para ir no HTML: decorativo
/// (`aria-hidden`, sem `<title>` nem `role`), em `currentColor`, com
/// `class="icon icon-<name>"` e [size] em `width` e `height` (o tamanho de
/// verdade vem do CSS).
///
/// Nome fora de `a-z0-9-` ou sem arquivo → [ArgumentError].
String icon(String name, {required Directory repoRoot, int size = 20}) {
  if (!_namePattern.hasMatch(name)) {
    throw ArgumentError.value(name, 'name', 'nome de ícone inválido');
  }
  for (final pack in _packs) {
    final file = File('${repoRoot.path}/$iconsDir/$pack/$name.svg');
    if (file.existsSync())
      return _normalize(name, file.readAsStringSync(), size);
  }
  throw ArgumentError.value(name, 'name', 'sem SVG em $iconsDir');
}

/// Um valor `icon_<nome>` (hífen vira `_`, ex. `icon_book_open`) por SVG de
/// [repoRoot], para os moldes `{{icon_<nome>}}`.
Map<String, String> iconValues(Directory repoRoot, {int size = 20}) {
  final values = <String, String>{};
  for (final pack in _packs) {
    final dir = Directory('${repoRoot.path}/$iconsDir/$pack');
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.svg')) continue;
      final file = entity.path.substring(dir.path.length + 1);
      final name = file.substring(0, file.length - '.svg'.length);
      values['icon_${name.replaceAll('-', '_')}'] = icon(
        name,
        repoRoot: repoRoot,
        size: size,
      );
    }
  }
  return values;
}

String _normalize(String name, String source, int size) {
  final match = _svgPattern.firstMatch(
    source.replaceAll(RegExp(r'<!--[\s\S]*?-->'), ''),
  );
  if (match == null) throw StateError('$iconsDir: $name.svg sem <svg>');
  final attrs = {
    for (final m in _attrPattern.allMatches(match[1]!)) m[1]!: m[2]!,
  };
  const drop = {'class', 'role', 'width', 'height', 'aria-hidden', 'focusable'};
  final kept = [
    for (final MapEntry(:key, :value) in attrs.entries)
      if (!drop.contains(key)) '$key="$value"',
  ];
  if (!attrs.containsKey('fill')) kept.add('fill="currentColor"');
  final inner = match[2]!
      .replaceAll(RegExp(r'<title>[\s\S]*?</title>'), '')
      .replaceAll(RegExp(r'\s*\n\s*'), '')
      .trim();
  return '<svg class="icon icon-$name" width="$size" height="$size" '
      '${kept.join(' ')} aria-hidden="true" focusable="false">$inner</svg>';
}
