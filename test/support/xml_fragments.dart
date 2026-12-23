import 'dart:math';

/// Pedaços de marcação, com o peso no doctype: as amostras reais quase não
/// têm subconjunto interno, e as mutações delas não chegam lá.
const List<String> _fragments = [
  '<!DOCTYPE x [', '<!DOCTYPE x', '<!DOCTYPE ', ' SYSTEM ', ' PUBLIC ', //
  '<!ELEMENT', '<!ATTLIST ', '<!ENTITY ', '<!NOTATION ', '%a;', '%',
  '[', ']', ']>', '>', '/>', '<', '"', "'", '" ', "' ", '=', '/', //
  '<!--', '-->', '--', '<![CDATA[', ']]>', '<?', '<?x ', '<?xml ', '?>', '?',
  '<b c="', "<b c='", '<b ', '</b', 'd=', ' ', '\n', 'a', ':', '1', '&', ';',
];

/// Uma sequência de até [max] pedaços sorteados por [random].
String randomMarkup(Random random, {required int max}) => [
  for (var n = 1 + random.nextInt(max); n > 0; n--)
    _fragments[random.nextInt(_fragments.length)],
].join();

/// Detalhes da leitura e da escrita que as amostras não exercem.
const List<String> xmlDetails = [
  // A quebra de linha fica como está em todo lugar.
  '<a b="1\r\n2\r3">x\r\ny\rz<![CDATA[x\r\ny\rz]]><!--\r\n--><?p \r\nq\r?></a>',
  // Entidade: decodificada em texto e atributo, crua no resto.
  '<a b="&amp;&eacute;&#65;&#x42;">&amp;&eacute;<![CDATA[&amp;&eacute;]]>'
      '<!--&amp;--><?p &amp;?></a>',
  "<!DOCTYPE a SYSTEM 'x'><a/>",
  "<!DOCTYPE a PUBLIC 'x' 'y>'><a/>",
  '<!DOCTYPE a [ ] ><a/>',
  '<!DOCTYPE a SYSTEM "x" []\r\n><a/>',
  '<!DOCTYPE a [<!-- ]> -->]><a/>',
  '<!DOCTYPE a [<?p ]> ?>]><a/>',
  '<!DOCTYPE a [<!ATTLIST a b CDATA "]>">]><a/>',
  "<!DOCTYPE a [<!ATTLIST a b CDATA ']>'>]><a/>",
  '<!DOCTYPE a [<!NOTATION n SYSTEM "]>">]><a/>',
  '<!DOCTYPE a [<!ELEMENT a "]>">]><a/>',
  // O escape do innerXml.
  '<a><b c="&quot;\'" d=\'"&apos;\' e="&quot;&apos;" f=\'&apos;&quot;\'/></a>',
  '<a><b c="\u007F\u0080\u0084\u0085\u0086\u009F\u000B\u000C\t"/>'
      '\u007F\u0080\u0084\u0085\u0086\u009F\u000B\u000C\t"\'&gt;</a>',
  '<a><b c="&#0;&#1;&#13;&#10;>]]>"/>&#0;&#1;&#13;&#10;]]&gt;</a>',
];
