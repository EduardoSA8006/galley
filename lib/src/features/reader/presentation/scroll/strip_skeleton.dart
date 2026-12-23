/// Esqueleto das linhas de uma faixa da rolagem (spec D3, PR 4): onde a
/// faixa ainda não tem tinta (sem snapshot), retângulos arredondados nas
/// caixas das linhas medidas — ou barras genéricas, sem o conteúdo.
///
/// Só desenha retângulos: nenhum `ui.Paragraph` é criado e nada do
/// conteúdo lido fica guardado depois da chamada.
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:galley/src/features/layout/domain/geometry.dart';
import 'package:galley/src/features/layout/domain/paint_items.dart';
import 'package:galley/src/features/reader/presentation/painting/page_painter.dart';
import 'package:meta/meta.dart';

/// Opacidade das barras das linhas (a cor é a do texto do tema).
@internal
const double kSkeletonLineAlpha = 0.12;

/// Opacidade do retângulo no lugar de uma imagem.
@internal
const double kSkeletonImageAlpha = 0.06;

/// Fração da altura da linha ocupada pela barra.
@internal
const double kSkeletonBarFraction = 0.6;

/// A cada quantas barras genéricas uma é curta (fim de parágrafo).
@internal
const int kSkeletonGroup = 6;

/// Largura da barra curta, em fração da largura do conteúdo.
@internal
const double kSkeletonShortFraction = 0.6;

/// Pinta o esqueleto da faixa [strip] (coordenadas do [canvas]).
///
/// - Com [content] (*esqueleto exato*): um retângulo arredondado por linha
///   de texto, na caixa medida dela (x e largura da linha; altura de
///   [kSkeletonBarFraction] da linha, apoiada na linha de base), e um
///   retângulo cheio, mais claro, no lugar de cada imagem. Os itens estão
///   em coordenadas da página, com a origem em `strip.topLeft`.
/// - Sem (*esqueleto genérico*): barras entre as margens [margins], uma a
///   cada [lineHeight] (a do corpo, [bodyLineHeightOf]), com uma curta a
///   cada [kSkeletonGroup], presa ao lado em que a linha começa
///   ([textDirection]: à direita num livro RTL).
///
/// A cor é a do texto de [theme] (o tema do fundo do quadro), translúcida
/// sobre o fundo dele. O [canvas] já tem esse fundo na [strip]: onde nada
/// mais foi pintado, sai a cor já misturada, com os mesmos pixels e sem a
/// mistura que o rasterizador refaria em cada quadro composto (#117).
void paintStripSkeleton(
  Canvas canvas,
  Rect strip,
  PageContent? content, {
  required PagePaintContext theme,
  required PageInsets margins,
  required double lineHeight,
  TextDirection textDirection = TextDirection.ltr,
}) {
  if (content == null) {
    _generic(canvas, strip, theme, margins, lineHeight, textDirection);
  } else {
    _exact(canvas, strip, content, theme);
  }
}

/// A tinta do texto de [theme] a [alpha].
Paint _soft(PagePaintContext theme, double alpha) =>
    Paint()..color = Color(theme.fallbackText).withValues(alpha: alpha);

/// A mesma tinta já misturada ao fundo de [theme], opaca: igual a [_soft]
/// só sobre o fundo puro. Com o fundo translúcido, a própria [_soft].
Paint _mixed(PagePaintContext theme, double alpha) {
  final soft = _soft(theme, alpha);
  final background = Color(theme.fallbackBackground);
  if (background.a < 1) return soft;
  return Paint()..color = Color.alphaBlend(soft.color, background);
}

/// A altura de linha do corpo de [content]: a mais frequente entre as
/// linhas de texto (meio px de tolerância), para que um título, de linhas
/// mais altas e poucas, não a defina; `null` sem texto. No empate, a da
/// linha que vem antes.
@internal
double? bodyLineHeightOf(PageContent content) {
  final counts = <int, int>{};
  final heights = <int, double>{};
  int? best;
  for (final item in content.items) {
    if (item is! TextLinesItem) continue;
    final p = item.paragraph;
    if (p < 0 || p >= content.paragraphs.length) continue;
    final m = content.paragraphs[p];
    final end = math.min(item.firstLine + item.lineCount, m.lineCount);
    for (var i = math.max(0, item.firstLine); i < end; i++) {
      final h = m.lineAt(i).height;
      if (!(h.isFinite && h > 0)) continue;
      final k = (h * 2).round();
      final n = counts[k] = (counts[k] ?? 0) + 1;
      heights.putIfAbsent(k, () => h);
      if (best == null || n > counts[best]!) best = k;
    }
  }
  return best == null ? null : heights[best];
}

void _exact(
  Canvas canvas,
  Rect strip,
  PageContent content,
  PagePaintContext theme,
) {
  final line = _soft(theme, kSkeletonLineAlpha);
  final image = _soft(theme, kSkeletonImageAlpha);
  final mixedLine = _mixed(theme, kSkeletonLineAlpha);
  final mixedImage = _mixed(theme, kSkeletonImageAlpha);
  // O pé do que já foi pintado: a tinta misturada só vale abaixo dele, com
  // 1 px de folga para as bordas suavizadas não dividirem um pixel. O que
  // se sobrepõe (imagem na linha, linhas lado a lado) sai translúcido.
  var inked = double.negativeInfinity;
  final clip = content.clip;
  final clipTop = clip.top.isFinite ? clip.top : double.negativeInfinity;
  final clipBottom = clip.bottom.isFinite ? clip.bottom : double.infinity;
  final x0 = strip.left;
  final y0 = strip.top;
  canvas
    ..save()
    ..clipRect(strip);
  try {
    for (final item in content.items) {
      switch (item) {
        case TextLinesItem(
          :final paragraph,
          :final firstLine,
          :final lineCount,
          :final dx,
          :final dy,
        ):
          if (paragraph < 0 || paragraph >= content.paragraphs.length) {
            continue;
          }
          final m = content.paragraphs[paragraph];
          final end = math.min(firstLine + lineCount, m.lineCount);
          for (var i = math.max(0, firstLine); i < end; i++) {
            final l = m.lineAt(i);
            if (!(l.width > 0 && l.height > 0)) continue;
            final top = dy + l.top;
            // A linha fora da área de conteúdo (cortada na borda, ou de
            // um float repetido) não é desta faixa.
            if (top + l.height <= clipTop + 0.01 || top >= clipBottom - 0.01) {
              continue;
            }
            final h = l.height * kSkeletonBarFraction;
            // Apoiada na linha de base, dentro da caixa da linha.
            final bottom = (dy + l.baseline).clamp(top + h, top + l.height);
            final rect = Rect.fromLTWH(
              x0 + dx + l.left,
              y0 + bottom - h,
              l.width,
              h,
            );
            if (!rect.isFinite) continue;
            canvas.drawRRect(
              RRect.fromRectAndRadius(rect, Radius.circular(h / 4)),
              rect.top >= inked + 1 ? mixedLine : line,
            );
            inked = math.max(inked, rect.bottom);
          }
        case ImageItem(:final rect):
          final r = Rect.fromLTWH(
            x0 + rect.left,
            y0 + rect.top,
            rect.width,
            rect.height,
          );
          if (!r.isFinite || r.isEmpty) continue;
          canvas.drawRect(r, r.top >= inked + 1 ? mixedImage : image);
          inked = math.max(inked, r.bottom);
        case _:
          break;
      }
    }
  } finally {
    canvas.restore();
  }
}

void _generic(
  Canvas canvas,
  Rect strip,
  PagePaintContext theme,
  PageInsets margins,
  double lineHeight,
  TextDirection direction,
) {
  final left = strip.left + margins.left;
  final width = strip.width - margins.left - margins.right;
  // Sem altura de linha válida, a do corpo padrão; nunca menos de 4 px
  // (barras demais num quadro).
  final lh = lineHeight.isFinite && lineHeight >= 4 ? lineHeight : 24.0;
  if (!(width > 0) || !left.isFinite) return;
  final h = lh * kSkeletonBarFraction;
  final inset = (lh - h) / 2;
  // As barras genéricas nunca se tocam.
  final paint = _mixed(theme, kSkeletonLineAlpha);
  final end = strip.bottom - margins.bottom;
  var y = strip.top + margins.top;
  for (var i = 0; y + lh <= end + 0.01; i++, y += lh) {
    final w = i % kSkeletonGroup == kSkeletonGroup - 1
        ? width * kSkeletonShortFraction
        : width;
    final x = direction == TextDirection.rtl ? left + width - w : left;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y + inset, w, h),
        Radius.circular(h / 4),
      ),
      paint,
    );
  }
}
