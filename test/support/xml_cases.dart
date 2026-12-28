/// Casos que fixam a leitura do `package:xml` 6.6.1, a referência de
/// comportamento do leitor de XML do pacote: (nome, xml, erro).
///
/// O erro `null` é aceito; ≥ 0, recusado nesse deslocamento; −1, recusado sem
/// posição.
const List<(String, String, int?)> xmlCases = [
  // Recusados.
  ('fechamento trocado', '<a>\n<b>\n</a>', 8),
  ('fechamento trocado com CR', '<a>\r<b>\r\n</a>', 9), // linha 3, coluna 1
  ('fechamento trocado com CR CR', '<a>\r\r<b></a>', 8), // linha 3, coluna 4
  ('fechamento sem abertura', '</a>', 0),
  ('fechamento com atributo', '<a></a b>', 7),
  ('fechamento com nome inválido', '<a></1>', 5),
  ('sem fechamento', '<a>\n\n', 5),
  ('tag sem fim', '<a', 2),
  ('só <', '<', 1),
  ('nome inválido', '<1/>', 1),
  ('< no texto', '<a>1 < 2</a>', 6),
  ('aspas sem fim', '<a b="x>', 4),
  ('= sem valor', '<a b=>', 4),
  ('valor que não é nome', '<a b= 1>', 4),
  ('valor sem aspas com barra', '<a b=x/y>', 6),
  ('atributos colados', '<a b="1"c="2"/>', 8),
  ('vazio', '', 0),
  ('só texto', 'x', 1),
  ('duas raízes', '<a></a><b/>', 7),
  ('declaração repetida', '<?xml version="1.0"?><?xml version="1.0"?><a/>', 21),
  ('declaração depois da raiz', '<a/><?xml version="1.0"?>', 4),
  ('declaração depois do doctype', '<!DOCTYPE a><?xml version="1.0"?><a/>', 12),
  ('declaração sem ?>', '<?xml version="1.0"><a/>', 19),
  ('declaração dentro de elemento', '<a><?xml version="1.0"?></a>', -1),
  ('doctype dentro de elemento', '<a>\n<!DOCTYPE a></a>', -1),
  ('doctype repetido', '<!DOCTYPE a><!DOCTYPE a><a/>', 12),
  ('doctype depois da raiz', '<a/><!DOCTYPE a>', 4),
  ('doctype em minúsculas', '<!doctype a><a/>', 1),
  ('doctype sem nome', '<!DOCTYPE><a/>', 9),
  ('PUBLIC sem o de sistema', '<!DOCTYPE a PUBLIC "x"><a/>', 12),
  ('SYSTEM sem valor', '<!DOCTYPE a SYSTEM ><a/>', 12),
  ('subconjunto sem ]', '<!DOCTYPE a [<!ENTITY x "y"><a/>', 12),
  (
    'declaração do subconjunto leva o ]>',
    '<!DOCTYPE a [<!ELEMENT "<!-- ]><a/>',
    12,
  ),
  ('comentário sem fim', '<a><!-- x</a>', 7),
  ('CDATA sem fim', '<a><![CDATA[x</a>', 12),
  ('PI sem fim', '<a><?p x</a>', 6),
  ('PI com alvo inválido', '<a><?1 ?></a>', 5),
  // Aceitos, vários fora da norma.
  ('atributo duplicado', '<a b="1" b="2"/>', null),
  ('< em valor', '<a b="<"/>', null),
  ('atributo sem valor', '<a b/>', null),
  ('valor sem aspas que é nome', '<a b=x c = y/>', null),
  ('texto e CDATA fora da raiz', 'x<![CDATA[z]]><a/>y', null),
  (
    'U+FEFF e comentário antes da declaração',
    ' \u{FEFF}<!--c--><?xml version="1.0"?><a/>',
    null,
  ),
  ('declaração inválida vale como PI', '<?xml version=1.0?><a/>', null),
  ('PI xml inválida dentro de elemento', '<a><?xml version=1.0?></a>', null),
  ('xml-stylesheet', '<?xml-stylesheet href="x"?><a/>', null),
  ('declaração vazia', '<?xml?><a/>', null),
  (
    '] e > em valor do subconjunto',
    '<!DOCTYPE a [<!ENTITY x "]>">]><a>&x;</a>',
    null,
  ),
  ('subconjunto com restos', '<!DOCTYPE a [%x; "<!-- ]><a/>', null),
  (
    'controles, NUL e entidades inválidas',
    '<a>\u0001\u0000&zz;&#xFFFFFFFF;&#x;&#0;&#xD800;&;&</a>',
    null,
  ),
  ('prefixo não declarado', '<p:a><:b/><c:/><d:e:f/></p:a>', null),
  ('espaço Unicode na tag', '<a\u00A0b="1"\u0085\u2003/>', null),
  (
    'namespaces',
    '<a xmlns="u" b="1" xmlns:p="v" p:c="2" xml:lang="x">'
        '<p:d xmlns:p="" e="3"/></a>',
    null,
  ),
  (
    'innerXml',
    '<a><i></i><br/><b x=\'"q"\' y="\r\n\t\'<">]]>\u0085\u0007'
        '&amp;</b><?p  z ?><?q?><!--c--><![CDATA[<]]></a>',
    null,
  ),
  ('CRLF no texto', '<a>x\r\ny</a>', null),
  (
    'entidade e CRLF em CDATA, comentário e PI ficam literais',
    '<a><![CDATA[&amp;\r\n]]><!--&amp;--><?p &amp;?></a>',
    null,
  ),
  (
    'entidades e controles nos dois tipos de aspas',
    '<r><a b="&quot;&amp;\u007f\u000b" c=\'"&apos;\'>\u007f\u000b</a></r>',
    null,
  ),
  ('SYSTEM com aspas simples', "<!DOCTYPE a SYSTEM 'x'><a/>", null),
  ('subconjunto vazio e espaço', '<!DOCTYPE a [] ><a/>', null),
  (']> em comentário do subconjunto', '<!DOCTYPE a [<!-- ]> -->]><a/>', null),
  (']> em PI do subconjunto', '<!DOCTYPE a [<?p ]> ?>]><a/>', null),
  (
    ']> em valor de ATTLIST',
    '<!DOCTYPE a [<!ATTLIST a b CDATA "]>">]><a/>',
    null,
  ),
  (
    ']> em valor de NOTATION',
    '<!DOCTYPE a [<!NOTATION n SYSTEM "]>">]><a/>',
    null,
  ),
  // Com `>` antes do `]>`: quem não lê as aspas da declaração a fecha ali, e
  // o resto vira texto.
  ('>]> em valor de ELEMENT', '<!DOCTYPE a [<!ELEMENT a ">]>">]><a/>', null),
  (
    '>]> em valor de ATTLIST',
    '<!DOCTYPE a [<!ATTLIST a b CDATA ">]>">]><a/>',
    null,
  ),
  ('>]> em valor de ENTITY', '<!DOCTYPE a [<!ENTITY x ">]>">]><a/>', null),
  (
    '>]> em valor de NOTATION',
    '<!DOCTYPE a [<!NOTATION n SYSTEM ">]>">]><a/>',
    null,
  ),
];

/// Entradas patológicas de tamanho n para o modo tolerante.
final Map<String, String Function(int)> tolerantPathological = {
  'comentários sem fim': (n) => '<a>${'<!--x' * n}',
  'CDATA sem fim': (n) => '<a>${'<![CDATA[x' * n}',
  'instruções sem fim': (n) => '<a>${'<?x' * n}',
  'doctypes sem fim': (n) => '<a>${'<!DOCTYPE x ' * n}',
  'doctypes com subconjunto sem fim': (n) => '<a>${'<!DOCTYPE x [' * n}',
  '"<" no texto': (n) => '<a>${'1 < 2 ' * n}</a>',
  'tags sem aspas': (n) => '<a>${'<b x=1>' * n}',
  'aspas sem fechamento': (n) => '<a>${'<b x="' * n}${"<b y='" * n}',
  '"<" no valor de tag sem fim': (n) => '<a>${'<a x="<a" ' * n}',
  'fechamentos sem par sob pilha funda': (n) => '${'<a>' * n}${'</z>' * n}',
  'fechamentos com caixa trocada sob pilha funda': (n) =>
      '${'<a>' * n}${'</A>' * n}',
  'doctypes com "]" e sem ">" depois': (n) =>
      '<a>${'<!DOCTYPE [>' * n}]${'x' * n}',
};

/// Cada abertura repetida [n] vezes dentro de cada trecho que o preparo
/// trata como conteúdo.
Iterable<MapEntry<String, String>> tolerantCrossProduct(int n) sync* {
  const openings = [
    '<!--',
    '<![CDATA[',
    '<?x ',
    '<!DOCTYPE x [',
    '<a b="',
    "<a b='",
    '</a',
    '<!DOCTYPE [>',
  ];
  const wrappers = {
    'instrução inválida': ('<?! ', ' ?>'),
    'valor de tag que não fecha': ('<a b="', '"<'),
    'comentário': ('<!--', '-->'),
    'CDATA': ('<![CDATA[', ']]>'),
    'doctype com "]" e sem ">" depois': ('<!DOCTYPE [', ']'),
  };
  for (final MapEntry(key: where, value: (open, close)) in wrappers.entries) {
    for (final opening in openings) {
      yield MapEntry('$opening em $where', '<r>$open${opening * n}$close</r>');
    }
  }
}
