import 'package:galley/src/features/container/domain/models/navigation.dart';
import 'package:meta/meta.dart' show internal;

/// Tamanho máximo (unidades UTF-16) de um título de [spineTitle]; o que
/// passa vira reticências.
@internal
const int kMaxSpineTitleLength = 200;

final RegExp _spaces = RegExp(r'\s+');

/// O título do item [spine] do spine pelo sumário [toc]: o da primeira
/// entrada com texto, na ordem de leitura do sumário, cujo caminho é o do
/// item em [spinePaths] ou leva a ele em [spineOfPath] (o documento de
/// fallback do item: ver `spineIndexByPath`); `null` sem ela.
///
/// Os dois valem: um caminho repetido no spine só leva ao primeiro item em
/// [spineOfPath].
///
/// Sai numa linha só (espaços e quebras viram um espaço) e com até
/// [kMaxSpineTitleLength] unidades: o texto é do livro, sem limite.
@internal
String? spineTitle(
  List<NavPoint> toc,
  List<String> spinePaths,
  int spine, {
  Map<String, int> spineOfPath = const {},
}) {
  if (spine < 0 || spine >= spinePaths.length) return null;
  final path = spinePaths[spine];
  String? visit(List<NavPoint> points) {
    for (final p in points) {
      if (p.path == path || spineOfPath[p.path] == spine) {
        final label = p.label.replaceAll(_spaces, ' ').trim();
        if (label.isNotEmpty) return _cut(label);
      }
      final below = visit(p.children);
      if (below != null) return below;
    }
    return null;
  }

  return visit(toc);
}

String _cut(String label) {
  if (label.length <= kMaxSpineTitleLength) return label;
  var end = kMaxSpineTitleLength;
  // Nunca no meio de um par substituto.
  if (label.codeUnitAt(end - 1) & 0xFC00 == 0xD800) end--;
  return '${label.substring(0, end).trimRight()}…';
}
