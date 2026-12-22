// Segmentação de frases por regras (Task 3 da 7b): terminadores,
// fechamentos, abreviações por idioma e partição das frases longas.
import 'package:flutter_test/flutter_test.dart';
import 'package:galley/src/features/reading/domain/sentences.dart';

/// Laço de [nextSentence] devolvendo as substrings.
List<String> segment(
  String s,
  String? lang, {
  int maxChars = kMaxSentenceChars,
  bool Function(int offset)? isCloser,
}) => [
  for (final r in ranges(s, lang, maxChars: maxChars, isCloser: isCloser))
    s.substring(r.start, r.end),
];

List<({int start, int end})> ranges(
  String s,
  String? lang, {
  int maxChars = kMaxSentenceChars,
  bool Function(int offset)? isCloser,
}) {
  final out = <({int start, int end})>[];
  var from = 0;
  while (true) {
    final r = nextSentence(
      s,
      from,
      language: lang,
      maxChars: maxChars,
      isCloser: isCloser,
    );
    if (r == null) return out;
    expect(r.end, greaterThan(r.start));
    expect(r.start, greaterThanOrEqualTo(from));
    out.add(r);
    from = r.end;
  }
}

void main() {
  group('pt', () {
    test('abreviação não quebra', () {
      expect(segment('O Sr. Silva chegou. Ela saiu.', 'pt'), [
        'O Sr. Silva chegou.',
        'Ela saiu.',
      ]);
    });

    test('números e ordinais não quebram', () {
      final s = segment('Pi vale 3.14 e pronto. O 1.º lugar ficou. Fim.', 'pt');
      expect(s, hasLength(3));
      expect(s.first, 'Pi vale 3.14 e pronto.');
      expect(s[1], 'O 1.º lugar ficou.');
    });

    test('reticências seguidas de minúscula não quebram', () {
      expect(segment('Ele hesitou… e foi. Depois… Nada.', 'pt'), [
        'Ele hesitou… e foi.',
        'Depois…',
        'Nada.',
      ]);
    });

    test('reticências de três pontos', () {
      expect(segment('Ele hesitou... e foi. Depois... Nada.', 'pt-BR'), [
        'Ele hesitou... e foi.',
        'Depois...',
        'Nada.',
      ]);
    });
  });

  test('iniciais', () {
    expect(segment('J. R. R. Tolkien escreveu. Fim.', 'pt'), hasLength(2));
  });

  group('por idioma', () {
    test('en', () {
      expect(
        segment('I like fruit, e.g. apples. Next one.', 'en'),
        hasLength(2),
      );
    });
    test('de', () {
      expect(segment('Nr. 5 ist da. Gut.', 'de'), hasLength(2));
    });
    test('fr', () {
      expect(segment('M. Dupont est là. Oui.', 'fr'), hasLength(2));
    });
    test('es', () {
      expect(segment('La Dra. Ruiz llegó. Bien.', 'es'), hasLength(2));
    });
    test('subtag regional usa a lista do idioma', () {
      expect(segment('I like fruit, e.g. apples. Next.', 'en-US'), [
        'I like fruit, e.g. apples.',
        'Next.',
      ]);
    });
  });

  group('fechamentos', () {
    test('aspas', () {
      expect(segment('“Vem!” Ela veio.', 'pt'), ['“Vem!”', 'Ela veio.']);
    });
    test('parênteses', () {
      expect(segment('(Assim foi.) Depois.', 'pt'), [
        '(Assim foi.)',
        'Depois.',
      ]);
    });
    test('isCloser (chamada de nota)', () {
      const s = 'secou.1 Fim.';
      expect(segment(s, 'pt', isCloser: (o) => s[o] == '1'), [
        'secou.1',
        'Fim.',
      ]);
      expect(segment(s, 'pt'), hasLength(1));
    });
  });

  group('minúscula depois do terminador não encerra', () {
    for (final (s, lang) in [
      ('— Olá! — disse ele.', 'pt'),
      ('"Olá!" disse ela.', 'pt'),
      ('“Olá!” disse ela.', 'pt'),
      ('— Vamos? — perguntou.', 'pt'),
      ('— Vamos?! – perguntou.', 'pt'),
      ('— Não sei... — disse ele.', 'pt'),
      ('Arroz, feijão etc. e depois café.', 'pt'),
      ('Arroz (e feijão etc.) e depois café.', 'pt'),
      ('Parou. “então era isso”, pensou.', 'pt'),
      ('Parou. "então era isso", pensou.', 'pt'),
      ('—¡Hola! —dijo él.', 'es'),
      ('« Bonjour\u00A0! » dit-il.', 'fr'),
      ('Fruit, etc. and more.', 'en'),
      ('— Привет! — сказал он.', 'ru'),
      ('— Γεια! — είπε.', 'el'),
      ('― Olá! ― disse ele.', 'pt'),
      ('- Olá! - disse ele.', 'pt'),
    ]) {
      test(s, () => expect(segment(s, lang), [s]));
    }

    test('maiúscula, dígito e abertura de parêntese continuam quebrando', () {
      expect(segment('— Olá! — Ele saiu.', 'pt'), ['— Olá!', '— Ele saiu.']);
      expect(segment('"Olá!" Ela saiu.', 'pt'), ['"Olá!"', 'Ela saiu.']);
      expect(segment('Fim. “Vem”, disse.', 'pt'), ['Fim.', '“Vem”, disse.']);
      expect(segment('Saiu. 10 dias depois.', 'pt'), hasLength(2));
      expect(segment('Saiu. (e voltou.)', 'pt'), hasLength(2));
      expect(segment('Saiu! —', 'pt'), hasLength(2));
    });

    test('hífen só é pulado antes de branco', () {
      expect(segment('- Olá! - Ele saiu.', 'pt'), ['- Olá!', '- Ele saiu.']);
      expect(segment('Olá! -disse ele.', 'pt'), ['Olá!', '-disse ele.']);
      expect(segment('Olá! -', 'pt'), ['Olá!', '-']);
      expect(segment('Olá! -\ndisse ele.', 'pt'), hasLength(3));
    });

    test('quebra de linha encerra sempre', () {
      for (final s in ['— Olá!\n— disse ele.', '— Olá! —\ndisse ele.']) {
        expect(segment(s, 'pt'), hasLength(greaterThan(1)), reason: s);
      }
      expect(segment('Olá! \n disse ele.', 'pt'), ['Olá!', 'disse ele.']);
    });

    test('só em escritas com caixa', () {
      expect(segment('שלום! — אמר.', 'he'), hasLength(2));
      // O georgiano tem maiúsculas no Unicode, mas o texto comum não as usa.
      expect(segment('გამარჯობა. კარგად.', 'ka'), hasLength(2));
      expect(segment('გამარჯობა… კარგად.', 'ka'), hasLength(2));
    });

    test('CJK, árabe e armênio encerram mesmo antes de minúscula', () {
      expect(segment('本当！ ok です。', 'ja'), ['本当！', 'ok です。']);
      expect(segment('本当。ok', 'ja'), ['本当。', 'ok']);
      expect(segment('نعم؟ ok', 'ar'), hasLength(2));
      expect(segment('Բարև։ ինչպես ես։', 'hy'), hasLength(2));
    });

    test('depois da chamada de nota', () {
      const s = '— Olá!1 — disse ele. Fim.';
      expect(segment(s, 'pt', isCloser: (o) => s[o] == '1'), [
        '— Olá!1 — disse ele.',
        'Fim.',
      ]);
    });
  });

  group('limite com a olhada à frente', () {
    test('frases juntadas continuam partidas em maxChars', () {
      final s = 'sim! ' * 400;
      final parts = segment(s, 'pt');
      expect(parts.every((p) => p.length <= kMaxSentenceChars), isTrue);
      expect(parts.join(' '), s.trim());
      expect(parts.length, inInclusiveRange(7, 14));
    });

    group('frase juntada que passa de maxChars é partida no terminador', () {
      test('fala longa e aposto do narrador', () {
        final speech = '— ${'Vem, ' * 50}manhã!';
        expect(speech.length, 258);
        const rest =
            '— disse ele enquanto fechava a porta da cozinha, sem pressa.';
        expect(segment('$speech $rest', 'pt'), [speech, rest]);
      });

      test('os fechamentos ficam com a fala', () {
        final speech = '"${'vem; ' * 50}já!"';
        final rest = 'disse ela${', e foi' * 12}.';
        expect(segment('$speech $rest', 'pt'), [speech, rest]);
      });

      test('texto só com minúsculas corta no último ponto da janela', () {
        final s = List.filled(20, 'ele veio ontem, sim. ela saiu').join(', ');
        final parts = segment(s, 'pt');
        expect(parts.length, greaterThan(1));
        for (final p in parts.take(parts.length - 1)) {
          expect(p, endsWith('sim.'));
          expect(p.length, inInclusiveRange(150, 300));
        }
        expect(parts.join(' '), s);
      });

      // A vírgula na janela atrairia o corte se o terminador não valesse.
      test('começo da janela: terminador em 150', () {
        final head = '${'a' * 149}!';
        final s = '$head e, ${'b' * 400}';
        expect(segment(s, 'pt').first, head);
      });

      test('fim da janela: terminador em 298', () {
        // O último que ainda junta: a minúscula é a unidade 299, dentro de
        // maxChars.
        final head = '${'a' * 200},${'a' * 96}!';
        expect(head.length, 298);
        expect(segment('$head e${'b' * 400}', 'pt').first, head);
      });

      test('terminador em 300: a minúscula não cabe, quebra nele', () {
        final head = '${'a' * 200},${'a' * 98}!';
        expect(head.length, 300);
        expect(segment('$head e${'b' * 400}', 'pt').first, head);
      });

      test('terminador antes da janela não conta', () {
        final s = '${'a' * 148}! ${'b' * 100}, ${'c' * 200}';
        expect(segment(s, 'pt').first, '${'a' * 148}! ${'b' * 100},');
      });

      for (final (name, tail) in [
        ('terminadores', '.' * 400),
        ('fechamentos', '.${'"' * 400}'),
      ]) {
        test('sequência de $name além do limite', () {
          final head = '${'a' * 180},${'a' * 18}!';
          final s = '$head ${'b' * 90}$tail';
          expect(segment(s, 'pt').first, head);
        });
      }
    });

    test('minúscula além de maxChars não junta: quebra no terminador', () {
      final s = '${'a' * 200}! ${'— ' * 60}disse.';
      expect(segment(s, 'pt').first, '${'a' * 200}!');
    });

    test('sequências adversariais: nada se perde, tudo cabe no limite', () {
      for (final s in [
        '.' * 200000,
        '!${'"' * 200000}',
        '! ${'— ' * 100000}a',
        '! — ' * 50000,
        '.${' ' * 200000}a',
        '．' * 200000,
      ]) {
        final parts = segment(s, 'pt');
        expect(parts.every((p) => p.length <= kMaxSentenceChars), isTrue);
        expect(
          parts.join().replaceAll(' ', '').length,
          s.replaceAll(' ', '').length,
        );
      }
    });

    test('os fechamentos são olhados só até o limite', () {
      var calls = 0;
      final s = '.${'1' * 60000}';
      segment(
        s,
        'pt',
        isCloser: (_) {
          calls++;
          return true;
        },
      );
      expect(calls, lessThanOrEqualTo(kMaxSentenceChars + 1));
    });
  });

  group('outros terminadores', () {
    test('danda e danda dupla', () {
      expect(segment('वह गया। वह आया॥ अंत।', 'hi'), [
        'वह गया।',
        'वह आया॥',
        'अंत।',
      ]);
      // O número do verso fica com o verso.
      expect(segment('अंत॥१॥ वह आया।', 'hi'), ['अंत॥१॥', 'वह आया।']);
    });
    test('armênio, sem quebrar a hora', () {
      expect(segment('Բարև։ Ժամը 10։30 է։', 'hy'), ['Բարև։', 'Ժամը 10։30 է։']);
    });
    test('ponto de largura inteira e de meia largura', () {
      expect(segment('晴れ．雨だ．', 'ja'), ['晴れ．', '雨だ．']);
      expect(segment('ﾊﾚ｡ｱﾒ｡', 'ja'), ['ﾊﾚ｡', 'ｱﾒ｡']);
      expect(segment('「晴れ．」雨だ｡', 'ja'), ['「晴れ．」', '雨だ｡']);
    });
    test('ponto de largura inteira entre dígitos não quebra', () {
      expect(segment('円周率は３．１４だ．次', 'ja'), ['円周率は３．１４だ．', '次']);
      expect(segment('円周率は3．14だ．次', 'ja'), ['円周率は3．14だ．', '次']);
    });
    test('número de item com ponto de largura inteira não encerra', () {
      expect(segment('１．はじめに', 'ja'), ['１．はじめに']);
      expect(segment('12．はじめに．次', 'ja'), ['12．はじめに．', '次']);
      expect(segment('終わり．１０． 次へ．', 'ja'), ['終わり．', '１０． 次へ．']);
      expect(segment('第１．次', 'ja'), ['第１．', '次']);
      expect(segment('１．\n次', 'ja'), ['１．', '次']);
      expect(segment('1. Introdução', 'pt'), ['1.', 'Introdução']);
    });
    test('iniciais e reticências de largura inteira não quebram', () {
      expect(segment('著者はＪ．Ｋ．ローリングだ．次', 'ja'), ['著者はＪ．Ｋ．ローリングだ．', '次']);
      expect(segment('ＮＨＫ．次', 'ja'), ['ＮＨＫ．', '次']);
      expect(segment('そう．．．だね．次', 'ja'), ['そう．．．だね．', '次']);
    });
    test('ponto do meio não é terminador', () {
      expect(segment('ジョン・スミス', 'ja'), hasLength(1));
      expect(segment('ｼﾞｮﾝ･ｽﾐｽ', 'ja'), hasLength(1));
    });
  });

  group('abreviações novas', () {
    for (final s in [
      'Foi no séc. XIX que mudou.',
      'Foi no sec. XIX que mudou.',
      'Veja a p. 12 do livro.',
      'Veja as pp. 12 e 13 do livro.',
      'Mora no n. 5 da rua.',
      'Mora na av. Paulista agora.',
      'Está na col. 3 da tabela.',
      'Saiu na 2ª ed. Atlas do livro.',
    ]) {
      test(s, () => expect(segment(s, 'pt'), [s]));
    }
    test('av: em pt e sem idioma, não em idioma declarado sem lista', () {
      const pt = 'Mora na av. Paulista agora.';
      for (final lang in ['pt-BR', null, '', 'und']) {
        expect(segment(pt, lang), [pt], reason: '$lang');
      }
      for (final lang in ['sv', 'nb-NO']) {
        expect(segment('Han stängde av. Sedan gick han.', lang), [
          'Han stängde av.',
          'Sedan gick han.',
        ], reason: lang);
        // As outras continuam valendo pela união.
        expect(segment('Se p. 12 i boken.', lang), hasLength(1));
        expect(segment('Dr. Berg kom.', lang), hasLength(1));
      }
    });
    test('approx em inglês', () {
      const s = 'It weighs approx. 5 kg today.';
      expect(segment(s, 'en'), [s]);
    });
    test('etc. e ex. antes de maiúscula encerram', () {
      for (final lang in ['pt', 'en', null]) {
        expect(segment('Arroz, etc. Depois saiu.', lang), hasLength(2));
        expect(segment('Vi meu ex. Ele sorriu.', lang), hasLength(2));
      }
    });
  });

  group('aspas de fechamento por idioma', () {
    for (final (s, lang, expected) in [
      ("'Hello.' She left.", 'en', ["'Hello.'", 'She left.']),
      ('„Hallo.“ Er ging.', 'de', ['„Hallo.“', 'Er ging.']),
      ('‚Hallo.‘ Er ging.', 'de', ['‚Hallo.‘', 'Er ging.']),
      ('»Hallo.« Er ging.', 'de', ['»Hallo.«', 'Er ging.']),
      ('« Bonjour. » Il partit.', 'fr', ['« Bonjour. »', 'Il partit.']),
      (
        '«\u00A0Bonjour\u00A0!\u00A0» Il partit.',
        'fr',
        ['«\u00A0Bonjour\u00A0!\u00A0»', 'Il partit.'],
      ),
    ]) {
      test('$lang: $s', () => expect(segment(s, lang), expected));
    }
  });

  group('títulos que não encerram', () {
    for (final (s, lang) in [
      ('Capt. Ahab came aboard.', 'en'),
      ('Rev. Smith spoke.', 'en'),
      ('Gen. Grant won.', 'en'),
      ('Climb Mt. Everest today.', 'en'),
      ('O Cel. Aureliano voltou.', 'pt'),
    ]) {
      test('$lang: $s', () => expect(segment(s, lang), [s]));
    }
  });

  test('No. só é abreviação antes de número', () {
    expect(segment('"No." He left.', 'en'), ['"No."', 'He left.']);
    expect(segment('No. He left.', 'en'), ['No.', 'He left.']);
    // Controle: o número continua junto.
    expect(segment('Room No. 5 is free.', 'en'), ['Room No. 5 is free.']);
  });

  test('chamada de nota em dígito comum depois de número', () {
    const s = 'Foi em 1990.1 Depois.';
    final call = s.indexOf('.1') + 1;
    expect(segment(s, 'pt', isCloser: (o) => o == call), [
      'Foi em 1990.1',
      'Depois.',
    ]);
    // Controle: sem a chamada, é um número decimal.
    expect(segment(s, 'pt'), [s]);
  });

  test('numeração composta de largura inteira não encerra', () {
    expect(segment('１．２．はじめに。次', 'ja'), ['１．２．はじめに。', '次']);
  });

  group('regressões das aspas', () {
    for (final (s, lang, expected) in [
      ('Er ging. »Hallo.«', 'de', ['Er ging.', '»Hallo.«']),
      ("He left. 'Why?'", 'en', ['He left.', "'Why?'"]),
      ('Ela saiu. “Vem.”', 'pt', ['Ela saiu.', '“Vem.”']),
      ('Il partit. « Viens. »', 'fr', ['Il partit.', '« Viens. »']),
      ('« Bonjour ! » dit-il.', 'fr', ['« Bonjour ! » dit-il.']),
      ('Custa 3.14 hoje.', 'pt', ['Custa 3.14 hoje.']),
      ("'Hello!' she said.", 'en', ["'Hello!' she said."]),
      ('„Hallo!“ sagte er.', 'de', ['„Hallo!“ sagte er.']),
      // Aspas aninhadas: a reta seguida de outro fechamento também fecha.
      ('"He said \'No.\'" She left.', 'en', ['"He said \'No.\'"', 'She left.']),
      // U+202F, o espaço fino da tipografia francesa.
      (
        '«\u202FViens.\u202F» Il partit.',
        'fr',
        ['«\u202FViens.\u202F»', 'Il partit.'],
      ),
      ('« Un. » « Deux. »', 'fr', ['« Un. »', '« Deux. »']),
      // Colada ao ponto, mas abrindo (falta o branco): não é fechamento.
      ('Ela saiu.“Vem.” Fim.', 'pt', ['Ela saiu.“Vem.”', 'Fim.']),
      (
        'Il partit.«\u00A0Viens.\u00A0» Fin.',
        'fr',
        ['Il partit.«\u00A0Viens.\u00A0»', 'Fin.'],
      ),
      // A quebra de linha separa a aspa do terminador.
      ('Il partit.\n» Fin.', 'fr', ['Il partit.', '» Fin.']),
    ]) {
      test('$lang: $s', () => expect(segment(s, lang), expected));
    }

    test('chamada de nota depois da aspa', () {
      for (final (s, first) in [
        ("'Hello.'1 She left.", "'Hello.'1"),
        ('« Viens. »1 Il partit.', '« Viens. »1'),
      ]) {
        expect(segment(s, 'fr', isCloser: (o) => s[o] == '1').first, first);
      }
    });

    test('aspa além de maxChars não muda o corte', () {
      final head = '${'a' * 200},${'a' * 98}.';
      expect(head.length, 300);
      expect(segment('$head » Fin.', 'fr').first, head);
      for (final q in ["'", '“', '«', '\u00A0»']) {
        final parts = segment('${'a' * 298}.${q * 400} Fim.', 'pt');
        expect(parts.every((p) => p.length <= kMaxSentenceChars), isTrue);
      }
    });
  });

  group('títulos e página: alcance das abreviações novas', () {
    for (final (s, lang) in [
      ('Lt. Dan ran.', 'en'),
      ('Col. Mustard did it.', 'en-GB'),
      ('Sgt. Pepper played.', 'en'),
      ('See p. 12 of the book.', 'en'),
      ('O Gen. Osório venceu.', 'pt-BR'),
    ]) {
      test('$lang: $s', () => expect(segment(s, lang), [s]));
    }

    test('sem idioma valem todas', () {
      for (final w in 'Capt Rev Gen Lt Col Mt Sgt Cel'.split(' ')) {
        for (final lang in [null, '', 'und']) {
          expect(segment('$w. Ahab.', lang), hasLength(1), reason: '$w $lang');
        }
      }
    });

    test('não valem em outro idioma, com ou sem lista', () {
      for (final w in 'Capt Rev Gen Lt Col Mt Sgt Cel'.split(' ')) {
        for (final lang in ['sv', 'it', 'nl', 'de', 'fr', 'es']) {
          expect(segment('$w. Ahab.', lang), hasLength(2), reason: '$w $lang');
        }
      }
      expect(segment('O Capt. Ahab.', 'pt'), hasLength(2));
      expect(segment('The Cel. Ahab.', 'en'), hasLength(2));
    });

    test('p. m. e a.m./p.m. ainda encerram antes de maiúscula', () {
      expect(segment('He came at 5 p. m. She left.', 'en'), [
        'He came at 5 p. m.',
        'She left.',
      ]);
      expect(segment('He came at 5 p.m. She left.', 'en'), [
        'He came at 5 p.m.',
        'She left.',
      ]);
    });

    test('só a palavra exata: minúscula ou palavra maior encerra', () {
      for (final s in [
        'He crossed the col. She left.',
        'It was the last rev. She left.',
        'He asked for help. She left.',
        'They met the General. She left.',
      ]) {
        expect(segment(s, 'en'), hasLength(2), reason: s);
      }
    });

    // Custo aceito, como já era com `Jr.` e `Dr.`: no fim da frase, o título
    // junta a seguinte.
    test('título no fim da frase junta a próxima', () {
      for (final s in [
        'He wrote to the Col. She left.',
        'He wrote to the Dr. She left.',
      ]) {
        expect(segment(s, 'en'), [s]);
      }
      expect(segment('He wrote to the Col.\nShe left.', 'en'), hasLength(2));
      expect(segment('Was he a Col.? She left.', 'en'), hasLength(2));
    });
  });

  test('No.: dígito em outra linha, NBSP e sem idioma', () {
    for (final lang in ['en', null, 'sv']) {
      expect(segment('See No.\u00A05 now.', lang), hasLength(1));
      expect(segment('No. He left.', lang), hasLength(2));
    }
    expect(segment('No.\n5 men left.', 'en'), ['No.', '5 men left.']);
    expect(segment('He said No.', 'en'), ['He said No.']);
  });

  test('chamada de nota depois de número: ordinal e largura inteira', () {
    const ord = 'Foi o 1.ª Depois.';
    expect(segment(ord, 'pt', isCloser: (o) => ord[o] == 'ª'), [
      'Foi o 1.ª',
      'Depois.',
    ]);
    expect(segment(ord, 'pt'), [ord]);
    const wide = '第１９９０．1 次';
    expect(segment(wide, 'ja', isCloser: (o) => wide[o] == '1'), [
      '第１９９０．1',
      '次',
    ]);
    // A chamada não desfaz a abreviação.
    const sr = 'O Sr.1 Silva chegou.';
    expect(segment(sr, 'pt', isCloser: (o) => sr[o] == '1'), [sr]);
  });

  test('numeração composta: três níveis, e só com dígito entre os pontos', () {
    expect(segment('1．2．3．はじめに。', 'ja'), ['1．2．3．はじめに。']);
    expect(segment('第１．２．次', 'ja'), ['第１．２．', '次']);
  });

  group('» depois de espaço e pontuação', () {
    for (final (s, lang, expected) in [
      for (final sp in [' ', '\u00A0', '\u202F']) ...[
        ('« Viens !$sp», dit-il.', 'fr', ['« Viens !$sp», dit-il.']),
        ('« Viens !$sp», dit Paul.', 'fr', ['« Viens !$sp», dit Paul.']),
        (
          'Il dit « Viens !$sp». Il partit.',
          'fr',
          ['Il dit « Viens !$sp».', 'Il partit.'],
        ),
        ('« Viens !$sp»; Paul vint.', 'fr', ['« Viens !$sp»; Paul vint.']),
        // Sem branco depois da pontuação, o `»` abre.
        ('Er ging.$sp»... Ja.«', 'de', ['Er ging.', '»...', 'Ja.«']),
        ('Er ging.$sp»,Ja.«', 'de', ['Er ging.', '»,Ja.«']),
      ],
      ('Il dit « Viens ! ».', 'fr', ['Il dit « Viens ! ».']),
      ('« 好！ », dit Paul.', 'fr', ['« 好！ », dit Paul.']),
    ]) {
      test('$lang: $s', () => expect(segment(s, lang), expected));
    }
  });

  test('No. antes de # e de numeral romano', () {
    for (final s in [
      'Symphony No. IV was played.',
      'See No. XLII, please.',
      'Room No. #5 is free.',
      'It was No. IX.',
      'Symphony No. V was played.',
      'It was No. X.',
    ]) {
      expect(segment(s, 'en'), [s]);
    }
    for (final s in [
      'No. I left.',
      "No. I'll go.",
      'No. Vi left.',
      'No. Xavier left.',
      'No. Vera left.',
      'No. IVa left.',
      'No. Mild rain fell.',
    ]) {
      expect(segment(s, 'en'), hasLength(2), reason: s);
    }
    // A olhada para no limite da frase.
    expect(segment('No.${' ' * 100000}5 men.', 'en'), ['No.', '5 men.']);
  });

  test('rótulo de nota com ponto não corta a frase', () {
    for (final (s, label) in [
      ('Silva1.2 Paulo concorda.', '1.2'),
      ('Silva１．２ Paulo concorda.', '１．２'),
      ('Silva1.ª Paulo concorda.', '1.ª'),
    ]) {
      final at = s.indexOf(label);
      bool call(int o) => o >= at && o < at + label.length;
      expect(segment(s, 'pt', isCloser: call), [s]);
    }
    // Depois do ponto da frase, o rótulo inteiro fica com ela.
    const s = 'Em 1990.1.2 Paulo concorda.';
    expect(segment(s, 'pt', isCloser: (o) => o >= 8 && o < 11), [
      'Em 1990.1.2',
      'Paulo concorda.',
    ]);
  });

  test('vizinhos em CJK: aspa que abre e dois pontos largos', () {
    expect(segment('他走了。“好。”', 'zh'), ['他走了。', '“好。”']);
    expect(segment('１．．２．', 'ja'), ['１．．２．']);
    expect(segment('１．．２．次', 'ja'), ['１．．２．', '次']);
  });

  test('CJK quebra sem branco', () {
    expect(segment('今日は晴れ。明日は雨！本当？', 'ja'), ['今日は晴れ。', '明日は雨！', '本当？']);
  });

  test('árabe', () {
    expect(segment('هل أنت هنا؟ نعم۔ حسنا.', 'ar'), hasLength(3));
  });

  test('hebraico', () {
    expect(segment('שלום. מה נשמע?', 'he'), hasLength(2));
  });

  group('quebras e brancos', () {
    test('linha sempre quebra', () {
      expect(segment('Linha um\nLinha dois', 'pt'), ['Linha um', 'Linha dois']);
    });
    test('brancos iniciais e finais ficam de fora; null no fim', () {
      const s = '  \n Olá.   \n  ';
      expect(ranges(s, 'pt'), [(start: 4, end: 8)]);
      expect(nextSentence(s, 8), isNull);
      expect(nextSentence('', 0), isNull);
    });
  });

  group('partição', () {
    test('corta na última vírgula da janela', () {
      final s = 'palavra, ' * 40;
      expect(s.length, 360);
      final first = segment(s, 'pt').first;
      expect(first.length, inInclusiveRange(150, 300));
      expect(first, endsWith(','));
    });

    test('separador fora da janela não conta', () {
      final s = 'a; ${'b' * 400}';
      final first = ranges(s, 'pt').first;
      expect(first.end, isNot(2));
      expect(first, (start: 0, end: 300));
    });

    test('CJK sem separador corta em maxChars', () {
      final s = '漢' * 400;
      expect(ranges(s, 'zh'), [(start: 0, end: 300), (start: 300, end: 400)]);
    });

    test('não corta par substituto', () {
      final s = '${'a' * 299}\u{20000}${'a' * 100}';
      expect(s.codeUnitAt(299), 0xD840);
      final r = ranges(s, 'pt');
      expect(r.first, (start: 0, end: 299));
      expect(r[1].start, 299);
    });

    test('exatamente maxChars sem terminador, seguida de quebra', () {
      final body = '${'a ' * 149}ab';
      expect(body.length, 300);
      for (final br in ['\n', '\r', ' ', ' ', '  \n']) {
        expect(segment('$body${br}Fim.', 'pt'), [body, 'Fim.'], reason: br);
      }
      expect(segment(body, 'pt'), [body]);
      expect(segment('$body   ', 'pt'), [body]);
    });

    test('frase de exatamente maxChars não é partida', () {
      final s = '${'a ' * 149}a.\nFim.';
      expect(segment(s, 'pt'), [s.substring(0, 300), 'Fim.']);
    });
  });

  test('sem idioma usa a união das listas', () {
    expect(segment('O Sr. Silva chegou.', null), hasLength(1));
    expect(segment('O Sr. Silva chegou.', 'xx'), hasLength(1));
  });

  test('listas de abreviações', () {
    expect(
      kSentenceAbbreviations.keys,
      unorderedEquals(['pt', 'en', 'es', 'fr', 'de']),
    );
    expect(kSentenceAbbreviations['de'], contains('z.B'));
    expect(kMaxSentenceChars, 300);
  });
}
