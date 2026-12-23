/// O bloco de aviso de um capítulo indisponível (`PageContent.unavailable`):
/// ícone, título e mensagem centrados na área de conteúdo, nas cores do
/// tema. O `paintPage` o desenha no `Picture` da página.
///
/// Ao contrário do texto do livro, os parágrafos são montados na gravação:
/// são dois, curtos, e nenhum vive além da chamada.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/line_layout.dart'
    show startsRightToLeft;
import 'package:meta/meta.dart' show internal;

/// A mensagem do bloco no idioma padrão (inglês).
@internal
const String kUnavailableChapterMessage = 'This chapter could not be opened.';

/// A mensagem do bloco no idioma do app: português para `pt` (qualquer
/// região), inglês para os outros e sem [locale].
@internal
String unavailableChapterMessage(ui.Locale? locale) =>
    locale?.languageCode == 'pt'
    ? 'Não foi possível abrir este capítulo.'
    : kUnavailableChapterMessage;

/// Largura máxima do texto: numa página larga, o bloco não se espalha.
const double _maxWidth = 420;

const double _iconSize = 40;
const double _iconStroke = 2;
const double _iconGap = 20;

const double _titleSize = 20;
const int _titleLines = 3;
const double _titleGap = 10;

const double _messageSize = 16;

/// Altura de linha (fator), fixada pela `StrutStyle`: a conta de quantas
/// linhas cabem não depende da fonte de reserva.
const double _lineHeight = 1.4;

/// Pinta o bloco centrado em [clip]: o ícone e o [title] a 60% de
/// [textColor] sobre [background], a [message] em [textColor] (ARGB).
///
/// Nada passa de [clip]: numa área pequena saem primeiro o ícone, depois
/// linhas do título (até ele todo) e por fim linhas da mensagem; o texto
/// cortado termina em reticências.
@internal
void paintUnavailableBlock(
  ui.Canvas canvas,
  LayoutRect clip, {
  required String? title,
  required String message,
  required int textColor,
  required int background,
}) {
  final width = math.min(clip.width, _maxWidth);
  final height = clip.height;
  if (!(width > 0) || !(height > 0)) return;
  final color = ui.Color(textColor);
  final muted = ui.Color.alphaBlend(
    color.withValues(alpha: color.a * 0.6),
    ui.Color(background),
  );
  ui.Paragraph? head;
  ui.Paragraph? body;
  try {
    body = _text(message, _messageSize, color, width, height);
    if (body == null) return;
    var used = body.height;
    if (title != null && title.isNotEmpty) {
      head = _text(
        title,
        _titleSize,
        muted,
        width,
        height - used - _titleGap,
        maxLines: _titleLines,
        weight: ui.FontWeight.w600,
      );
      if (head != null) used += head.height + _titleGap;
    }
    final icon = width >= _iconSize && height - used >= _iconSize + _iconGap;
    if (icon) used += _iconSize + _iconGap;

    final left = clip.left + (clip.width - width) / 2;
    var y = clip.top + (height - used) / 2;
    if (icon) {
      _icon(
        canvas,
        ui.Offset(clip.left + clip.width / 2, y + _iconSize / 2),
        muted,
      );
      y += _iconSize + _iconGap;
    }
    if (head != null) {
      canvas.drawParagraph(head, ui.Offset(left, y));
      y += head.height + _titleGap;
    }
    canvas.drawParagraph(body, ui.Offset(left, y));
  } finally {
    head?.dispose();
    body?.dispose();
  }
}

/// O parágrafo de [text] centrado em [width], com as linhas que cabem em
/// [height] (até [maxLines]); `null` se nenhuma cabe ou se a área é mais
/// estreita que duas letras.
ui.Paragraph? _text(
  String text,
  double size,
  ui.Color color,
  double width,
  double height, {
  int? maxLines,
  ui.FontWeight weight = ui.FontWeight.w400,
}) {
  // A folga cobre o arredondamento da altura da linha pelo motor.
  final fit = (height / (size * _lineHeight + 1)).floor();
  if (fit < 1 || width < size * 2) return null;
  final builder =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            textAlign: ui.TextAlign.center,
            // Título em árabe ou hebraico num app em outro idioma: a
            // direção é a do próprio texto.
            textDirection: startsRightToLeft(text)
                ? ui.TextDirection.rtl
                : ui.TextDirection.ltr,
            maxLines: math.min(fit, maxLines ?? fit),
            ellipsis: '…',
            strutStyle: ui.StrutStyle(
              fontSize: size,
              height: _lineHeight,
              forceStrutHeight: true,
            ),
          ),
        )
        ..pushStyle(
          ui.TextStyle(
            color: color,
            fontSize: size,
            height: _lineHeight,
            fontWeight: weight,
          ),
        )
        ..addText(text);
  return builder.build()..layout(ui.ParagraphConstraints(width: width));
}

/// Um círculo com "!" em volta de [center].
void _icon(ui.Canvas canvas, ui.Offset center, ui.Color color) {
  const radius = (_iconSize - _iconStroke) / 2;
  canvas
    ..drawCircle(
      center,
      radius,
      ui.Paint()
        ..color = color
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = _iconStroke,
    )
    ..drawLine(
      center.translate(0, -9),
      center.translate(0, 3),
      ui.Paint()
        ..color = color
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = 2.5,
    )
    ..drawCircle(center.translate(0, 9), 1.75, ui.Paint()..color = color);
}
