/// Escolha do ponto de corte de página (spec §8.5): candidatos com
/// penalidades em bits e relaxamento em ordem fixa.
library;

/// Classe do ponto de corte.
enum BreakClass {
  /// Entre blocos (antes do primeiro conteúdo de um bloco, imagem ou
  /// tabela): a margem que encosta no corte é truncada.
  betweenBlocks,

  /// Entre duas linhas de um parágrafo.
  betweenLines,

  /// Quebra forçada (`break-before/after: page`...).
  forced,
}

/// Um ponto onde a página pode terminar: [y] na coordenada de fluxo e as
/// regras que o corte ali violaria ([penalty], em bits).
final class BreakCandidate {
  /// Cria o candidato.
  const BreakCandidate(this.y, this.kind, this.penalty);

  /// Menos linhas que `orphans` antes do corte, no parágrafo.
  static const int orphans = 1;

  /// Menos linhas que `widows` depois do corte, no parágrafo.
  static const int widows = 2;

  /// Título (`h1`–`h6`) seria o último bloco da página.
  static const int keepHeading = 4;

  /// Dentro de um bloco com `break-inside: avoid`.
  static const int avoidInside = 8;

  /// Antes de um bloco com `break-before: avoid`.
  static const int avoidBefore = 16;

  /// Depois de um bloco com `break-after: avoid`.
  static const int avoidAfter = 32;

  /// Onde a página terminaria.
  final double y;

  /// Classe do corte.
  final BreakClass kind;

  /// Regras violadas (bits acima); 0 = nenhuma.
  final int penalty;

  @override
  String toString() => 'BreakCandidate($y, ${kind.name}, $penalty)';
}

/// Folga do limite (arredondamento das alturas de linha).
const double _slack = 0.01;

/// Ordem de relaxamento: cada passo aceita também os bits do anterior.
const List<int> _relaxed = [
  0,
  BreakCandidate.orphans | BreakCandidate.widows,
  BreakCandidate.orphans | BreakCandidate.widows | BreakCandidate.keepHeading,
  BreakCandidate.orphans |
      BreakCandidate.widows |
      BreakCandidate.keepHeading |
      BreakCandidate.avoidBefore |
      BreakCandidate.avoidAfter,
  BreakCandidate.orphans |
      BreakCandidate.widows |
      BreakCandidate.keepHeading |
      BreakCandidate.avoidBefore |
      BreakCandidate.avoidAfter |
      BreakCandidate.avoidInside,
  // Último recurso: qualquer candidato que caiba.
  -1,
];

/// Escolhe onde cortar a página cujo conteúdo vai até [limit].
///
/// Uma quebra forçada até [limit] vence (a primeira). Senão, o último
/// candidato com `y ≤ limit + 0,01` e `penalty == 0`; sem ele, relaxa nesta
/// ordem: `orphans`/`widows` → `keepHeading` → `avoidBefore`/`avoidAfter`
/// → `avoidInside` (no último passo, qualquer candidato que caiba: a
/// última linha que cabe). Se nenhum cabe, aceita o primeiro (uma linha
/// além do limite, recortada — Revisão 1/2). Sem candidatos, devolve um
/// corte no próprio [limit].
BreakCandidate chooseBreak(List<BreakCandidate> candidates, double limit) {
  if (candidates.isEmpty) {
    return BreakCandidate(limit, BreakClass.betweenLines, 0);
  }
  final top = limit + _slack;
  for (final c in candidates) {
    if (c.kind == BreakClass.forced && c.y <= top) return c;
  }
  for (final allowed in _relaxed) {
    for (var i = candidates.length - 1; i >= 0; i--) {
      final c = candidates[i];
      if (c.y <= top && (c.penalty & ~allowed) == 0) return c;
    }
  }
  return candidates.first;
}
