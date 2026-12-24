/// Chamada de nota colada ao texto (`palavra<sup>1</sup>`). Um trecho com
/// `vertical-align` é um U+FFFC no parágrafo, e o motor de texto permite
/// quebra dos dois lados dele; nos navegadores ele é texto, e só há quebra
/// ali onde haveria entre as letras vizinhas.
///
/// Aqui só há texto: quem mede é o `line_layout.dart`.
library;

import 'dart:math' as math;

import 'package:galley/src/features/layout/domain/overflow_word.dart';
import 'package:galley/src/features/layout/domain/text_measurer.dart';

const int _objectReplacement = 0xFFFC;
const int _letter = 0x78; // x
const int _closer = 0x2E; // .

/// Letra que só serve para levar a largura da nota no `letterSpacing`.
const double _tinySize = 1e-4;

/// Alcance das varreduras, em unidades UTF-16.
const int _maxReach = 128;

/// Uma ou mais notas seguidas, com o espaço dos elementos em volta delas:
/// `[start, end)`.
typedef NoteCluster = ({int start, int end});

/// As notas que encostam em [offset] ou o contêm; `null` se não há. [kindAt]
/// dá o tipo do U+FFFC no deslocamento.
NoteCluster? notesAt(
  String text,
  int offset,
  PlaceholderKind? Function(int) kindAt,
) {
  var noted = false;
  bool belongs(int i) {
    switch (text.codeUnitAt(i)) {
      case kInlineSpace || kInlineSpaceStart:
        return true;
      case _objectReplacement:
        final kind = kindAt(i);
        if (kind == PlaceholderKind.verticalAlign) return noted = true;
        return kind == PlaceholderKind.spaceStart ||
            kind == PlaceholderKind.spaceEnd;
      default:
        return false;
    }
  }

  var a = offset;
  while (a > 0 && offset - a < _maxReach && belongs(a - 1)) {
    a--;
  }
  var b = offset;
  while (b < text.length && b - offset < _maxReach && belongs(b)) {
    b++;
  }
  return noted ? (start: a, end: b) : null;
}

/// Nada antes da nota a que ela se cole: começo do texto ou da linha, espaço,
/// ou uma caixa (imagem, recuo), ao lado da qual sempre se pode quebrar.
bool _freeBefore(String text, int i) {
  if (i <= 0) return true;
  final c = text.codeUnitAt(i - 1);
  return c == _objectReplacement || _isSpace(c);
}

/// Espaço em que se pode quebrar, também os de largura fixa.
bool _isSpace(int c) =>
    isBreakingSpace(c) ||
    (c >= 0x2000 && c <= 0x200A && c != 0x2007) ||
    c == 0x205F ||
    c == 0x3000;

/// Uma linha que termina em [offset], ao lado de [notes] ou dentro delas, pode
/// separar a nota do texto a que está colada: só o motor sabe dizer
/// ([joinNotes]).
bool mayTearNotes(String text, int offset, NoteCluster notes) =>
    offset != notes.start || !_freeBefore(text, offset);

/// Não deixa quebrar de nenhum dos lados (UAX #14, GL e WJ): U+00A0, U+2007,
/// U+2011, U+202F e U+FEFF. O U+2060 faz parte das notas ([notesAt]).
bool _isGlue(int c) =>
    c == 0xA0 || c == 0x2007 || c == 0x2011 || c == 0x202F || c == 0xFEFF;

/// A letra que faz as vezes das notas [notes]. Antes de espaço ou de
/// pontuação que não começa linha é um ponto, que se cola também ao que não
/// se cola a uma letra (travessão, ideograma): a nota não desce sozinha.
int _standIn(String text, NoteCluster notes) {
  if (_freeBefore(text, notes.start)) return _letter;
  final b = notes.end;
  if (b >= text.length) return _closer;
  final next = text.codeUnitAt(b);
  return _isSpace(next) || neverStartsLine(next) ? _closer : _letter;
}

/// Uma linha que termina em [offset], ao lado de [notes] ou dentro delas,
/// separa a nota do texto a que está colada. Aproximado, pelos caracteres:
/// para escolher onde partir a palavra que não cabe na linha com a nota.
bool tearsNotes(String text, int offset, NoteCluster notes) {
  final (:start, :end) = notes;
  if (offset <= 0 || offset >= text.length) return false;
  final standIn = String.fromCharCode(_standIn(text, notes));
  if (offset == start) {
    if (_freeBefore(text, start)) return false;
    if (_isGlue(text.codeUnitAt(start - 1))) return true;
    final from = math.max(0, start - 2);
    return cutsWord('${text.substring(from, start)}$standIn', start - from);
  }
  if (offset == end) {
    final next = text.codeUnitAt(end);
    if (_isGlue(next) || neverStartsLine(next)) return true;
    final to = math.min(text.length, end + 2);
    return cutsWord('$standIn${text.substring(end, to)}', 1);
  }
  return true;
}

/// [spec] com cada nota trocada por uma letra da mesma largura (um para um:
/// as posições não mudam), para o motor quebrar a linha como se ela fosse
/// texto. Só para medir quebras: a altura não é a da nota.
ParagraphSpec joinNotes(ParagraphSpec spec) {
  final text = spec.text;
  final placeholders = spec.placeholders;
  final objects = <int>[];
  for (
    var i = text.indexOf('\uFFFC');
    i >= 0 && objects.length < placeholders.length;
    i = text.indexOf('\uFFFC', i + 1)
  ) {
    objects.add(i);
  }
  final kinds = {
    for (var k = 0; k < objects.length; k++) objects[k]: placeholders[k].kind,
  };

  final units = text.codeUnits.toList();
  final replaced = <(int, double)>[];
  final kept = <PlaceholderSpec>[];
  NoteCluster? notes;
  var standIn = _letter;
  for (var k = 0; k < objects.length; k++) {
    final at = objects[k];
    if (notes == null || at >= notes.end) {
      notes = switch (placeholders[k].kind) {
        PlaceholderKind.verticalAlign ||
        PlaceholderKind.spaceStart ||
        PlaceholderKind.spaceEnd => notesAt(text, at, (i) => kinds[i]),
        _ => null,
      };
      if (notes != null) standIn = _standIn(text, notes);
    }
    if (notes == null) {
      kept.add(placeholders[k]);
    } else {
      units[at] = standIn;
      replaced.add((at, placeholders[k].width));
    }
  }
  if (replaced.isEmpty) return spec;

  final runs = <TextRunSpec>[];
  var next = 0;
  void note(TextStyleSpec style) {
    final (at, width) = replaced[next++];
    runs.add(
      TextRunSpec(
        at,
        at + 1,
        TextStyleSpec(
          fontFamilies: style.fontFamilies,
          fontSize: _tinySize,
          letterSpacing: width,
          locale: style.locale,
        ),
      ),
    );
  }

  for (final run in spec.runs) {
    while (next < replaced.length && replaced[next].$1 < run.start) {
      note(spec.baseStyle);
    }
    var from = run.start;
    while (next < replaced.length && replaced[next].$1 < run.end) {
      final at = replaced[next].$1;
      if (at > from) runs.add(TextRunSpec(from, at, run.style));
      note(run.style);
      from = at + 1;
    }
    if (from < run.end) runs.add(TextRunSpec(from, run.end, run.style));
  }
  while (next < replaced.length) {
    note(spec.baseStyle);
  }
  return ParagraphSpec(
    text: String.fromCharCodes(units),
    runs: runs,
    placeholders: kept,
    direction: spec.direction,
    align: spec.align,
    baseStyle: spec.baseStyle,
  );
}
