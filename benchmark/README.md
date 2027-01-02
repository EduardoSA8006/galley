# Benchmarks do Galley

Pacote Dart separado (`publish_to: none`) que mede o Galley e o compara com
outros parsers de EPUB. Fica fora do pacote publicado (`.pubignore`) e nunca
entra nas dependências do `galley`, que continuam sendo só `xml`, `meta` e o
SDK do Flutter.

O `galley` depende de `flutter: sdk: flutter` (o medidor de texto real usa
`dart:ui`), então o `dart pub get` daqui precisa do `dart` **do Flutter** (o
de `flutter/bin/dart`, o mesmo do CI); um Dart SDK avulso não resolve o
pacote `flutter`. O benchmark nunca importa os dois arquivos que usam
`dart:ui` (`lib/src/features/layout/data/flutter_*.dart`), então `dart test`
e `dart compile exe` continuam funcionando. Quem os importa é só o app Linux
do modo `flutter-layout` (`flutter_layout/`), um pacote Flutter à parte.

```
dart run tool/bench.dart <modo> [opções]     # dentro de benchmark/
```

Os jobs de benchmark do CI usam Flutter/Dart fixos em **3.50.4 (Dart 3.14.4)**
(ver [Trocar o Flutter do CI](#trocar-o-flutter-do-ci)).
Todos os modos escrevem o Bencher Metric Format (BMF, JSON) com `--out` e,
quando fazem sentido, um relatório em Markdown com `--report`.

## Modos e quando rodar cada um

| Modo | Onde | O que mede | Limite / uso |
|---|---|---|---|
| `instructions` | CI (Valgrind) e local (`--counter perf`) | instruções por benchmark curto, base × head no mesmo job | **gate do PR**: reprova com regressão > 0,5% (`--threshold`); o noturno usa 0.10 contra a tag `bench-baseline` |
| `ab` | CI | tempo de parede base × head, rodadas intercaladas nos mesmos 16 deslocamentos de código nos dois lados, IC 95% bootstrap da razão das medianas das medianas | **gate do PR**: reprova se o IC fica inteiro acima de +5% |
| `flutter-layout` | CI (PR e noturno) e local | tempo de layout com o medidor **real** (`dart:ui`) num app Linux em perfil, base × head, rodadas intercaladas, IC 95% bootstrap da razão das medianas; estouros do orçamento de 4 ms e maior passo; e os benchmarks de **render** (`render/*`: FPS/jank, abertura, recepção de capítulos, troca de tema, RSS) | **informativo**: nunca reprova (sai 0 com `regressed`; 70 só em falha de medição) |
| `local` | máquina do mantenedor | tempo absoluto, RSS de pico, `perf` nativo, livros de 50 e 300 MiB, corpus público e privado | registro manual (`local-dev`); rode depois de mudanças de desempenho e antes de releases |
| `compare` | CI noturno e local | Galley × `epubx` × `epub_plus` × `epub_pro`; o parse de documento do Galley × DOM do `package:xml` (par à parte, `--doc-adapter`); e a leitura de CSS do Galley × `package:csslib` (par à parte, `--css-adapter`) | relatório; não bloqueia antes da 1.0 |
| `size` | CI noturno e local | bytes que o Galley acrescenta ao `libapp.so` (`.rodata` + `.text`) do APK release arm64; APK e download (brotli) como informativos | teto de **3,5 MiB** (3.670.016 bytes) no `libapp.so`; acima disso sai com 1 |
| `wide` | CI noturno e local | robustez: abre e lê todos os recursos de 300 livros do Project Gutenberg (`corpus/pg-wide.json`), parseia, estiliza e pagina todos os documentos do spine (com o verificador de conservação) e conta por classe | sai com 1 se houver `crashed` (exceção que não é `GalleyException` ou erro interno: bug do Galley) ou falha de conservação |
| `docdiff` | CI noturno e local | diferencial: em cada documento do spine do corpus público, a árvore do Galley × o DOM do `package:xml` | sai com 1 se houver **divergência** ou **erro interno** (bug do Galley); 70 se nenhum documento foi comparado |

Exemplos:

```
dart run tool/bench.dart instructions --base origin/main --head HEAD --out instr.json --report instr.md
dart run tool/bench.dart ab --base origin/main --head HEAD --out ab.json
dart run tool/bench.dart flutter-layout --base origin/main --head HEAD --out fl.json --report fl.md
dart run tool/bench.dart local --out local.json --report local.md [--upload]
dart run tool/bench.dart compare --out compare.json
dart run tool/bench.dart size --out size.json
dart run tool/bench.dart wide --out wide.json --report wide.md
dart run tool/bench.dart docdiff --out docdiff.json --report docdiff.md
dart run tool/bench.dart wide-refresh --count 300 --seed 2026   # só manual
```

### O modo `instructions`: flags da VM

O harness roda o `bench_runner` de base e head com as mesmas flags em
`DART_VM_OPTIONS` (`deterministicVmOptions`, em
`lib/src/modes/instructions.dart`, com o motivo de cada uma). As flags vêm do
harness do checkout que roda o modo, não da base: mudar as flags muda as duas
versões medidas no mesmo job. Em resumo:

- GC sem marcação nem varredura concorrentes, uma tarefa por fase,
  crescimento do heap velho só por espaço (`--old_gen_growth_time_ratio=100`)
  e semente fixa: execuções repetidas variam ~0,001%.
- Folga fixa de ~200 MB no heap velho antes do primeiro mark-sweep
  (`--old_gen_growth_space_ratio=99`, `--old_gen_growth_rate=400`). O custo
  de um mark-sweep cresce com os objetos do próprio programa AOT no heap
  velho; com o heap no mínimo, crescer o executável com código que o
  benchmark nem executa mudava benchmarks de outro subsistema (no SP3,
  +5% em `container/deobfuscate-idpf`, ~80% de GC, sem mudança no
  container). Com a folga, nenhum benchmark do catálogo faz mark-sweep nas
  execuções medidas.
- Geração nova fixa em 32 MB (`--new_gen_semi_initial_size=32`,
  `--new_gen_semi_max_size=32`), o mesmo tamanho em que o `settleHeap`
  (abaixo) a deixa.
- `malloc` da glibc fixo: uma arena só e 1000 blocos por tamanho no tcache
  (`GLIBC_TUNABLES=glibc.malloc.arena_max=1:glibc.malloc.tcache_count=1000`,
  `deterministicGlibcTunables`, somado a um `GLIBC_TUNABLES` que já exista).
  Com várias arenas, a arena de cada thread depende do tempo das threads e
  muda de máquina para máquina. Com uma arena e o tcache padrão (7 blocos),
  o `malloc`/`free` das iterações depende do estado em que o `settleHeap`
  deixa a arena: +0,60% em `layout/hyphenate-long-text` na glibc 2.43 do
  CI (2,9 M de instruções por iteração, todas em `malloc`/`free`). Com o
  tcache grande, −0,03% no CI e na glibc 2.44.

O que a contagem inclui: o trabalho do código, a alocação (e a cópia ou a
inicialização do que se aloca) e os scavenges da geração nova. O que não
inclui: o mark-sweep do heap velho, a não ser num benchmark que aloque no
heap velho, em 4 iterações, mais que a folga deixada pelo `settleHeap`
(pelo menos ~200 MB; em geral mais de 1 GB). O custo real do GC em tempo de
parede fica com o gate `ab`, que usa as flags padrão da VM. Uma regressão de
alocação continua reprovando: uma cópia extra de 256 KiB por chamada em
`deobfuscateIdpf` dá +88,8%; só alocar um buffer extra de 256 KiB, +5,5%.

Um efeito do tamanho do programa que as flags não removem: o AOT
desvirtualiza menos quando o programa tem mais implementações das mesmas
classes. Com o código de documento no executável, os benchmarks que
parseiam XML no container (`opf`/`nav`/`ncx-parse-large`,
`open-*-epub2-ncx`) ficaram +0,2–0,3% mais caros. Esse custo é real: um app
que usa o Galley também tem o código de documento.

Mudar estas flags muda os números absolutos de todo o catálogo. O gate do
PR e a regressão gradual do noturno não sentem (base e head, ou
`bench-baseline` e head, são medidos com as mesmas flags no mesmo job); no
Bencher, a série de cada benchmark dá um degrau no commit da mudança, que
não é regressão.

### `settleHeap`: o `setUp` fora da medição

No modo `instructions`, o `bench_runner` chama `settleHeap` entre o `setUp`
e a 1ª iteração: leva a geração nova ao tamanho máximo, provoca um
mark-sweep e termina com coletas só de lixo. Sem isso, o que o `setUp`
deixava vivo (fora da medição) mudava o tamanho da geração nova e a fase das
coletas nas iterações, e o gate reprovava por GC: deixar 20 mil listas
pequenas vivas no `setUp` dava +2,36% de instruções em `layout/table-large`,
e mais de 0,5% em 65 dos 108 benchmarks. O PR #72 reprovou assim nesse
benchmark (+0,8% de instruções). As coletas que as próprias iterações
provocam continuam na medida.

- Só roda com as flags do `instructions` (o `bench_runner` olha
  `--no_concurrent_mark` em `DART_VM_OPTIONS`): com a marcação concorrente,
  a sonda do mark-sweep não funciona no AOT. Se a coleta esperada não vier,
  o `bench_runner` sai com 70 e a causa no stderr, e o gate reprova com
  "Falha na medição" em vez de medir com o heap do `setUp`.
- O `ab` (tempo) não usa `settleHeap` nem a geração nova fixa: mede como
  antes. Lá ele não isolava o `setUp` (100 mil listas vivas no `setUp` davam
  +10 a +16% com ele e ~+2% sem) e começar com 32 MB de geração nova pesa
  no cache (+4 a +6%).
- Exceção no `ab`: `layout/scroll-first-window` roda com a geração nova fixa
  em 8 MB nos dois lados (`abVmOptions`, em `lib/src/modes/ab.dart`). Ele
  prepara o capítulo no `setUp` e quase nada sobrevive às iterações, então a
  última coleta do `setUp` decidia entre 8 e 32 MB. Crescer para 32 MB custa
  ~6 mil faltas de página, uma vez por processo, dentro dos ~100 ms medidos.
  O PR #193 mudou o `setUp` (o leitor de XML), passou de 8 para 32 MB e
  reprovou com +13 a +21%, sem mudança no layout.
- Cada execução do `ab` mede ao menos 8 iterações (`minMeasuredIterations`),
  mesmo que passem de ~100 ms. Em qual iteração cai a primeira coleta da
  geração velha depende do lixo que o `setUp` deixou (depois, é cerca de uma
  por iteração). Com 1
  iteração medida, `layout/table-large` no PR #193 marcava a geração velha
  dentro dela no head (10 de 10 execuções) e logo depois na base (0 de 10), e
  deu +2,8 a +12,4% em 8 jobs, com as mesmas instruções e a mesma alocação.
  Prova (i5-11400H, 2 núcleos, 150 rodadas): 3 MB de lixo antes da janela
  trocam quem marca, e head/base vai de +5,2% [+3,4; +7,0] a −7,0% [−8,5;
  −5,4]; com a mesma fase nos dois lados, −0,6% [−1,8; +0,6]. A diferença é
  de cerca de uma marcação por execução e se dilui: a troca de fase muda o
  tempo em +6,8% [+4,6; +9,0] com 1 medida e em +0,2% [−1,3; +1,8] com 8. O `k` também oscilava entre 1 e 2 medidas perto de 67 ms.
- O controle roda no CI: teste `slow` `test/modes/heap_settle_test.dart`,
  na 1ª fatia do gate de instruções (`bench-pr.yml`, com Valgrind), com as
  opções ocultas `--heap-ballast <n>` e `--no-settle-heap`. Com 40 mil
  listas vivas, `layout/table-large` muda +0,46% sem `settleHeap` e menos de
  0,001% com ele. Local: `dart test -t slow test/modes/heap_settle_test.dart`
  (perf, ou `GALLEY_SETTLE_COUNTER=valgrind`).
- Limite conhecido: o `settleHeap` tira o estado do `setUp`, mas não a fase
  do GC dentro das iterações. Em `layout/table-large`, alocar dentro da
  iteração 55 mil listas de lixo dá −0,97% e 60 mil, +2,2%: o limite de 0,5%
  ainda pode reprovar (ou aprovar) ali por onde os scavenges caem, sem
  mudança no custo do código.
- `settleHeap` é código do `bench_runner`, que cada lado compila do próprio
  checkout: só vale para os dois lados quando a base já o tem. Contra uma
  base anterior, a comparação mistura as duas réguas, sem mudança no código
  medido: no catálogo inteiro, só `container/inflate-1mib` passa de +0,5%
  (+0,75%: 101,0 M → 101,7 M por iteração). Os buffers externos do zlib
  provocam scavenges, e a geração nova já povoada pelo `setUp` os escondia
  nas iterações 1 a 4. Em regime (iterações 40 a 80, Valgrind) os dois dão
  o mesmo: 102,1 M e 101,8 M.
- O estado do `malloc` nativo da VM também vinha do `setUp`; com a arena
  única (acima), o controle com 40 mil listas em
  `layout/hyphenate-long-text` fica em +0,000% (antes, +0,56%).

### O modo `ab`: layout do código AOT

O `ab` compila base e head com `dart compile exe` padrão e roda cada amostra
com as flags padrão da VM. Um efeito que ele sente e o `instructions` não:
o tempo de um laço quente pode mudar com o **endereço** do código no
executável, sem nenhuma instrução a mais. Isso depende da CPU do runner, que
varia entre jobs (o GitHub sorteia AMD EPYC 7763/Zen 3, 9V74/Zen 4 e
9V45/Zen 5; a linha "CPU do runner" no resumo de cada fatia diz qual foi).

Caso do SP3 (PR #6): o `crc32` recebia `List<int>` e fazia duas chamadas
indiretas por byte (`length` e `[]` pela tabela de despacho). Experimento no
CI com executáveis da `main` que só diferem por código morto noutra função
(mesmas instruções executadas): `crc32-1mib` +5–8% e `inflate-1mib` +4–6% em
Zen 3 e Zen 5, nada em Zen 4. O gate reprovava sem mudança no container.
Com o laço sobre `Uint8List` (sem chamadas), os mesmos deslocamentos ficam em
±1% nas três CPUs, e o laço é ~2× mais rápido.

Caso do SP4 (PR #7): `container/zip-central-dir-2000` reprovou com +8,0%
[+7,2, +8,5] num EPYC 7763 num commit só de documentação (o executável
cresceu com o código de estilo; o container não mudou) e passou num Xeon
8573C com o mesmo código. A leitura do diretório central fazia ~10 chamadas
indiretas por entrada: `sublistView` do nome (`buffer`, `offsetInBytes`,
`asUint8List`…), `replaceAll` e `split('/')` com `==` por segmento em
`_isUnsafe`, `hashCode` num `Set` de vistos e de novo no mapa por nome,
refeito no construtor sobre `entries.reversed`. Agora o nome é decodificado
direto do buffer do diretório (`Utf8Decoder.convert(cd, start, end)`), um só
laço sobre os bytes (`_scanName`) detecta `\`, não ASCII e caminho inseguro,
e o índice por nome é montado uma vez no laço; por entrada só sobra o
`hashCode` do mapa. No CI: −41,9% de instruções e −39% de tempo (Xeon
8573C). Experimento no CI com o mesmo código do container e o layout da
`main` contra o do PR: antes da correção (6 jobs) +8,1–8,4% em 7763, +6,5% em
9V74, +3,7–4,7% em Xeon; depois (16 jobs), −0,5–+0,1% em 7763, −0,2–+0,1% em
9V74, +0,3–2,1% em Xeon (8573C, 8370, 6973P, 6975P).

Uma primeira versão checava o caminho inseguro com `codeUnitAt` sobre a
`String` decodificada. Sem chamadas indiretas, mas o perfil (`perf` com
`cpu-clock`, que funciona na VM do runner) de executáveis com o mesmo código
do container e layout diferente mostrou esse laço 67% mais lento em Intel
Xeon 6973P e 22–39% em Zen 4/Zen 5, e o benchmark ficava +4% nos Xeon. O
laço sobre `Uint8List` (os bytes `/`, `\`, `.` e `:` são os mesmos em UTF-8
e CP437) varia ≤ 6% no mesmo perfil. Isto é, além de chamadas indiretas, um
laço sobre uma `String` (unidade de 1 ou 2 bytes) também pode ser sensível.

Armadilha da mesma correção, pega pelo gate `instructions`: devolver as
entradas e o índice num record (`({List<ZipEntry> entries, Map<…> byName})`)
pelo `Future` de uma função `async` custava ~20 mil instruções por abertura.
O `Future` confere o tipo do valor, e o teste de subtipo de um record com
campos genéricos não entra no cache do AOT: vai ao runtime
(`Instance::RuntimeTypeIsSubtypeOf`) a cada chamada. Os `open-*` (7 entradas
por livro) ficaram +0,5–1,0% em instruções; com uma classe no lugar do
record, −0,5–1,1%. Num caminho quente, não devolva record com tipos genéricos
por `Future`.

Não adotado: `--align_all_loops` (flag do `gen_snapshot`, via
`--extra-gen-snapshot-options`). Alinha o cabeçalho dos laços a 32 bytes, mas
os destinos das chamadas e o resto do layout continuam mudando: em Zen 5 o
deslocamento ainda dava −8%, e a flag deixou o `crc32` 8% mais lento. Também
mediria um programa que nenhum app compila.

Se o `ab` reprovar um benchmark cujo código não mudou e cujas instruções
(gate `instructions`) ficaram iguais, suspeite de layout: veja a CPU do
runner, procure chamadas indiretas ou despacho dinâmico no laço quente e
prefira corrigir o laço (tipo exato, sem chamada por elemento). O limite de
5% e o método não mudam; uma regressão real de tempo continua reprovando.

#### Deslocamentos de código

Corrigir o laço resolve um benchmark por vez; os casos acima mostram que
qualquer mudança no executável (até um commit só de documentação, que muda o
código de estilo) pode mover o código quente do container e reprovar o gate
sem regressão. Por isso o `ab` mede base e head nos **mesmos 16
deslocamentos de código**, que cobrem os 16 restos módulo 64 (linha de
cache) do endereço das funções (`kAbLayoutVariants`, em
`lib/src/modes/layout_variants.dart`), e compara pela média aparada das
medianas:

- **Variantes.** A variante `v` (0 a 15) escreve, no checkout temporário,
  `benchmark/lib/src/_layout_pad_<v>.dart` e um ponto de entrada
  `benchmark/bin/bench_runner_layout_<v>.dart` que importa o enchimento e
  chama `runner.main(args)`. O enchimento são duas classes que estendem
  `NativeFieldWrapperClass1` com `ListMixin<int>` (e implementam
  `Iterator<int>` e `Comparable<Object>`) e sobrescrevem 13 métodos
  (`fillRange`, `addAll`, `insertAll` e outros de `List`, `current`,
  `compareTo`, `hashCode`, `toString`), `vm:never-inline` e sem chamadas.
  Um só deles cresce: `1 + v` passos de aritmética (`imul` + `and`, **12
  bytes** por passo em x64); os outros têm um passo. O enchimento só
  rodaria com `--galley-layout-pad-never`, que ninguém passa: o compilador
  não pode provar que é morto e o mantém no executável.
- **Qual método cresce.** O `ab` compila primeiro a variante 0 (em que
  todos têm um passo), acha com `nm` qual método de enchimento é a primeira
  função do código (`firstLayoutPad`) e faz esse crescer nas outras 15. Se
  a primeira função não for do enchimento, falha (70). A escolha muda com o
  Dart e com o programa: `fillRange` no 3.13.4 na `main`; no 3.14.0
  (Flutter 3.50.1), `addAll` na `main`, `current` na base do #77 e `setAll`
  no head. Base e head escolhem cada um o seu, o que não importa: em cada
  lado todo o código desloca `12 × v` (módulo 64). Compilar a variante 0 antes das
  outras custa uma compilação a mais de espera por lado. Com o 3.14.0, o
  `ab` do par do #77 registrou 7.029 de 7.029 funções deslocando na base e
  7.043 de 7.043 no head.
- **Por que cobre os restos módulo 64.** O AOT alinha cada função a 4 bytes
  (`kBarePayloadAlignment`); 12 bytes são 3 unidades de 4, ímpar, então
  `12 × v mod 64` para v = 0…15 passa pelos 16 restos. Como o esqueleto do
  enchimento é o mesmo em todas as variantes, a ordem do código não muda, e
  o enchimento é a primeira função do código: **todas as outras** deslocam
  `12 × v` bytes mais linhas de cache inteiras (o item seguinte); só o
  cabeçalho `_kDartSnapshotText` e o próprio método que cresce ficam parados.
- **Distância entre as funções.** Os métodos de enchimento da segunda classe
  ficam espalhados pelo código e, com uma função estática, crescem, em cada
  variante, de 0 a 21 blocos de 192 bytes sorteados com semente fixa
  (`layoutScatterSteps`). Deslocar
  tudo junto não muda quais funções quentes disputam o mesmo conjunto da L1
  de instruções e da cache de micro-operações (endereço módulo 4 KB). No PR
  #193, tirar o `package:xml` do programa juntou seis funções do laço do
  `document/query-id-class` nos mesmos conjuntos: +2,5 a +10,0% em 8 jobs,
  com as mesmas instruções e nenhuma função do laço mudada.
- **Limite dos espaços.** Só muda a distância entre funções que tenham um
  enchimento no meio. Eles dividem o código em 10 a 12 trechos (Dart 3.14.4; o
  maior com 27% das funções), e as funções de um trecho andam juntas nas 16
  variantes. No laço do `document/query-id-class`, `String.==`,
  `TokenTable.lookup` e `DocumentTree.elementById` ficam num trecho só;
  `allocateOneByteString` e `String.hashCode`, em outro. Por isso os espaços
  diminuem o efeito, mas não o anulam: no head do #193, as micro-operações
  decodificadas de novo continuaram ~80 a 100% acima da base. Sobrescrever
  mais 18 métodos (`==`, `contains`, `sort`, `add`, `iterator`...) não
  separou nenhum desses grupos: a ordem ali vem do que o `main` alcança, e o
  enchimento não entra no meio sem mudar o código do pacote. O `ab` falha se
  as funções quentes conhecidas ficarem todas num trecho, ou se um trecho
  tiver mais de metade das funções (`checkLayoutShifts`), e o relatório lista
  as quentes que nunca se separam.
- **Por que `NativeFieldWrapperClass1`, `ListMixin` e vários métodos.** O
  AOT dispõe o código na ordem em que o serializador o encontra, a partir
  das entradas da tabela de despacho, da última para a primeira (pilha); o
  índice de uma entrada é o deslocamento da linha do seletor mais o id da
  classe. Os ids são renumerados por busca em profundidade na hierarquia, e
  uma subclasse recebe o id logo depois da superclasse; os de
  `NativeFieldWrapperClass1` estão entre os mais altos do programa, e as
  linhas dos métodos de `List` ficam no fim da tabela. Qual dessas linhas é
  a última muda com a versão e com o programa: só com `fillRange` sobrescrito, o 3.13.4 punha
  o enchimento em primeiro, mas o 3.14.0 punha antes `ListBase.indexWhere`,
  `insertAll` e `setAll` (entradas herdadas da própria classe) e deixava 315
  funções paradas, entre elas `Uint8List.fromList` e `decode16`. Com os 13
  métodos sobrescritos, a primeira função é sempre do enchimento; conferido
  com `nm` nas duas versões, na base e no head do #77 e na `main`. Uma
  classe comum com `Iterator.current` (a primeira versão deste desenho)
  deixava ~350 funções do SDK paradas, quentes em vários benchmarks:
  `Uint8List.fromList` (88% do tempo do `container/deobfuscate-idpf`),
  `_Utf8Decoder.decode16` (~30% do `document/build-large-1mib`), `decode8`,
  `ListIterator.moveNext`; os restos delas mudavam entre base e head (no
  par do #77, `fromList` 8→12, `decode16` 28→12), o mesmo modo de falha do
  #77. **Isto depende de detalhes do AOT**: o `ab` confere a cada execução
  (abaixo), e o teste lento de `layout_variants_test.dart` precisa passar a
  cada atualização do Flutter.
- **Por que base e head no mesmo conjunto.** O desenho anterior (4
  variantes que acrescentavam `v × 13` métodos) somava os mesmos bytes aos
  dois lados, mas o código do head que muda de tamanho antes de uma função
  quente leva junto o resto dela: no `reading/search-rare` do PR #77, o
  `_pairIndexOf` ficava nos restos {40, 0, 44, 16} na base e {36, 60, 40,
  12} no head, e o tempo do laço vai de 3,56 a 4,83 ms só com o
  alinhamento. Deu +6,7% a +17,9% com as mesmas instruções (14,2167 G ×
  14,2164 G). Acrescentar métodos também mudava a tabela de despacho e
  embaralhava a ordem do código, sem deslocamento uniforme. Com os 16
  restos nos dois lados, cada função quente passa pelos mesmos alinhamentos
  na base e no head, e o efeito do alinhamento à linha se cancela na média aparada
  das medianas.
- **Conferência.** Cada variante compila com `-S` (ELF de símbolos); o
  `ab` lê os símbolos com `nm` (`parseCodeSymbols`) e, em cada lado, exige
  (`checkLayoutShifts`) que as funções quentes conhecidas
  (`kLayoutHotSymbols`: `_pairIndexOf`, `deobfuscateIdpf`,
  `Uint8List.fromList`, `_Utf8Decoder.decode16`/`decode8`,
  `ListIterator.moveNext`, `StringBuffer.writeCharCode`,
  `_StringBase.substring`, `DocumentTree.elementById`,
  `allocateOneByteString`, `String.hashCode`, as que existirem) desloquem `12 × v` módulo 64 em
  toda variante, e que no máximo 0,5% das outras não desloquem. Se não,
  falha na preparação (código 70) com a função culpada; sem `nm` também
  falha. Nos dois casos a mensagem manda usar `--layout-variants 1` (sem
  deslocamentos), por exemplo em arm64 ou com outro Dart, onde o passo e a
  ordem podem ser outros. O relatório diz qual método cresceu e quantas
  funções deslocaram em cada lado; uma função quente que não existe no
  executável (renomeada no SDK, por exemplo) vira um aviso em destaque. O
  teste lento de `test/modes/layout_variants_test.dart` compila as 16 variantes e confere que só o cabeçalho e o enchimento ficam
  parados e que as funções quentes passam pelos 16 restos. No par do #77,
  com `nm`: `_pairIndexOf`, `fromList`, `decode16`, `decode8` e
  `moveNext` passam pelos 16 restos na base e no head. O teste lento passa
  com o Dart 3.13.4, com o 3.14.0 e com o 3.14.4.
- **Medição.** A rodada `i` usa a variante `i mod 16` nos dois lados; a
  ordem base/head alterna a cada rodada do mesmo deslocamento (ABBA dentro
  de cada variante). `k` é calibrado na variante 0 do head para ~100 ms
  (e ao menos 8 iterações medidas)
  por amostra e vale para todas. O checksum precisa ser igual em todas as
  variantes de um lado.
- **Decisão.** O valor de cada lado é a média aparada das medianas por
  deslocamento (`layoutCenter`: tira 12,5% de cada ponta, 2 de 16
  deslocamentos). Como base e head passam pelos mesmos 16 alinhamentos, a
  média cancela o alinhamento tanto quanto a mediana, e varia menos com o ruído;
  o corte protege de um deslocamento estragado. O IC 95% vem de um bootstrap
  de resíduos (`bootstrapLayoutRatio`): em escala log, cada amostra é o
  centro do seu deslocamento mais um resíduo, e os resíduos dos 16
  deslocamentos de um lado são sorteados juntos. Com 2 amostras por
  deslocamento, reamostrar dentro de cada um (o bootstrap estratificado
  comum) só vê 1 grau de liberdade por grupo e subestima o ruído. Simulação
  (`dart run tool/simulate_ab_ci.dart`, 600 tentativas, 16×2, dispersão de
  8% entre layouts, **igual nos dois lados**, o que só vale para o
  alinhamento à linha de cache; ver "O que o IC não conta"); "corte 0,5" é a mediana
  das medianas:

  | ruído | método | cobertura do IC 95% | `regressed` com razão 1,05 | com 1,07 | com 1,10 |
  |---|---|---:|---:|---:|---:|
  | 3% | estratificado, mediana | 85,7% | 9,0% | 48,5% | 97,0% |
  | 3% | resíduos, corte 0,5 | 98,5% | 0,7% | 23,5% | 94,8% |
  | 3% | resíduos, corte 0,25 | 95,3% | 2,7% | 52,8% | 99,5% |
  | 3% | resíduos, corte 0,125 | 95,3% | 2,3% | 63,3% | 100,0% |
  | 3% | resíduos, corte 0 (média) | 95,0% | 2,3% | 71,7% | 100,0% |
  | 6% | estratificado, mediana | 87,7% | 7,3% | 26,5% | 75,2% |
  | 6% | resíduos, corte 0,5 | 98,7% | 0,7% | 6,8% | 50,7% |
  | 6% | resíduos, corte 0,25 | 96,3% | 2,0% | 16,8% | 72,5% |
  | 6% | resíduos, corte 0,125 | 95,5% | 2,2% | 22,3% | 83,3% |
  | 6% | resíduos, corte 0 (média) | 95,0% | 2,3% | 27,2% | 88,5% |

  O corte de 12,5% fica com a cobertura nominal e `regressed` falso de
  ~2,3% nas mudanças de exatamente 5% (o esperado de um IC de 95%
  unilateral é 2,5%), pega uma regressão de 7% em ~63% das vezes com 3% de
  ruído (contra ~24% da mediana das medianas) e perde pouco para a média
  pura, que não tem proteção contra um deslocamento estragado. O limite de
  5% não muda; uma regressão em todos os layouts reprova como antes.
- **O que o IC não conta.** A distância entre funções é própria de cada lado,
  e a variação que ela causa na razão fica fora do IC. Medido no
  `document/query-id-class` (ciclos): a razão por variante desvia 4,7 a 6,9%.
  Simulação com 1% de ruído e 5% de dispersão comum:

  | variação própria de cada lado | cobertura do IC 95% | `regressed` com razão 1,00 | com 1,05 | com 1,07 | com 1,10 |
  |---|---:|---:|---:|---:|---:|
  | 0 | 93% | 0 | 3,1% | 100% | 100% |
  | 3% | 34% | 0 | 34% | 87% | 100% |
  | 6% | 18% | 1,5% | 43% | 73% | 97% |
  | 10% | 10% | 8,5% | 46% | 65% | 86% |

  Um IC com a razão por variante cobriria ~94%, mas pegaria +7% em só 37% das
  vezes com 3% de variação própria (contra 87%); por isso o cálculo ficou
  como está. A semente é fixa: vários jobs medem os mesmos 16 layouts, então
  não são sorteios independentes. O IC também não conta o que muda de uma
  máquina ou execução para outra: dois jobs no Xeon 6975P-C, com as mesmas
  refs, deram +3,8% e +12,4% no `layout/table-large`.
- **Custo no CI.** 32 rodadas por benchmark (2 por deslocamento, uma em
  cada ordem; `--rounds` precisa ser múltiplo de `--layout-variants` e ≥
  2 × `--layout-variants`), com amostras de ~100 ms (mais nos
  benchmarks acima de ~13 ms, que medem 8 iterações: ~12 min a mais no
  catálogo, de ~20 para ~33, sendo ~3,3 só do `layout/tables-many`; medido nos
  logs do #193): o tempo medido por
  lado é o mesmo das 16 rodadas de 200 ms do gate de 4 deslocamentos, e o
  dobro de execuções do `bench_runner` custa só a partida e o `setUp`. As 16
  compilações por lado rodam uma por núcleo (até 8). Ver os números em
  [Mesmos alinhamentos nos dois lados](#mesmos-alinhamentos-nos-dois-lados-pr-77).
  O noturno usa 64 rodadas.
- **Reproduzir localmente.**
  `dart run tool/bench.dart ab --base origin/main --head HEAD` usa os 16
  deslocamentos; `--layout-variants 1` é o gate sem deslocamentos (o
  `bench_runner` normal, um por lado, mediana simples), útil para ver o
  efeito de layout que o gate absorve. O workflow manual
  `bench-ab-layout-check.yml` roda várias execuções do `ab` nos benchmarks
  sensíveis, com a CPU de cada job no resumo.

#### Mesmos alinhamentos nos dois lados (PR #77)

`reading/search-rare`, base `05288979` × head `d4e2499b` (o PR #77 antes
de juntar a `main`): mesmas instruções, só o código antes do
`_pairIndexOf` muda de tamanho. No CI do PR (EPYC 7763), o gate de 4
variantes deu +6,7% [+5,4, +8,9], `regressed`. Localmente (i5-11400H,
`--bench reading/search-rare`), com o enchimento em primeiro e o bootstrap
de resíduos, mas ainda com a mediana das medianas (antes da troca pela
média aparada), razão head/base e IC 95%, com a carga da máquina
(load average mín./máx. durante a execução; havia outros processos
rodando, então os IC são largos):

| comparação | gate de 4 variantes (16 rodadas) | 16 restos nos dois lados (32 rodadas) |
|---|---|---|
| base × head do #77 | +8,9% [−0,5, +18,9] (carga 8–12); +15,7% [+2,7, +20,2] (6–8) | −3,0% [−9,3, +4,3] (9–17); −1,1% [−8,4, +4,7] (9–13) |
| base × base | — | +2,0% [−6,3, +6,7] (7–14); +0,6% [−5,0, +7,5] (6–10) |
| base × regressão sintética (`extra += i` no laço) | — | +24,9% [+13,1, +39,1], `regressed` (9–21) |

O gate antigo ficava sempre acima de zero no #77 (o viés do alinhamento);
o novo fica em volta de zero e continua pegando a regressão real. No CI,
com o desenho final (`bench-ab-layout-check`, run 50181284576, 6 jobs em
EPYC 9V74 e Xeon 8573C/6975P), o mesmo par deu nenhum `regressed`:
`search-rare` −1,2% a +2,4%, `search-common` −1,2% a +0,8%,
`container/deobfuscate-idpf` (`fromList`) −0,6% a +1,2% e
`document/build-large-1mib` (`decode16`) −0,2% a +0,6%. Nas duas
execuções do par do #77, o relatório registra, com `nm`, 7.097 de 7.097
funções deslocando na base e 7.111 de 7.111 no head. Uma rodada anterior,
com o enchimento ainda atrás de ~350 funções do SDK e o bootstrap
estratificado, já tinha dado no CI (`bench-ab-layout-check`, run
50161996307, 6 jobs) `search-rare` entre −0,8% e +1,1% e `search-common`
entre −1,1% e +1,8% em EPYC 7763, 9V74, 9V45 e Xeon 6975P.

Custo: as 16 compilações levam ~1,5–2 min por lado no runner (4 núcleos),
contra ~25 s das 4 de antes; com as partidas a mais do `bench_runner` (64
execuções por benchmark em vez de 32, ~+1,4 min), a fatia do `ab` no PR
passa de ~5,5 para ~10 min (antes do mínimo de 8 iterações; hoje, ~12 a
14 min estimados, com as fatias repartidas por custo).

#### Validação no CI (SP5, Task 1)

Feita com o desenho anterior (4 variantes de `v × 13` métodos).

A/A: `main` contra `main` + código morto polimórfico em `restyle.dart`
(mesmas instruções executadas; o código do container muda de endereço).
Run 45842962715, 2 tentativas, 32 jobs de 16 rodadas, matriz
`--layout-variants 1` (gate antigo) × `4` (novo). Variação head/base em %
(min … max) por CPU; entre parênteses, os jobs; `reg` = jobs que deram
`regressed`.

| benchmark | CPU | antigo (n) | novo (n) |
|---|---|---|---|
| crc32-1mib | EPYC 7763 | −0,1 … +0,0 (4) | −0,1 … +0,1 (2) |
| crc32-1mib | EPYC 9V74 | +0,0 … +0,1 (3) | +0,0 … +0,0 (4) |
| crc32-1mib | Xeon 8573C | −0,1 … −0,1 (2) | +0,0 … +0,4 (4) |
| crc32-1mib | Xeon 6973P | −0,3 … +0,0 (2) | +0,0 (1) |
| crc32-1mib | Xeon 6975P | +0,0 … +0,1 (3) | −0,1 … +0,1 (5) |
| decode-text-utf16 | EPYC 7763 | +6,3 … +7,3 (4, reg 4) | +1,5 … +2,6 (2) |
| decode-text-utf16 | EPYC 9V74 | +0,2 … +0,4 (3) | +0,2 … +0,8 (4) |
| decode-text-utf16 | Xeon 8573C | +6,7 … +6,9 (2, reg 2) | +8,3 … +8,8 (4, reg 4) |
| decode-text-utf16 | Xeon 6973P | +5,2 … +5,3 (2) | +5,8 (1) |
| decode-text-utf16 | Xeon 6975P | +6,5 … +6,8 (3, reg 3) | +5,8 … +7,7 (5, reg 5) |
| deobfuscate-idpf | EPYC 7763 | −1,0 … +1,1 (4) | −0,3 … −0,2 (2) |
| deobfuscate-idpf | EPYC 9V74 | −0,6 … +1,0 (3) | −1,6 … +1,4 (4) |
| deobfuscate-idpf | Xeon 8573C | −0,6 … +0,0 (2) | −2,4 … +1,8 (4) |
| deobfuscate-idpf | Xeon 6973P | +0,0 … +0,9 (2) | +0,3 (1) |
| deobfuscate-idpf | Xeon 6975P | −1,2 … +1,0 (3) | −1,5 … +1,6 (5) |
| nav-parse-large | EPYC 7763 | −3,6 … −0,4 (4) | −0,7 … −0,6 (2) |
| nav-parse-large | EPYC 9V74 | −1,4 … +1,1 (3) | −0,9 … +1,6 (4) |
| nav-parse-large | Xeon 8573C | −0,8 (2) | −1,1 … −0,3 (4) |
| nav-parse-large | Xeon 6973P | −0,6 … +0,6 (2) | +0,1 (1) |
| nav-parse-large | Xeon 6975P | −0,5 … +0,3 (3) | −0,4 … +0,3 (5) |
| ncx-parse-large | EPYC 7763 | −1,8 … +0,6 (4) | −1,8 … −0,6 (2) |
| ncx-parse-large | EPYC 9V74 | −0,3 … +0,6 (3) | −0,2 … +0,9 (4) |
| ncx-parse-large | Xeon 8573C | −0,8 … −0,1 (2) | −0,7 … +0,5 (4) |
| ncx-parse-large | Xeon 6973P | −1,7 … +0,6 (2) | +0,5 (1) |
| ncx-parse-large | Xeon 6975P | −2,3 … −0,5 (3) | −0,3 … +0,1 (5) |
| open-fonts-idpf | EPYC 7763 | −0,8 … +0,4 (4) | −0,6 … +0,8 (2) |
| open-fonts-idpf | EPYC 9V74 | +0,1 … +1,0 (3) | +0,1 … +1,4 (4) |
| open-fonts-idpf | Xeon 8573C | +0,3 … +0,4 (2) | −0,4 … +0,7 (4) |
| open-fonts-idpf | Xeon 6973P | −0,6 … −0,2 (2) | −0,7 (1) |
| open-fonts-idpf | Xeon 6975P | −0,6 … −0,4 (3) | −0,8 … +0,6 (5) |
| opf-parse-large | EPYC 7763 | −1,1 … +1,6 (4) | −1,0 … +0,1 (2) |
| opf-parse-large | EPYC 9V74 | −1,9 … +0,4 (3) | +0,0 … +1,4 (4) |
| opf-parse-large | Xeon 8573C | −2,4 … −0,4 (2) | −0,7 … +2,5 (4) |
| opf-parse-large | Xeon 6973P | −1,0 … +2,9 (2) | +0,1 (1) |
| opf-parse-large | Xeon 6975P | −1,1 … +1,8 (3) | +0,0 … +1,6 (5) |
| zip-central-dir-2000 | EPYC 7763 | −1,6 … −0,8 (4) | −0,3 … −0,1 (2) |
| zip-central-dir-2000 | EPYC 9V74 | −4,0 … −3,7 (3) | −1,0 … −0,6 (4) |
| zip-central-dir-2000 | Xeon 8573C | −2,2 … −1,8 (2) | −2,1 … −1,1 (4) |
| zip-central-dir-2000 | Xeon 6973P | −3,6 … −3,3 (2) | +1,3 (1) |
| zip-central-dir-2000 | Xeon 6975P | −2,9 … −2,5 (3) | +1,5 … +1,8 (5) |

(O gate antigo também caiu em EPYC 9V45 em 2 jobs: decode +2,1…+2,2,
ncx −5,7…+1,1, zip −3,1…−2,9.)

Fora o `decode-text-utf16`, o gate novo deixou tudo em ±2,5% (critério ±3%)
em EPYC 7763/9V74 e Xeon 8573C/6973P/6975P, sem `regressed`; o antigo
chegava a −4,0% (`zip-central-dir-2000`, 9V74). O `decode-text-utf16`
reprovava nos dois gates por um efeito relativo (chamada despachada
`Uint16List.[]` por elemento dentro do `String.fromCharCodes`), que
deslocamentos uniformes não neutralizam. A correção foi no laço
(`_decodeUtf16` monta a faixa latina por `Uint8List`, −73% de instruções),
e o A/A só desse id, com o gate novo (run 45845598034, 24 jobs), ficou
estável:

| CPU | jobs | variação (min … max) | regressed |
|---|---:|---|---:|
| EPYC 7763 | 6 | −0,1 … +3,3% | 0 |
| EPYC 9V74 | 5 | −1,0 … +0,6% | 0 |
| EPYC 9V45 | 7 | −2,0 … +0,6% | 0 |
| Xeon 8573C | 1 | −2,5% | 0 |
| Xeon 8370C | 1 | +0,9% | 0 |
| Xeon 6973P | 2 | +0,2 … +0,6% | 0 |
| Xeon 6975P | 2 | −0,7 … +0,5% | 0 |

Limites desta validação: o IC de 95% vale para 4 deslocamentos (com
vários benchmarks, sobra ~7% de chance de um falso `regressed` por PR);
depois da correção, o 7763 chegou a +3,3% e há poucos jobs em
8573C/6973P. (Hoje o próprio `ab` confere com `nm` que os deslocamentos
cobrem os restos módulo 64; ver [Deslocamentos de código](#deslocamentos-de-código).)

### O modo `wide`

Baixa (uma vez; cache em `.corpus-cache/pg-wide/`, pausa de 2 s entre
requisições ao espelho oficial) e abre os 300 livros de `corpus/pg-wide.json`,
lendo cada recurso do manifest uma vez (os bytes ficam num mapa que serve de
resolvedor de recursos do estilo) e, depois, parseando com
`parseDocumentBytes` e estilizando com `styleDocument` (página 448 × 624, sem
preferências) os bytes já lidos de cada documento do spine, com um
`BookStyleContext` por livro. Por fim, pagina o spine
(`paginateBook`, em `lib/src/modes/wide_paginate.dart`): `BookPaginator`
com o medidor falso, página 448 × 624 em `singlePage`, relógio falso,
hifenização pelo catálogo e `dc:language` de reserva; depois percorre as
páginas e confere cada capítulo com o verificador de conservação
(`checkConservation`, `@internal` do pacote: o uso fica confinado a esse
arquivo). Cada livro cai em uma classe:
`ok`, `diagnostics-error`, `failed` (`GalleyException`), `crashed` (qualquer
outra exceção, ou um documento com `internalError`, a exceção inesperada que
o leitor de documentos ou o de estilo capturou, ou um `layout.internalError`
do paginador: bug), `drift` (o PG regerou o arquivo;
`sha256` mudou) ou `unavailable` (404, rede, prazo). O BMF traz
`wide/<classe>` com `count`, e o resumo lista os números dos ebooks de cada
classe que importa (para `crashed`, com o início da stack e, num
`internalError`, o tipo da exceção e o caminho do documento). Os documentos
que caíram no modo tolerante não reprovam: são contados (`wide/documents` e
`wide/documents-tolerant` e `wide/documents-styled` no BMF; no resumo, os livros que os têm).
O BMF traz também `wide/pages`, `wide/conservation-violations`,
`wide/conservation-books`, `wide/conservation-exceptions` (faltas aceitas
pelo verificador: corte de último recurso, imagem ilegível sem `alt`) e
`wide/oversized-content`. O resumo lista só o número e as contagens dos
livros com falha de conservação, nunca o motivo (que traz trechos do
texto). Reprovam `crashed` e qualquer falha de conservação (algo visível
sumiu do layout).

**Catraca.** `corpus/pg-wide-limites.json` fixa o máximo de dois contadores:
`conservationExceptions` (exceções de conservação: texto que some por corte
de último recurso) e `readingTextFailures` (capítulos com o texto de leitura
fora das páginas). O `wide` também reprova quando um deles sobe acima do
limite, com a mensagem `CATRACA: ...` no topo do resumo do job
(`GITHUB_STEP_SUMMARY`) e a lista dos casos. O resumo traz sempre, para cada
caso, `#ebook documento tipo` (agrupado: `×n`), sem trecho do livro: um caso
novo se acha sem rodar o corpus. Quem corrigir um defeito baixa o número no
arquivo, no mesmo PR (o alvo é 0); subir exige entender o caso. Estado
inicial (2026-12-17): 2.210 e 517; depois do `inline-block` mais alto que a
página partido entre páginas (fix/inline-block-alto): 0 e 506. Execução local (2026-11-27, 300 livros do cache, i5-11400H):
~91 s, 4.064 documentos, 112.819 páginas, 0 falhas, 2.177 exceções e 224
`layout.oversizedContent` (linha de tabela, linha ou átomo maiores que a
página, bloco `avoid` maior que a página). Como e por que os 300 livros foram escolhidos:
`corpus/README.md`. Um `Retry-After` longo (acima de 2 min) faz o `wide`
parar de pedir ao espelho: os livros que ainda não estão no cache viram
`unavailable`.

### O modo `docdiff`

Para cada livro de `corpus/manifest.json` (cache em `.corpus-cache/`, o
mesmo do `compare`), lê cada documento do spine (cada caminho uma vez) com
`parseDocumentBytes` e com `XmlDocument.parse` do `package:xml` (entidades
HTML5 do próprio `package:xml`, não a variante linear do Galley) e compara as
duas sequências de eventos: entrar no elemento (URI do namespace, nome local
e atributos ordenados por URI e nome local, sem `xmlns*`), texto (fundido,
CDATA como texto, comentários e PIs ignorados) e sair do elemento.

O lado do DOM reproduz as diferenças intencionais do Galley antes de
comparar (CRLF → LF, TAB/LF/CR → espaço nos atributos, caracteres proibidos
→ U+FFFD, prefixos `xml:`/`epub:`/`xlink:` sem declaração resolvidos e os
demais no namespace reservado, atributo repetido: vale o primeiro); a lista
está no código (`lib/src/modes/docdiff.dart`). A decodificação dos bytes
(`decodeText`) é a mesma nos dois lados e não é verificada por este
diferencial.

Cada documento cai em uma classe:

- **bateu** ou **divergência** (bug do Galley; reprova);
- **erro interno** (`internalError`: o leitor capturou uma exceção
  inesperada; bug do Galley; reprova);
- **tolerante**: o Galley leu pelo modo tolerante; fica fora da comparação;
- **XHTML tolerante que o DOM leu**: `application/xhtml+xml` que o Galley
  mandou ao modo tolerante, mas o DOM aceitou; fora da comparação e não
  reprova, mas aparece no relatório para revelar uma regressão que mande
  XHTML válido ao modo tolerante;
- **DOM não leu**: o Galley leu pelo caminho estrito e o DOM lançou; fora da
  comparação.

O relatório traz as contagens e, até 10 de cada, as divergências (caminho
`<livro>/<documento>` e primeiro evento divergente), os erros internos, o
XHTML tolerante que o DOM leu e os que o DOM não leu. O BMF traz
`docdiff/mismatch`, `docdiff/internal-error` e
`docdiff/tolerant-dom-parsed` (`count`). Sai com 1 se houver divergência ou
erro interno e com 70 se nenhum documento foi comparado.

### O modo `size`

Compila (`flutter build apk --release --split-per-abi --target-platform
android-arm64`) os dois apps de `benchmark/size/`: `with_galley` e
`without_galley`. São apps Android mínimos e idênticos, exceto pela dependência
`galley`, pelas linhas que terminam em `// GALLEY` e pelo bloco entre
`// GALLEY begin` e `// GALLEY end`. No `with_galley`, o bloco monta
`EpubBook.fromBytes` sobre um asset vazio e um `GalleyController` +
`GalleyReader` sobre ele, com a seleção e o `GalleyNoteView` (o leitor inteiro
fica fora do tree-shaking: layout, pintura, agendador, worker, seleção e
notas). No `without_galley`, o bloco monta os mesmos widgets de framework que
o `with_galley` põe em volta do leitor (`StreamBuilder`, `Stack`,
`ValueListenableBuilder`) em volta de um `Text`, para o delta ser só o do
Galley.

A métrica do teto é a diferença do **conteúdo do `libapp.so`** (`.rodata` +
`.text`, lidos do cabeçalho de seções do ELF), gravada como `size-bytes` em
`size/galley-libapp-arm64`. Teto: **3,5 MiB** (3.670.016 bytes), um alarme
de crescimento: cada subida pede justificativa no PR. Informativos, no mesmo
BMF: a diferença dos arquivos APK (`size/galley-delta-arm64`) e, com o
`brotli` instalado, a do `libapp.so` comprimido com `brotli -q 11`
(`size/galley-download-brotli-arm64`), uma estimativa do download (a loja
comprime o APK; no aparelho, o `libapp.so` fica sem compressão).

Por que não o arquivo: o `libapp.so` vai sem compressão no APK e tem os
segmentos alinhados a 64 KiB, então o tamanho do arquivo anda em degraus de
64 KiB, e uma mudança de poucos bytes pode mover o APK em 64 ou 128 KiB (há
dois limites de segmento). O conteúdo não tem esse degrau.

Exige o Android SDK. Cada app tem a sua análise
(`cd benchmark/size/with_galley && flutter analyze`), e os dois ficam fora do
`flutter analyze` da raiz e do `dart analyze` de `benchmark/`.

### Suítes de layout (`layout/*`)

Paginação com o medidor falso (`FakeTextMeasurer` e `FakeClock`): Dart puro,
determinística, sem `dart:ui` (o benchmark nunca importa `data/flutter_*`; um
teste varre `lib`, `bin` e `tool`). O checksum soma páginas, linhas de texto e
itens de pintura (no `layout/steps-4ms`, também `budgetOverruns`). Os
`layout/*` caem em ~25–40 ms nativos: `chapter-large-256kib` e `steps-4ms`
(256 KiB), `repaginate-font-size` (96 KiB num só paginador: 16 px, 20 px e
de novo 16 px, trocando o estilo por `reconfigure`; a volta sai do cache),
`hyphenate-long-text` (192 KiB), `fragment-many-breaks` (2.000 parágrafos),
`table-large` (300 x 8) e os `spine-hm-*` (~30 ms). O spread em instruções
(`perf`, duas execuções de 4 ciclos) fica em <= 0,0005%. O capítulo de
1 MiB (o mesmo XHTML sintético com a folha da editora, paginado inteiro
com o medidor falso) não é suíte (passaria do ciclo de 50 ms); medido à
mão em 2026-11-27 (AOT, i5-11400H, 12 execuções): 965 páginas,
mediana ~195 ms (mínimo ~171 ms).

`scroll-chapter-800`, `scroll-list-800` e `scroll-floats-800` montam um capítulo
de 800 parágrafos em rolagem, em passos de 4 ms simulados, até o fim;
`scroll-first-window` para em `LayoutStep.targetReady` no começo dele: é o
trabalho até a primeira tela poder aparecer (#134).

### Suítes de leitura (`reading/*`)

Dart puro, determinísticas, no gate de instruções como as demais (SP7):

| benchmark | o que mede |
|---|---|
| `reading/worker-open-hm` | a passagem de abertura do capítulo no worker (casamento, cascata, `linkPass` e `ReadingText`) sobre os 10 livros `hm/*`; `-base` é a mesma passagem sem `linkPass` nem `ReadingText`, e a razão entre os dois é o custo da leitura (+3,6% a +4,1%) |
| `reading/worker-restyle-hm` | um `restyle` de métricas que refaz o texto de leitura; `-base` sem o texto; `-reuse` confere e reaproveita o texto quando a estrutura não muda (+1,6% sobre `-base`) |
| `reading/worker-stats-toc` | a passagem `stats()` da abertura (como `reading/worker-stats-hm`) num livro sintético de 8 arquivos com 64 títulos cada, todos com âncora no sumário: o custo de achar o lugar das entradas |
| `reading/text-build-large` | `linkPass` + `ReadingText` sobre o XHTML sintético de 1 MiB (~33 ms nativos) |
| `reading/notes-detect` | capítulo sintético com 500 notas (250 `aside` semânticos, 250 `<sup><a>` com link de volta): `linkPass`, `classifyNote` e `extractNote` por chamada (~12 ms); lança se não achar as 500 |

O livro `hm/notes-epub2` (EPUB 2 com as notas num arquivo separado, sem
marcação semântica) entra nas suítes de container, documento, estilo e
layout (`*/spine-hm-notes-epub2`) e na conservação do texto.

**Custos da re-ancoragem em lote** (issue #18; `dart compile exe
tool/anchor_costs.dart -o /tmp/anchor_costs && /tmp/anchor_costs
[--repeats n]`, dentro de `benchmark/`): não é suíte (um lote de 500
citações passa do ciclo de 50 ms). Imprime o `matchQuotes` de 500 citações
de 80 unidades num capítulo de 16 KiB a 1 MiB (por tipo: com contexto, sem
contexto, inexistentes, mistura) e, sobre o `IsolateChapterSource` real,
lotes com e sem dica: o maior trecho síncrono do orquestrador no raiz, o
maior atraso do laço de eventos do raiz (sonda de `Timer` de 1 ms), o
tempo total, o tempo de worker por `QuoteRequest` e a latência de um
`chapter` `target` pedido durante o lote, contra a mesma sem lote.

**Calibração das notas** (`dart run tool/calibrate_notes.dart`, dentro de
`benchmark/`): mede a heurística de notas numa grade de limiares (texto da
chamada × tamanho do alvo) e imprime **só agregados** (contagens, precisão e
revocação por célula), nunca títulos, nomes de arquivo ou trechos. Lê o
corpus privado (`GALLEY_PRIVATE_CORPUS`) ou, com `--public <dir>` (ou
`GALLEY_PUBLIC_CORPUS`), os `.epub` de um diretório local, sem baixar nada;
`--proxy` liga o gabarito de apoio (texto curto, sobrescrito e link de
volta) para livros sem marcação semântica. Sem corpus, sai com 2. Os
resultados da última calibração estão em `docs/PENDENCIAS.md` (SP7).

### O modo `flutter-layout` (medidor real, informativo)

As suítes `layout/*` usam o medidor falso; o custo real do layout (shaping
do SkParagraph, HarfBuzz, ICU) só aparece com o `FlutterTextMeasurer`, que
precisa do motor do Flutter. O modo compila o app de `flutter_layout/`
(`flutter build linux --profile`, AOT) nos checkouts de `--base` e
`--head` e roda cada benchmark como o `ab`: `k` calibrado no head para
~500 ms por amostra (no mínimo 2: a 1ª iteração esquenta e não conta),
`--rounds` (padrão 9) rodadas intercaladas em ordem alternada, mediana por
iteração e IC 95% bootstrap da razão das medianas (um executável por lado:
sem deslocamentos de código). O app tem a interface do `bench_runner`
(`--list`; `--bench <id> --iterations <k> --timing` imprime `ns=` e
`checksum=`; no `steps-4ms`, também `overruns=` e `max-step-ns=`; o tempo
cobre só a paginação, e o checksum de cada iteração, conferido igual em
todas, é calculado fora do cronômetro) e, nos `flutter/*`, sai sem
desenhar nada (nenhum `runApp`; os `render/*` montam o leitor, abaixo). Sem `DISPLAY`/`WAYLAND_DISPLAY` (o CI), o
app roda sob `xvfb-run -a`. A base sem `benchmark/flutter_layout/` entra
como `added`.

**Informativo:** sai com 0 mesmo com `regressed` ou checksum divergente entre
base e head; 70 só se a medição falhar (app que cai, saída inesperada,
checksum instável num lado). Virar gate depende de decisão registrada, com
base nos números abaixo e no histórico do Bencher (`github-ubuntu-flutter`).

Benchmarks (página 412 × 800 px, margens de 24 px, Noto Serif embutida como
asset do app — o subconjunto latino de `test/fixtures/fonts/`, registrado
pelo `FlutterFontLoader`; as famílias genéricas apontam para ela, então
nenhuma fonte do sistema entra):

- `flutter/chapter-large`: capítulo de 100 mil palavras sintéticas
  (pseudo-português determinístico, parágrafos de 120 palavras, um título a
  cada 20), paginado inteiro;
- `flutter/relayout-width`: o mesmo capítulo em 360 px e depois em 412 px
  (`reconfigure`);
- `flutter/hyphenated-justify`: 20 mil palavras em `pt-BR` com
  `text-align: justify` e `hyphens: auto` (padrões `pt` do catálogo), em
  360 px;
- `flutter/steps-4ms`: o capítulo grande em passos de 4.000 µs com o
  `StopwatchClock` (relógio real). Além do tempo, o BMF leva
  `flutter/steps-4ms/budget-overruns` (`count`: passos acima do orçamento, o
  pior das iterações medidas — com `k` = 2, a única; o relatório mostra
  quantas foram) e `flutter/steps-4ms/max-step` (`wall-time-ns`: o maior
  passo).

O checksum sai **só do índice de páginas**: o número de páginas e a posição
onde cada uma começa (`indexChecksum`, sem refazer páginas). Ele é
invariante ao orçamento e ao relógio: com o `StopwatchClock`, o tamanho dos
pedaços de medição (`chunkChars`) varia com o custo observado e, com ele, o
número de `TextLinesItem` por página (um por pedaço), mas as quebras não
(F-17). Por isso os itens de pintura ficam de fora, e o checksum do
`steps-4ms` é o mesmo do `chapter-large`. O teste
`flutter_layout/test/checksum_test.dart` (medidor falso, custos de 0 a
10 µs por caractere) garante isso.

Números de referência (2026-11-27, máquina do mantenedor, Flutter 3.47.5,
`--base origin/main --head HEAD`, medianas de 9 rodadas):

| benchmark | tempo por iteração | estouros (4 ms) | maior passo |
|---|---:|---:|---:|
| `flutter/chapter-large` (100 mil palavras, 1 capítulo) | 299 ms | — | — |
| `flutter/relayout-width` (360 px + 412 px) | 542 ms | — | — |
| `flutter/hyphenated-justify` (20 mil palavras) | 181 ms | — | — |
| `flutter/steps-4ms` | 276 ms | 3 | 4,07 ms |

No CI (`ubuntu-latest`, xvfb, validação do fix round 1 da Task 19):
`chapter-large` 256 ms, `relayout-width` 520 ms, `hyphenated-justify`
156 ms, `steps-4ms` 258 ms com 1–3 estouros e maior passo de 4,1–4,2 ms
(`k` = 3: 2 iterações medidas). Um A/A (`--base HEAD --head HEAD`) no CI
deu `inconclusive_or_ok` em todos, com ICs dentro de −3,6% … +1,5%; o job
inteiro (duas compilações em perfil e as duas medições) levou ~4 min. Na
máquina do mantenedor com outras cargas, o A/A abriu ICs de até
−12,5% … +10,6%. Os estouros ficam no limite (a unidade mínima passa um
pouco dos 4 ms), sem passos longos.

### Benchmarks de render (`render/*`, informativos)

O mesmo app (`flutter_layout/`) tem também os benchmarks de **render**: o
leitor inteiro (`GalleyController` + `GalleyReader`, worker em isolate,
medidor real, pintura) abre um livro grande sintético (40 capítulos de 15 mil
palavras, ~4,4 MiB de XHTML, gerado em memória por `render_book.dart`; nada
do corpus privado) numa área de 412 × 720 px (900 × 720 no lado a lado) e
mede os quadros por `addTimingsCallback`. Rodam **uma vez** por execução
(sem calibração; o `--iterations` da interface é ignorado), 3 execuções por
lado e benchmark, e imprimem uma linha `metric=<id>/<medida> value=<n>
unit=<us|count|bytes>` por medida (`parseFlutterRun` as lê; `ns=` é a
duração da execução e `checksum=0`). O relatório traz a mediana de cada
medida em base e head; `regressed` (informativo) marca jank ou estouros de
fatia do head acima da base em pelo menos 2 e 10%. O raster é por software
(`xvfb-run`): o jank absoluto só vale para comparar base e head, e o que vale
em aparelho vem do checklist manual abaixo.

| benchmark | o que mede |
|---|---|
| `render/first-page` | do `open` ao primeiro quadro com a página pintada (µs) |
| `render/open-jank` | quadros, jank (`vsyncOverhead` + build ou raster acima de 16,67 ms), maior quadro, `vsync-overhead-max`/`-p99` e p50/p90/p99 de build e raster do `open` até o worker entregar as estatísticas de todos os capítulos (inclui a coleta de lixo do grupo de isolates), e `until-stats` |
| `render/chapter-receive` | capítulos de 100 KiB e de 1 MiB de XHTML: pedido → resposta no raiz menos o cálculo que o worker informa (cópia + desserialização; `ChapterTiming`), o cálculo do worker, o maior quadro e `vsync-overhead-max` durante a recepção (quadros forçados); mediana de 5 pedidos, mais `first-receive-*` (o primeiro, a frio) |
| `render/page-turn` | 60 viradas `slide`: quadros, jank, p50/p90/p99 de build e raster |
| `render/scroll` | rolagem animada de 20 telas, as mesmas medidas |
| `render/theme-switch` | 20 trocas claro ↔ escuro no lado a lado (6 páginas montadas, a partir do meio de um capítulo): jank, maior quadro e `until-p50`/`until-max` (a troca até toda página montada ter a geração de cor nova na tela, N3) |
| `render/rss` | `ProcessInfo.currentRss` depois de abrir e depois de 100 viradas, e `maxRss` |
| `render/selection-drag` | 60 quadros de arraste de alça: `query` (`positionAt` + `rectsFor`), `select` e build/raster das camadas por quadro (p50/p90/max); meta < 1 ms por quadro (SP7) |
| `render/note-open` | do toque na chamada ao fragmento pintado no `GalleyNoteView`: `first` (a frio), `p50` e `max` de 5 toques; limite 100 ms; quantizado pelo vsync (SP7) |
| `render/note-open-other-file` | o mesmo com notas de fim num arquivo próprio (~250 KiB, 400 notas, último item do spine, fora da janela de leitura) e cada toque numa chamada diferente (todos vão ao worker): `first` (lê e casa o arquivo), `p50` e `max` das 5 seguintes (o worker guarda o último arquivo de notas); limite 100 ms (SP7) |

Os benchmarks que passam pela abertura (`open-jank`, `page-turn`, `scroll`,
`theme-switch`) trazem também `slice-overruns` (fatias do agendador acima do
orçamento de 4 ms, só durante a medição) e `max-slice` (o maior trabalho
síncrono de uma fatia **desde a abertura do livro**: o contador não zera; nos
que vêm depois da abertura, `max-slice-before` traz o valor no início da
medição).
Ao interpretar um estouro: o agendador mede o trabalho síncrono da fatia
inteira, e o tempo de um ouvinte de `changes` (a `PageStore`, a rolagem, o
app) roda dentro dela; um estouro pode ser do ouvinte, não do layout.

O app lê, além da API pública, partes internas do motor (regra A13; só ali,
o `benchmark/` Dart continua sem importar Flutter nem `galley.dart`): o
`timings` do supervisor (`ChapterTiming`), a geração de cor da `PageStore`,
`statsDelivered` e os contadores `sliceOverruns`/`maxSliceMicros` do
agendador.

BMF (testbed `github-ubuntu-flutter`; só o head): `render/first-page`
(`first-page-us`), `render/open-jank` (`open-jank-frames`),
`render/chapter-receive-100k` e `-1m` (`chapter-receive-us`),
`render/page-turn` e `render/scroll` (`frame-build-p90-us`,
`frame-raster-p90-us`, `jank-frames`), `render/theme-switch`
(`theme-switch-max-frame-us`, `jank-frames`), `render/rss` e
`render/rss-after-open` (`rss-bytes`) e `render/<id>/slice-overruns`
(`count`).

Números de referência (2026-12-01, máquina do mantenedor, `xvfb-run`,
Impeller por software, uma execução; variam de uma execução para outra):

| benchmark | resultado |
|---|---|
| `render/first-page` | 0,6 a 0,8 s |
| `render/open-jank` | 38 a 50 quadros, 0 a 2 com jank; o maior quadro (63 ms) é atraso da thread de UI depois do vsync (`vsync-overhead-max`), não build nem raster; 0 a 1 estouro de fatia; `until-stats` 0,6 s |
| `render/chapter-receive` | 100 KiB: 1,3 ms (a frio, 8,8 ms); 1 MiB: 1,9 ms (a frio, 2,0 ms); cálculo do worker de 0,1 a 2 ms; atraso do vsync durante a recepção de até 80 ms numa execução (e 2 ms em outra) |
| `render/page-turn` | 60 viradas, 0 a 7 quadros com jank (atraso do vsync máximo 49 ms, p99 12 ms), 0 a 4 estouros de fatia, maior fatia 2,7 a 3,6 ms |
| `render/scroll` | 20 telas, 0 jank, atraso do vsync máximo 12 ms, 6 a 7 estouros de fatia, maior fatia 4,6 a 5,5 ms |
| `render/theme-switch` | 20 trocas, 6 páginas, 0 jank, maior quadro 3 ms, cor nova na tela p50 55 a 62 ms e máximo 105 a 186 ms |
| `render/rss` | ~280 MiB depois de abrir e depois de 100 viradas, pico ~285 MiB |

O jank conta o quadro em que `vsyncOverhead + build` ou o raster passa de
16,67 ms: o `vsyncOverhead` é o atraso da thread de UI entre o vsync e o
começo do build (desserializar a resposta do worker, coleta de lixo, tarefas
de mensagem), que o build sozinho não vê. Por isso uma recepção de capítulo
que trava a UI aparece como jank e em `vsync-overhead-max`, mesmo com build
e raster pequenos. As esperas do benchmark (`tick()`) têm granularidade de
~16 ms: os tempos medidos por espera (`until-p50`, `until-max`,
`until-stats`) ficam arredondados para cima nessa ordem. Nos benchmarks
depois da abertura, `max-slice-before` é o maior da abertura: se
`max-slice` é igual a ele, nenhuma fatia da medição o superou.

Os estouros de fatia (maior fatia de 5,5 ms na rolagem contra o orçamento de
4 ms) estão registrados em `docs/PENDENCIAS.md` (SP6, desempenho).

Histórico do `size` (APK arm64, Flutter 3.47.5): 2.556.204 bytes (2,44 MiB)
com o leitor inteiro no SP6; 3.080.492 (2,94 MiB) com a seleção e as notas da
7a; 3.277.100 (3,13 MiB) na 0.2.2. Esses saltos são múltiplos de 64 KiB (os
"+512 KiB" da 7a são oito degraus de 64 KiB, não um alinhamento de 512 KiB);
por isso o teto passou a valer sobre o conteúdo do `libapp.so`. Na 0.2.2, o
conteúdo era 3.277.744 bytes (3.233.216 com os wrappers no `without_galley`).
Com os padrões de hifenização em deflate e sem os comentários dos `.tex`
sob MIT (0.3.0), caiu para 3.005.344 bytes (2,87 MiB); o download (brotli)
fica em ~1,04 MiB (1.088.076 bytes). No lançamento da 0.3.0 eram 3.660.896
bytes; o mesmo código no Flutter 3.50.4 dá 3.677.248 (+16.352, do
SDK), e o teto de 3,5 MiB (3.670.016) subiu 16 KiB por isso, até o
`package:xml` sair do pacote, na 0.4: de
3.686.224 para 3.548.064 bytes (3,38 MiB).

Caça a ganhos baratos no código Dart (0.3.0, `--analyze-size` do
`with_galley`; critério: ≥ ~8 KB de `.rodata` + `.text`, sem mudar
comportamento nem API). Nenhum candidato passou:

| Candidato | Medido / estimado | Motivo do descarte |
|---|---:|---|
| Tabela de dobra da busca (`fold_table_data.dart`, strings UTF-16) em deflate | −7.200 B (protótipo medido); brotli +4,9 KB | abaixo do critério e piora o download |
| Avisos de terceiros (`kThirdPartyNotices`) em deflate | 0 no job | o tree-shaking já os tira quando o app não abre a tela de licenças |
| `init:_properties` do parser de propriedades CSS (12,9 KB de instruções) | incerto, < 13 KB | a montagem da tabela de combinadores continua necessária em qualquer forma; refatoração do parser |
| `toString`, `==` e `hashCode` (33 KB + 35 KB somados) | — | mudam comportamento observável da API pública |
| Strings soltas do Galley (~88 KB em centenas de literais de < 1 KB: mensagens de diagnóstico, nomes CSS e de metadados) | — | sem tabela grande para compactar; as mensagens são texto dos diagnósticos públicos |
| Código só de depuração fora de `assert`/`kDebugMode` | 0 | não há (nenhum `print`/`debugPrint`; `conservation.dart` já sai no tree-shaking) |
| `CodeSourceMap` (117 KB) | — | só some com `--obfuscate --split-debug-info`, escolha do app |

#### Aparelho físico (checklist manual, não é gate)

O raster do CI é por software; a decisão sobre jank se apoia em aparelho
real. Em Android e iOS (`flutter run --profile` num app que use o
`example/` ou o app de `flutter_layout/`):

1. Livro grande do corpus público (o EPUB do Gutenberg mais longo, ou o
   sintético: `buildLargeRenderBook`), aberto direto do arquivo.
2. Tempo até a primeira página (cronômetro de tela ou o `Timeline`),
   abertura sem quadros perdidos (overlay de desempenho / DevTools).
3. 100 viradas `slide` e 20 telas de rolagem: jank (quadros acima do
   intervalo de quadro; a meta do SP6 é 4 ms de trabalho do motor por
   quadro).
4. RSS depois da abertura e depois das 100 viradas (`adb shell dumpsys
   meminfo <pacote>` no Android, Instruments no iOS).
5. Troca de tema no lado a lado (tablet ou paisagem), 20 vezes.
6. O mesmo livro no leitor atual do readlivra, como referência.

| data | aparelho | commit | abertura | jank (viradas / rolagem) | RSS | observações |
|---|---|---|---|---|---|---|
| _a preencher_ | | | | | | |

O app tem a sua análise e o seu teste (`cd benchmark/flutter_layout &&
flutter analyze --fatal-infos && flutter test`, também no CI) e fica fora do `flutter analyze` da raiz e do
`dart analyze` de `benchmark/` (`analysis_options.yaml`).

## Abertura a frio e comparação entre branches

Três ferramentas à parte dos modos, para mudanças na leitura do pacote
(container, OPF, NCX, nav). Rode dentro de `benchmark/`:

```
dart run tool/cold_open.dart --metric instructions --steps
dart run tool/cold_open.dart --metric time --runs 200 --wait-quiet 15
dart run tool/open_dump.dart --out /tmp/head.jsonl --hm [<dir|epub>...]
```

- **`cold_open`**: abre `hm/epub2-ncx` e `hm/typography` em AOT, um processo
  por abertura, alternando o Galley e o `epub_plus`. As instruções (`perf`)
  descontam o processo que sai antes de abrir o livro e aceitam a máquina
  ocupada; com `--steps`, saem também por etapa do Galley, pelo `cold_probe`.
  O tempo só vale com a máquina quieta: a ferramenta espera a carga cair a 0,5
  antes de medir e, se não cair no prazo, sai com 1 sem medir.
- **`open_dump`**: grava uma linha JSON por livro com o que a abertura leu
  (metadados, manifest, spine, sumário, capa, hash das fontes desofuscadas e
  diagnósticos, sem o texto das mensagens). Rode na base e no head e compare com `cmp`: os arquivos têm de
  ser iguais. O arquivo traz dados dos livros; não o publique se forem
  privados.

## Configuração local

- **Contador de instruções com `perf`:** o processo precisa poder usar
  `instructions:u`. Com `perf_event_paranoid=2` (padrão de várias distros)
  isso já funciona para o espaço do usuário. Se aparecer
  "Instruções não medidas", ajuste:
  `sudo sysctl kernel.perf_event_paranoid=1` (temporário) ou grave
  `kernel.perf_event_paranoid = 1` em `/etc/sysctl.d/`. Valgrind
  (`--counter valgrind`) é o contador do CI; `perf` é o local.
- **Corpus privado:** aponte `GALLEY_PRIVATE_CORPUS` para um diretório com
  `.epub` (busca recursiva). Os livros nunca saem da máquina: o relatório e o
  BMF só levam ids anônimos (`sha256` do conteúdo truncado em 12 hex) e
  agregados (`private/aggregate`: mediana e p95). Sem a variável, o modo
  `local` segue sem o corpus privado e avisa.
- **Quando rodar `local`:** após mudanças que mexam em desempenho e antes de
  cada release. Com `--upload` (e `BENCHER_API_KEY` definido) o resultado vai
  ao Bencher no testbed `local-dev`, com o commit medido (`--hash`, o sha do
  `HEAD`) e o branch atual (`--branch`, normalizado; checkout destacado vira
  `main`); sem a chave o upload é pulado com aviso. Com mudanças não
  commitadas (inclusive arquivos novos), o envio é **recusado** com aviso,
  porque o resultado não corresponderia ao commit; o BMF e o relatório saem
  assim mesmo. Commite antes, ou use `--allow-dirty` se souber o que está
  enviando.
- **Cache do corpus público:** `.corpus-cache/` (na raiz do repositório, fora
  do git) guarda os livros baixados, verificados por `sha256`. Enquanto os
  arquivos não forem baixados novamente do espelho da release `corpus-v1`
  (já publicada), esse cache guarda a **única cópia local dos bytes exatos**.
  Não o apague sem necessidade.

## CI (`.github/workflows/`)

- **`bench-pr.yml`** (`pull_request`, sem secrets): o gate `instructions`
  (Valgrind) roda em 4 fatias paralelas e o `ab` (32 rodadas, os mesmos 16
  deslocamentos de código nos dois lados) em 4, com
  `--shard i/n`. No `instructions`, os ids do catálogo, ordenados, são
  repartidos em rodízio; no `ab`, pelo custo medido de cada um
  (`abShardCosts`, em `lib/src/modes/ab.dart`): do mais caro ao mais barato,
  cada um vai para a fatia menos carregada. Caso novo sem custo conta como um
  caso comum e é medido do mesmo jeito; se for caro (25 s ou mais entre a
  linha `ab  <id>` dele e a seguinte no log), ponha o custo lá. A
  base é o `merge-base` entre a base do PR e o head. O índice e o total de
  cada fatia vêm de `strategy.job-index`/`strategy.job-total` (a lista da
  `matrix` só define quantas são). Os jobs finais **`instructions`** e
  **`ab`** juntam as fatias com `.github/scripts/bench-aggregate.sh` (BMF em
  artefato e relatório no resumo do job), conferem que **todas** as fatias
  produziram BMF e concordam no total (senão reprovam: parte do catálogo não
  foi medida) e reprovam se alguma fatia reprovou: são eles os checks
  obrigatórios. Checksum divergente (código 2) passa com aviso se o PR tiver
  o rótulo `output-change-accepted`; regressão (1) ou checksum, com
  `perf-regression-accepted` (ver
  [Aceitar uma regressão intencional](#aceitar-uma-regressão-intencional));
  falha de medição (69, 70) reprova sempre. O catálogo usa só livros
  escritos à mão e sintéticos: não há rede nos gates. O "antes × depois" do PR está no
  resumo desses jobs (relatório do harness, base × head no mesmo job).
- **`bench-flutter-layout.yml`** (`pull_request` opened/synchronize/
  reopened, sem secrets, informativo e não obrigatório): instala `clang cmake
  ninja-build pkg-config libgtk-3-dev xvfb`, mede base (`merge-base`) × head
  com o modo `flutter-layout` e publica o relatório no resumo e o BMF no
  artefato `bench-flutter-layout`. Fica fora do `bench-pr.yml` para não
  rodar de novo (duas compilações) quando um rótulo entra ou sai, nem ser
  cancelado por isso.
- **`bench-pr-upload.yml`** (`workflow_run` do `bench-pr` e do
  `bench-flutter-layout`; cada tipo da matriz só envia o do seu workflow): baixa os
  artefatos, sem checkout nem execução de código do PR, identifica o PR pela
  API do GitHub (PR aberto cujo head é o commit medido; nada vem do
  artefato além do BMF), valida o BMF com `jq` antes de a chave entrar em
  qualquer passo (ids no formato do catálogo, medidas conhecidas, números
  finitos, no máximo 2000 benchmarks e 512 KiB; senão pula com aviso) e
  envia ao Bencher (`--branch pr-<número>`, `--start-point main`, nos
  testbeds `github-ubuntu-valgrind`, `github-ubuntu-ab` e
  `github-ubuntu-flutter`, comentário no PR).
  Sem `BENCHER_API_KEY`, pula com aviso. O GitHub
  só dispara `workflow_run` a partir da cópia do arquivo na branch padrão: o
  envio começa a valer depois do merge.
- **`bench-nightly.yml`** (diário às 06:00 UTC, a cada push na `main` e
  manual): `instructions` (com a regressão gradual contra `bench-baseline`,
  10%, quando a tag existe; sem ela, mede só o head e avisa), `ab` longo (64
  rodadas, 16 deslocamentos, só o head), `flutter-layout` (só o head,
  informativo; como no `ab`, a base é o commit raiz, que não tem o app, e
  tudo entra como `added`), `compare` (só relatório; nunca
  reprova o noturno),
  `size`, `docdiff` (diferencial de documentos; **reprova** o noturno com
  divergência ou erro interno), `wide` (job independente, prazo de 150 min
  por causa da primeira execução sem cache; roda **só na agenda e no
  disparo manual**, nunca a cada push) e o envio de tudo ao Bencher
  (`--branch main`) em jobs sem checkout: instruções em
  `github-ubuntu-valgrind`, A/B em `github-ubuntu-ab` e `flutter-layout` em
  `github-ubuntu-flutter` (os mesmos testbeds do PR, para o
  `--start-point main` do PR trazer este histórico),
  `compare`, `size`, `docdiff` e `wide` em `github-ubuntu-nightly`. Os
  caches de corpus do `compare`, do `docdiff` (mesmo prefixo de chave do
  `compare`, com sufixo próprio no save) e do `wide` usam
  `actions/cache/restore` e `actions/cache/save` com `if: always()`: são
  salvos mesmo se o job falhar (um `crashed`, uma divergência ou o prazo
  estourado), sempre que chegaram livros novos.
- **`bench-ab-layout-check.yml`** (só manual, `workflow_dispatch`): `jobs`
  execuções independentes do `ab` entre `base` e `head` nos benchmarks
  sensíveis ao layout e em dois de controle, com `variants` deslocamentos
  (padrão 16; 1 = sem deslocamentos) e a CPU de cada job no resumo. Serve para conferir o
  gate com um A/A (`head` = `base` + código morto fora do container); ver
  [Deslocamentos de código](#deslocamentos-de-código).

Para medir uma fatia localmente:
`dart run tool/bench.dart instructions --base origin/main --head HEAD --shard 2/4`.

### Trocar o Flutter do CI

Num PR próprio, sem mudança de código do Galley, a cada estável nova:

1. Trocar `FLUTTER_VERSION` no `ci.yml` (goldens, API e integração) e nos
   quatro `bench-*.yml` que o têm. O `device-meter.yml` fica na mínima.
2. Passar os goldens e a superfície da API na versão nova; se uma imagem
   mudar, regerar e conferir a olho.
3. Rodar os testes `slow` que dependem do Dart: `layout_variants_test.dart` e
   `heap_settle_test.dart` (este com `GALLEY_SETTLE_COUNTER=valgrind`).
4. Medir o `size` antes e depois: o teto é absoluto, e a versão nova muda o
   número sem mudança nossa.

Os gates não precisam de base nova: base e head (e a `bench-baseline`, no
noturno) são compilados e medidos no mesmo job, com o mesmo Flutter. Só as
séries do Bencher ganham um degrau no commit da troca. Num PR aberto antes
dela, o próximo push já mede os dois lados na versão nova (o workflow vem do
merge com a `main`); o "Re-run" de uma corrida antiga repete a versão antiga.

## Bencher

O Bencher guarda o histórico e os gráficos, e comenta nos PRs. **Os gates de PR funcionam sem ele**: quem aprova ou reprova é o próprio
harness (base e head medidos no mesmo job, com o mesmo toolchain).

`bencherRun` (`lib/src/bencher.dart`) monta e executa:

```
bencher run --project galley --testbed <testbed> --adapter json --file <bmf> [--branch <b>] [--start-point <p>] [--hash <sha>]
```

A chave de API é lida de `BENCHER_API_KEY` pela própria CLI (não entra na
linha de comando). Sem a chave, o envio é pulado com aviso e não falha. (Os
antigos tokens de API do Bencher, passados com `--token`, estão obsoletos e
não podem mais ser criados: use sempre `BENCHER_API_KEY`.)

Testbeds (o histórico do Bencher é indexado por branch × testbed, por isso
PR e noturno usam o mesmo testbed por tipo de medida):

| Testbed | Medidas | Quem envia |
|---|---|---|
| `github-ubuntu-valgrind` | instruções | PR (`pr-<número>`) e noturno (`main`) |
| `github-ubuntu-ab` | A/B de tempo de parede | PR (`pr-<número>`) e noturno (`main`) |
| `github-ubuntu-flutter` | `flutter-layout` (medidor real, informativo) | PR (`pr-<número>`) e noturno (`main`) |
| `github-ubuntu-nightly` | `compare`, `size`, `wide`, `docdiff` | só o noturno (`main`) |
| `local-dev` | modo `local` | máquina do mantenedor (branch atual) |

### Passo a passo manual do mantenedor (uma vez)

Nada disto é feito pelo código; exige a sua conta.

1. Criar a conta em <https://bencher.dev> e, nela, o projeto **`galley`**
   (slug `galley`, público ou privado, a seu critério).
2. Gerar uma chave de API (API key; a de projeto, `bencher_run_*`, basta,
   pois o projeto já existe) e cadastrá-la como secret do
   repositório no GitHub com o nome **`BENCHER_API_KEY`**
   (Settings > Secrets and variables > Actions). Para rodar `local --upload`,
   exporte a mesma variável no seu shell.
3. Criar os testbeds (o primeiro `bencher run` também os cria sozinho):
   `github-ubuntu-valgrind`, `github-ubuntu-ab`, `github-ubuntu-flutter`,
   `github-ubuntu-nightly` e `local-dev`.
4. Criar os rótulos no repositório (Issues > Labels):
   **`perf-regression-accepted`**, com uma descrição como "Regressão de
   desempenho ou checksum de benchmark aceitos de propósito", e
   **`output-change-accepted`**, como "Checksum de benchmark mudou de
   propósito; regressão continua reprovando".
5. Marcar como **checks obrigatórios** da `main` (Settings > Branches ou
   rulesets): **`bench-pr / instructions`** e **`bench-pr / ab`**. Antes,
   abra um PR inócuo (ex.: um comentário em `lib/`) para exercitar no CI a
   comparação base × head pela primeira vez e conferir o tempo de parede.

O Bencher é **só histórico**: o noturno envia para `--branch main`, e os PRs
para `--branch pr-<número> --start-point main`. Não há thresholds a configurar nele:
todos os limites são verificados pelo próprio harness.

### Aceitar uma regressão intencional

Os gates são determinísticos: rodar de novo não muda o resultado. Quando a
regressão ou a mudança de checksum é **de propósito**, há dois caminhos:

- **A carga do benchmark mudou** (o benchmark passou a fazer outro trabalho:
  livro de entrada diferente, outra API medida, correção de um benchmark
  que media errado): dê a ele um **id novo** (ex.:
  `container/deobfuscate-idpf-v2`) e remova o antigo. Ele aparece como
  `added`/`removed`, não como regressão, e o histórico do Bencher não mistura
  duas séries diferentes sob o mesmo nome. Esta é a regra; os rótulos abaixo
  não a substituem.
- **O código do Galley mudou de propósito**: quem tem **acesso de escrita**
  aplica ao PR o rótulo do caso.

  | Rótulo | Checksum divergente | Regressão |
  |---|---|---|
  | **`output-change-accepted`** | aceita | reprova |
  | **`perf-regression-accepted`** | aceita | aceita |

  Use `output-change-accepted` quando só o resultado mudou (ex.: um
  diagnóstico novo entra em `book.diagnostics`), e
  `perf-regression-accepted` quando o código ficou mais caro (ex.: a abertura
  passa a fazer mais trabalho, como no SP3).

Aplicar ou tirar um rótulo roda o `bench-pr` de novo. Os agregadores
`instructions` e `ab` leem os rótulos do evento `pull_request` (metadado,
nunca do código do PR), relatam tudo e aprovam com um aviso; o resumo lista o
que foi aceito e por qual rótulo. Falhas de medição (69, 70) continuam
reprovando. Justifique no PR o que foi aceito e por quê.

O custo é comparado também nos casos com checksum divergente, mas o código de
saída 2 encobre uma regressão na mesma fatia. Por isso o agregador lê as duas
coisas do relatório e as confere com a última linha dele
(`<!-- galley-gate regressed=N checksum=M -->`). Se o relatório falta ou não
bate, `output-change-accepted` não aprova.

Uma regressão aceita no PR também conta na regressão gradual do noturno
(10% desde `bench-baseline`): se ela for grande, mova a tag depois do merge
(ver abaixo).

### Regressão gradual: a tag `bench-baseline`

O acúmulo de regressão desde um marco fixo (10%) é verificado pelo harness,
**só no job noturno**, nunca no PR:

```
dart run tool/bench.dart instructions --base bench-baseline --head HEAD --threshold 0.10
```

Base e head são medidos no mesmo job, com o mesmo toolchain (determinístico),
sem depender do histórico do Bencher. O marco é a **tag git `bench-baseline`**.
Como `d4ef38a` (merge do SP1) ainda não tem `benchmark/`, o marco inicial é o
**commit de merge do SP2 na `main`**; o mantenedor cria a tag logo após o
merge:

```
git tag -f bench-baseline <sha-do-merge-do-SP2> && git push -f origin bench-baseline
```

#### Atualizar o baseline (a cada release ou ao aceitar uma regressão)

Ao lançar uma release, ou ao aceitar de propósito uma regressão, mova a tag
com o mesmo comando, usando o sha novo. Registre o sha e o motivo no PR da
release. O job noturno precisa de `fetch-depth: 0` (ou ao menos da tag) para
resolver `bench-baseline`.

## Expansão permanente

Cada subprojeto acrescenta ao benchmark as métricas e comparações das etapas
que criar. Ao concluir um subprojeto, esta lista deve ser cumprida:

- [x] **SP3, documento:** parsing de XHTML. Catálogo (cada ciclo de 10–50 ms
      nativos): `document/build-large-1mib` (XHTML sintético textual de 1 MiB, um
      capítulo de romance, com tabelas, *ruby*, MathML, `style=` e
      `epub:type`), `document/build-dense-256kib` (denso em marcação, pouco
      texto: pega regressão por elemento/atributo),
      `document/query-id-class`, `document/build-tolerant` (documento
      malformado), `document/transfer-large` (`Isolate.run` que faz o
      parse de 1 MiB e devolve a árvore: mede parse + spawn + transferência;
      a diferença para `document/build-large-1mib` estima o custo do envio) e `document/parse-spine-hm-<livro>` (todos os
      documentos do spine de cada livro `hm/*` não malformado). Comparação
      informativa, sem gate, no `compare`: `parseDocumentBytes` ×
      `XmlDocument.parse` (entidades HTML5) em cada livro `hm/*`, no XHTML
      textual (`synthetic/xhtml-1mib`) e no denso (`synthetic/dense-256kib`), com `wall-time-ns` e
      `peak-rss-bytes` em `compare/galley-document/parse/<doc>` e
      `compare/xml-dom/parse/<doc>`. Teto de memória no pacote `galley`:
      `test/features/document/memory_counter_test.dart`
      (`retainedBytes` ÷ bytes do XHTML ≤ K). Diferencial noturno, que
      reprova: `docdiff` (árvore × DOM do `package:xml` no corpus
      público); o `wide` parseia todos os documentos do spine.
- [x] **SP4, estilo:** cascata e seletores. Catálogo: `style/parse-sheet-256kib`
      (`buildStyleSheet` sobre uma folha sintética de 256 KiB),
      `style/full-large-1mib` (`matchDocument` + `restyle` do XHTML sintético
      de 1 MiB com a folha de editora de ~40 KiB, contexto aquecido no `setUp`,
      como num capítulo N), `style/restyle-large-1mib` (só o `restyle` sobre o
      casamento guardado, com Literata, tamanho 1,2 e tema escuro),
      `style/match-descendant-heavy` (2.000 regras descendentes no mesmo XHTML)
      e `style/spine-hm-<livro>` (`styleDocument` em todo o spine de cada livro
      `hm/*` bem formado). Ciclos de ~30–40 ms nativos, salvo `restyle-large-1mib` (~4 ms, um único `restyle`), `full-large-1mib`
      (~59 ms) e `match-descendant-heavy` (~75 ms), cujo trabalho prescrito
      (1 MiB, 2.000 regras) não cabe em 50 ms. **Meta da spec como registro
      permanente:** o `restyle` custa no máximo 1/5 do estilo completo do mesmo
      capítulo; `test/suites_style_test.dart` (tag `slow`, `-t slow`) conta as
      instruções das duas suítes (casamento + um `restyle` contra um `restyle`)
      e exige razão ≥ 5. Comparação informativa,
      sem gate, no `compare`: `buildStyleSheet` × `parse` do `package:csslib`
      (versão fixada em `pubspec.yaml`, só aqui, nunca no pacote `galley`) em
      `hm/publisher-css`, nos livros do corpus público e em
      `synthetic/css-256kib`, com `wall-time-ns` e `peak-rss-bytes` em
      `compare/galley-css/parse/<livro>` e `compare/csslib/parse/<livro>`.
      Teto de memória no pacote `galley`:
      `test/features/style/memory_counter_test.dart`. Razão `full`/`restyle`
      medida (registro permanente, acima). O `wide` estiliza todos os
      documentos do spine (`wide/documents-styled`); erro interno de estilo
      reprova (`crashed`).
- [x] **SP5, layout:** paginação, repaginação ao mudar a fonte, medição
      fatiada. Catálogo `layout/*` (medidor falso, Dart puro):
      `layout/chapter-large-256kib`, `layout/repaginate-font-size`,
      `layout/fragment-many-breaks`, `layout/table-large`,
      `layout/tables-many`,
      `layout/hyphenate-long-text`, `layout/spine-hm-<livro>` e
      `layout/steps-4ms` (com `budgetOverruns` no checksum). No SP7 o
      `layout/spine-hm-notes` virou `layout/spine-hm-notes-v2`: as notas
      de rodapé semânticas referidas no mesmo arquivo saem do fluxo, e a
      carga mudou. Modo
      `flutter-layout` (medidor real, app Linux em profile, informativo
      até decisão registrada). Tetos de memória do layout:
      `test/features/layout/memory_counter_test.dart`. O `wide` pagina o
      spine e confere a conservação de elementos (reprova em erro interno
      do layout ou em falha de conservação). Validação do gate `ab` com
      deslocamentos de código: tabelas acima.
- [x] **SP6, render e API:** catálogo `render/*` (`first-page`, `open-jank`,
      `chapter-receive`, `page-turn`, `scroll`, `theme-switch`, `rss`, no
      modo `flutter-layout`, informativo), checklist manual de aparelho
      físico (tabela ainda vazia) e o app `with_galley` exercitando o
      leitor completo no job `size`. **Fora do SP6:** compatibilidade visual
      contra o Chromium, comparação com os leitores que renderizam e os
      números de aparelho físico (ver `docs/PENDENCIAS.md`).
- [x] **SP7a, recursos de leitura (seleção, marcações, notas, texto de
      leitura):** catálogo `reading/*` (`reading/worker-open-hm` e
      `-base`, `reading/worker-restyle-hm` e `-base` (mais `-reuse`),
      `reading/text-build-large`, `reading/notes-detect`), no gate de
      instruções; `render/selection-drag`, `render/note-open` e
      `render/note-open-other-file` no `flutter-layout` (informativos). `layout/spine-hm-notes` →
      `layout/spine-hm-notes-v2` (carga mudou: notas semânticas saem do
      fluxo). Livro novo `hm/notes-epub2` em todas as suítes de spine e na
      conservação. Calibração das notas com `tool/calibrate_notes.dart`
      (só agregados). Conservação do texto de leitura no `wide`
      (`textFailures`, ainda informativo; proposta de gate em
      `docs/PENDENCIAS.md`).
      **Checklist do PR:** gates de instruções e `ab` verdes, ou a
      regressão aceita **só pelo usuário** (rótulo
      `perf-regression-accepted`, com a causa por commit no PR; nunca
      aplicado pelo implementador); id novo (`-v2`) quando a carga muda;
      mudanças de paginação nos instantâneos registradas no PR. Na 7a, 12
      `layout/*` passaram de 0,5% (pior `table-large` +1,53%; causa e plano
      em `docs/PENDENCIAS.md`, SP7).
- [x] **SP7b, busca e TTS:** `reading/normalize-large`,
      `reading/search-common` (termo comum, teto de 1.001 resultados),
      `reading/search-rare` (termo raro, 4 capítulos de 1 MiB, normalização
      já em cache), `reading/search-rare-cold` (o mesmo com a normalização),
      `reading/sentences-large` e `reading/worker-stats-hm` (monta o texto
      de leitura nos 10 livros `hm/*`), no gate de instruções;
      `render/search-book` no `flutter-layout` (informativo): livro
      sintético (12 capítulos de ~1 MiB, `target` pedido a cada 25 ms
      **durante** a busca) ou, com `GALLEY_SEARCH_BOOK=<epub>` (e
      `GALLEY_SEARCH_TERM=<termo>`), o maior livro do corpus; mede
      `first-hit`, `done`, `found`, as mesmas após o `restyle`,
      `max-target-wait`, `text-cache-limited` e `jank-frames`.
      **Metas:** busca < 5 ms por capítulo grande (quente) e espera do
      `target` ≤ 16 ms. **Medidas:** quente 2,8 ms por capítulo de 1 MiB
      (`search-rare` 11,2 ms nos 4); frio 18,8 ms (normalizar ~15 + varrer
      ~3; `search-rare-cold` 75,1 ms), então a meta de 5 ms vale só para o
      quente; no sintético de ~1 MiB por capítulo o `target` esperou 14,4 a
      18,2 ms (acima de 16 ms em 3 de 4 execuções); no maior livro do corpus
      (Gutenberg #71280, "Lexicon Latinum", 90 capítulos, 4,1 milhões de
      caracteres) 1,0 a 7,8 ms, `jank-frames` 0. Custos reproduzíveis com
      `dart compile exe tool/search_costs.dart -o /tmp/search_costs &&
      /tmp/search_costs [--term t] <epub|diretório>...` (corpus público: frio
      p99 2,9 ms e máx 8,8 ms por capítulo). Custo do `readInfo` por livro,
      base x head à mão: `dart compile exe tool/read_info_files.dart -o
      /tmp/ri && /tmp/ri <epub>...` (livros só pelo id anônimo). A tabela de
      dobra de caixa e acentos da busca é gerada por `tool/unicode_fold/`
      (raiz do repo; `dart analyze --fatal-infos tool/unicode_fold`, pois o
      `analysis_options.yaml` exclui `tool/**`). Números e pendências em
      `docs/PENDENCIAS.md` (SP7b).
      **Passo do maior livro** (obrigatório na aceitação):
      `GALLEY_SEARCH_BOOK=<epub> xvfb-run -a
      build/linux/x64/profile/bundle/galley_flutter_layout --bench
      render/search-book --iterations 2 --timing`, dentro de
      `benchmark/flutter_layout`, depois de `flutter build linux --profile`
      (com o `PATH` sem o `depot_tools`).
      **Checklist do PR:** gates de instruções e `ab` verdes, ou a
      regressão aceita **só pelo usuário** (`reading/text-build-large`
      +0,95% e `reading/worker-restyle-hm` +0,85% em instruções, pelas
      faixas de idioma por nó que o spec exige); registrar o delta de
      tamanho (+3,00 MiB), o resultado no maior livro e o desvio do
      `token`.
- [x] **Metadados do livro (beta 0.1.0):** 17 ids novos em `container/*`.
      **11 `container/read-info-<livro>`** (`readInfo` sobre cada livro
      `hm/*`, mesmas repetições do `open`; checksum = títulos + diagnósticos +
      capa), **`container/shelf-300`** e **`container/shelf-300-with-cover`**
      (300 `readInfoFromBytes` em rodízio, sem e com `withCover`),
      **`container/cover-page-scan`** (~1 KiB) e
      **`container/cover-page-scan-64k`** (página de capa no teto de 64 KiB),
      **`container/description-text-large`** (sinopse escapada de ~16 KiB) e
      **`container/metadata-json-roundtrip`** (metadados do OPF de 6.000
      itens, 1.500 voltas `toJson`/`fromJson` por execução).
      **Mistura D10 da estante:** os 11 livros `hm/*` (sem capa declarada), um
      livro com `cover-image` (JPEG de cabeçalho 600x900) e um com
      `META-INF/rights.xml` (DRM), em rodízio até 300 leituras; os dois
      livros extras são montados no `setUp`. Checksum da estante = livros com
      `drmProtected` + livros com capa (46).
      **Corpus de capas** (`test/features/container/cover_corpus_test.dart`,
      só agregados): acervo do usuário (`GALLEY_USER_EPUBS=<dir>`) 26/26 com
      capa (os 3 sem imagem dão `null`); corpus público
      (`GALLEY_PUBLIC_CORPUS=1`, `.corpus-cache/`) 18/18 `cover-image`
      mantidas e, com `skipDeclared` nos 333 livros com capa declarada,
      327 iguais, 0 diferentes e 6 sem resultado (3 páginas de miolo com
      retrato e texto, sem marca de capa, e 3 letreiros recusados pelo filtro
      de tamanho/proporção; nenhuma capa real perdida).
      **Medidas** (gate de instruções contra a `main`): `read-info` custa
      menos que `open` nos 11 livros; `shelf-300-with-cover` +0,2% sobre
      `shelf-300`. Os livros EPUB 3 melhoram (de -9% a -28%, pelo ganho do
      `_load`, do parser e do `const` no `nav_parser`); os EPUB 2 regridem
      pelo passo 5 da capa, que lê uma página XHTML na abertura:
      `open-epub2-ncx` +32,4%, `open-notes-epub2` +46,8%,
      `open-read-spine-epub2-ncx` +29,3% e `open-read-spine-notes-epub2`
      +40,7% (A/B: +35,9% e +57,6%). Os `open-*` e `open-read-spine-*` também
      divergem no checksum: +1 diagnóstico `cover.none` (info) por abertura de
      livro sem capa; o baseline precisa ser atualizado no merge.
      **Checklist do PR:** gates de instruções e `ab` verdes, ou a regressão
      aceita **só pelo usuário** (rótulo `perf-regression-accepted`, com a
      causa por commit e os números acima no PR; nunca aplicado pelo
      implementador); atualizar o baseline de checksum dos `open-*` pelo
      `cover.none`; registrar o placar de capas e os deltas.
- [x] **Âncoras por citação (0.2.3):** `reading/quotes-1m-500-mix` (500
      citações de 80 unidades num capítulo de 1 MiB com os normalizados
      prontos: metade com contexto, 4 de 10 sem, 1 de 10 ausente; checksum
      = posições, pontuações e empates) e `reading/quotes-8k-batch` (lote de
      1.000 citações ausentes pelo `ChapterPipeline` real, um pedido por
      capítulo de 8 KiB em 3 capítulos, um `token` por lote; checksum =
      citações sem casamento), no gate de instruções. Com a memória de
      normalização por lote e o laço do `_findAll` ajustado: 345,9 → 282,1 M
      (−18%) e 153,4 → 69,6 M (−55%) por iteração. O `tool/anchor_costs.dart`
      aceita `--only <caso>`.
- [x] **Recursos sem ler o arquivo inteiro (0.2.3):**
      `reading/image-sizes-large` (dimensões de um JPEG de 2 MiB
      incompressível, deflate, pelo `ChapterPipeline`; checksum = largura e
      altura) e `reading/font-digest-1mib` (o digest de uma fonte de 1 MiB
      para o cache de fontes; checksum = tamanho do digest), no gate de
      instruções. Com o `ZipArchive.readPrefix`: 51,5 → 0,13 M por iteração
      (−99,7%); com o digest pelo diretório central (`<crc32>-<tamanho>`,
      sem ler nem SHA-1): 197,0 M → ~4 mil. Com ~4 mil instruções por
      iteração, o ruído do processo inteiro entre execuções iguais (~4 mil:
      a libc relê o `/proc/self/maps`, de tamanho variável) dava ±50% no
      gate sem mudança no código (PR #77); agora cada iteração repete o
      pedido (`kFontDigestRepeats` = 2.000 digests, `kImageSizesRepeats`
      = 10 dimensões) e as duas ficam na casa dos milhões; os checksums
      somam os pedidos. Com a régua nova, os ids mudaram para
      `reading/font-digest-1mib-x2000` e `reading/image-sizes-large-x10`
      (no gate, os antigos saem como `removed` e os novos entram como
      `added`; no Bencher, série nova).

## Futuro: máquina dedicada

Decisão registrada: o runner dedicado **não** faz parte do SP2; é uma adição
futura. Pode ser uma VM no Proxmox (núcleos fixos, `cpu: host`, memória fixa,
isolada da produção) ou um servidor físico de entrada. Entraria como testbed
novo no Bencher e assumiria o modo `local` de forma agendada, com o corpus
privado. Até lá, o modo `local` roda na máquina do mantenedor. O serviço de
dispositivos físicos ficou pendente depois do SP6 (`docs/PENDENCIAS.md`).
