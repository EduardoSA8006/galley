/// A largura da vista da tabela ampliada.
library;

import 'dart:math' as math;

import 'package:meta/meta.dart';

/// Quantas páginas de largura a vista usa, no máximo, para um parágrafo não
/// quebrar linha: a tabela só passa disso se uma palavra não couber.
const double _kMaxPages = 2.5;

/// A largura da vista de uma tabela que pede entre [min] (nenhuma palavra
/// parte) e [max] (nenhuma linha quebra) px, num leitor com páginas de [page]
/// px e, entre as margens, [area] px de texto. Nunca menos que a área de texto,
/// para que a tabela que cabe na página caiba na tela também com uma folga em
/// volta; nem mais que [maxConstraint], o que o contêiner do app permite.
@internal
double tableViewWidth({
  required double page,
  required double area,
  required double min,
  required double max,
  double maxConstraint = double.infinity,
}) => math.min(
  maxConstraint,
  math.max(area, math.min(max, math.max(min, _kMaxPages * page))),
);
