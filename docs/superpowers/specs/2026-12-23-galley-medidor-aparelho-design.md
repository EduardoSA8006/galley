# Medidor em aparelho: versões do Galley e comparação com outros leitores

Data: 2026-12-23. Estado: **aprovada pelo usuário em 2026-12-23**, depois de
uma checagem independente. Cada escolha traz a origem: *(decidido pelo usuário,
2026-12-23)* ou *(decisão do desenho)*, aprovada junto com a spec.

Plano: `docs/superpowers/plans/2026-12-23-galley-medidor-aparelho.md`.

Todo número traz a origem: **[M]** medido, **[S]** simulado por reamostragem
ou por um modelo descrito aqui, **[E]** estimado, **[K]** conhecimento geral
de Android ainda não testado.

Insumos (locais, fora do git), em `.superpowers/medicao-aparelho/`:

- `levantamento.md`: tempos, inválidas e dispersão da campanha de 2026-12-09
  no Galaxy A13 (230 execuções do cenário A);
- `checagem-desenho.md`: a revisão independente, com 11 perguntas,
  respondidas aqui na seção "Respostas à checagem";
- `ajuste.py` e `criterio.py`: as simulações desta revisão.

A spec do comparativo de 2026-12-04, chamada aqui de **spec de 12-04**, não
está na main. Ela entra no PR 4, já com as emendas desta.

## Intenção

Hoje não dá para responder "a 0.2.5 ficou mais rápida que a 0.2.4 num celular
de verdade?", e a comparação com outros leitores nunca terminou.

- Uma execução de abertura leva 97,5 s **[M]**; 57% é espera térmica e 10% é a
  abertura em si.
- A campanha completa levaria cerca de 31 h **[E]**.
- Só funciona num modelo de aparelho, com calibração manual.

A resposta é **uma ferramenta com dois medidores**:

| | `versoes` | `leitores` |
|---|---|---|
| Pergunta | esta versão do Galley ficou melhor que aquela? | como o Galley se sai contra os outros pacotes? |
| Como mede | marca do próprio app, sem vídeo | de fora, com vídeo, igual para todos |
| Quando | a qualquer momento | a cada atualização grande do Galley |
| Tempo provável | ~22 min **[E]** | ~1 h 45 **[E]** |
| Muda ajustes do celular | nenhum | nenhum no começo; ver seção 4.4 |

Qualquer pessoa, com qualquer Android, deve conseguir usar **qualquer um dos
dois** *(decidido pelo usuário, 2026-12-23)*. `versoes` chega antes;
`leitores` está no escopo, com calibração automática. O limite honesto de
"qualquer Android" está na seção 5.

**O primeiro número útil vem o quanto antes** *(decisão do desenho)*: os PRs 1
e 2 já comparam duas versões do Galley.

## Metas

1. Um comando, sem exigir conhecimento de adb, Perfetto ou do projeto.
2. `versoes` rápido em até 35 min; `leitores` da landing abaixo de 2 h no caso
   provável. O tempo é mostrado **antes** de começar.
3. `versoes` não altera nenhum ajuste do celular. `leitores` altera o mínimo
   comprovadamente necessário, com registro antes de aplicar.
4. Resultado com intervalo de confiança e com "não dá para afirmar" quando
   for o caso.
5. Resultado de terceiros por PR, sem dado pessoal.
6. Os dois medidores alimentam a landing, com cada aparelho separado.

## Não metas

- Bloquear PR ou lançamento: o resultado é informativo *(decidido pelo
  usuário, 2026-12-23)*.
- iOS, como na spec de 12-04 (§3).
- Comparar milissegundos de aparelhos diferentes.
- Aproveitar os dados da campanha de 2026-12-09, descartada *(decidido pelo
  usuário, 2026-12-23)*. Eles só dimensionam esta spec.
- API nova no pacote `galley`, ou qualquer mudança em `lib/`.

## Restrições

- Funcionar com versões do Galley **já publicadas**, sem republicá-las.
- Sem root.
- **Nunca** mexer no Play Protect nem na verificação de instalação, em nenhum
  dos medidores *(decisão do desenho)*. Se atrapalharem, a ferramenta explica
  e a pessoa decide.
- O código dos concorrentes não é alterado (spec de 12-04, §4).
- Nada disto entra no pacote do pub.dev. O `.pubignore` já exclui
  `/benchmark/`, `/docs/`, `/test/` e `/tool/`.
- Terceiros nunca enviam vídeo, captura nem traço.
- Nenhum teste, gravação ou exemplo contém identificador real de aparelho.

## Abordagens consideradas

- **A. Dois medidores sobre um núcleo comum (escolhida pelo usuário).** Marca
  interna entre versões do Galley, onde os dois lados têm a mesma
  arquitetura; medição externa contra outros leitores.
- **B. Só acelerar o comparativo por vídeo e usá-lo também entre versões.** Um
  método só, mas toda comparação de versões pagaria gravação, calibração e
  exigências de aparelho que não precisa. O vídeo ainda arredonda a medida
  para um quadro (16,7 ms a 60 Hz).
- **C. Jetpack Macrobenchmark.** Ferramenta oficial, mas é um módulo Gradle em
  Kotlin e mede "totalmente desenhado" por um sinal do app, que os leitores
  concorrentes não emitem. Em `versoes`, seria uma segunda base de código para
  o que o host já consegue marcar.

## Desenho

### 1. Um comando de entrada

Pacote em `benchmark/device/`, fora do pacote publicado:

```sh
cd benchmark/device
dart run medir versoes    # ex.: --a 0.2.4 --b 0.2.5
dart run medir leitores
dart run medir restaurar  # remove o que a ferramenta deixou no celular
```

Etapas, iguais nos dois medidores:

1. **Confere o PC.** O que falta aparece com o comando a digitar.
2. **Confere o celular**: não autorizado, vários aparelhos, tela bloqueada,
   bateria baixa ou economia de energia ligada, instalação por USB bloqueada.
   Cada caso traz instrução em linguagem comum.
3. **Mostra a conta**: execuções, tempo mínimo, provável e máximo, e o que
   será instalado e apagado.
4. **Pede uma confirmação.** Depois dela, nada mais é perguntado.
5. **Mede**, com progresso, tempo restante recalculado pelo ritmo real e o
   motivo de cada pausa.
6. **Limpa** o celular.
7. **Mostra o resultado** e onde ele ficou.

Exemplo da etapa 3 (valores ilustrativos):

```
Comparar Galley 0.2.4 (A) com 0.2.5 (B) neste aparelho
12 pares, livro grande.  Provável: 22 min (de 18 a 35).
Enxerga diferenças a partir de uns 10%. Com menos que isso, o normal é
sair "não dá para afirmar".
Vou instalar dois apps de teste e apagá-los no fim. Nenhum ajuste do
celular muda. Dica: ligue o Não perturbe; notificações atrapalham.
```

### 2. Núcleo comum

```text
benchmark/device/
  bin/medir.dart
  lib/src/core/      adb, processos, relógio, gravação em disco
  lib/src/shared/    aparelho, térmica, estatística, resultado
  lib/src/features/
    versoes/  leitores/  calibracao/  restauracao/
  hosts/             moldes dos apps
  results/           resultados aceitos (JSON pequeno)
  .runs/             brutos locais, ignorados pelo git
```

`features` usa `shared`, que usa `core`. `versoes` e `leitores` não se
importam. Cada pasta nasce no PR que precisa dela.

#### 2.1 O que a ferramenta faz no celular

`versoes` faz **só** isto *(decisão do desenho)*:

- instala e remove os próprios apps, reconhecidos pelo prefixo do pacote, e
  limpa os dados deles;
- abre, encerra (`am force-stop`) e lê a memória dos próprios apps;
- lê temperatura, bateria e estado da tela.

Tudo o que antes era ajuste global passa para a **janela do host** e some com
ela:

| antes | agora |
|---|---|
| tela sempre ligada | `FLAG_KEEP_SCREEN_ON` na janela |
| brilho fixo | `screenBrightness` da janela |
| tema | fixo no app |
| taxa de atualização | `preferredRefreshRate` da janela; a taxa real é lida e gravada |
| animações do sistema | ficam como estão: a marca é o quadro do app, e a animação da janela não entra nela |
| Não perturbe | sugerido à pessoa |

Durante a espera entre execuções, o app da execução **anterior** continua na
frente, numa página vazia, para a tela não apagar. Ele só é encerrado na hora
de abrir o próximo.

Se o app perde o foco (notificação, chamada, outro app), o host registra e a
execução é inválida.

Um teste varre o código de `versoes` e do núcleo: `settings put`, `setprop`,
`svc`, `cmd … set` e equivalentes são proibidos.

**Saída.** Fim normal, erro, Ctrl+C e terminal fechado limpam antes de sair.
Se o cabo soltou ou o PC desligou, sobram dois apps de teste, sem nenhum
ajuste alterado. O próximo `medir`, ou `medir restaurar`, acha pelo prefixo e
apaga. Por isso `versoes` não precisa de registro no aparelho nem de vigia.

#### 2.2 Tela bloqueada, cabo e retomada

- A ferramenta nunca apaga a tela. Bloqueou: pausa e pede para desbloquear,
  sem gastar tentativa. Na campanha antiga isso custou 10 execuções em 40 s
  **[M]**; o detector pronto na `cmp-lockcheck` entra aqui.
- Cabo solto: espera 10 min com a instrução na tela, refaz a execução cortada
  e continua.
- Cada execução é gravada de forma atômica desde o PR 2. A retomada de uma
  sessão interrompida entra no PR 3: mantém a semente e a ordem, e recomeça
  com aviso se mudaram o Android, os APKs ou as regras.

#### 2.3 Térmica

A referência é medida **depois** do aquecimento *(decisão do desenho)*. Sai o
repouso inicial de 10 min: ele media o celular frio, estado em que a medição
nunca acontece.

1. **Aquecimento:** 8 execuções descartadas, no mesmo ritmo da medição.
2. **Referência:** mediana da temperatura da CPU no começo das 3 últimas.
3. **Portão:** cada par ou rodada só começa a até 2 °C da referência, para
   cima ou para baixo.
4. **Dentro do par** (`versoes`): a segunda execução começa a até 1 °C da
   primeira. Fora disso espera até 2 min; passou, o par é refeito.
5. **Portão fechado por 5 min:** aquece de novo, refaz a referência e abre um
   bloco novo. Pares e rodadas não atravessam blocos.

Em `versoes` a medida é pareada: importa que as **duas variantes** estejam no
mesmo estado, não que a temperatura seja uma específica. Nos dados antigos a
abertura fria mudou cerca de 3% por °C (correlação fraca, 0,24) e a quente não
mudou **[M]**; com até 1 °C no par e a ordem alternada, o que sobra se cancela
em boa parte.

O ritmo que isso permite **não foi medido**. É a premissa de todos os tempos
desta spec, e o PR 2 a prova com ~20 min de celular antes de congelar os
limites.

Sem `thermalservice` (Android 7 a 9 **[K]**), a ferramenta usa o repouso fixo
e a temperatura da bateria, e o resultado leva "controle térmico limitado".

### 3. `versoes`

#### 3.1 A marca "página pintada"

**Definição.** O instante `rasterFinish` do primeiro quadro em que o leitor
mostra **a página certa, com texto**.

**Como obter, sem API nova.** No fim de cada quadro, o host procura o objeto
de desenho `RenderGalleyPage` dentro do `GalleyReader`. No primeiro que passar
em todas as condições, guarda o número do quadro, para de procurar e espera o
`FrameTiming` de mesmo número. O host importa só `package:galley/galley.dart`;
o acesso ao resto é pelo nome.

A página só vale se *(decisão do desenho)*:

1. começa no **item esperado** do spine (com o trecho da condição 2, isso fixa
   a posição);
2. tem texto, e o começo dele bate com o **trecho esperado**: os primeiros 40
   caracteres, sem espaços repetidos. Só o começo, porque o fim da página
   depende da versão e do aparelho;
3. não é aviso de capítulo indisponível;
4. não houve falha de pintura (`reader.paintFailed`, no canal público de
   diagnósticos).

Item e trecho são constantes por livro. O livro é o original do corpus, sem
edição, conferido por `sha256`; o app abre direto no item 1, porque o item 0 é
uma capa só de imagem **[M]**. Qualquer condição que
falhe dá **execução inválida** com motivo (`marca-ausente`, `pagina-errada`,
`capitulo-indisponivel`, `falha-de-pintura`), nunca um número.

`ReaderReady`, que é público, não serve: avisa que a página está pronta, antes
de ela ser pintada.

**Sonda feita [M]:** app Linux em release, com 0.1.0, 0.2.0, 0.2.4 e 0.2.5
baixadas do pub.dev.

| situação | resultado |
|---|---|
| dois livros bons | marca em todas as aberturas, com a posição e o trecho certos |
| primeiro capítulo apagado, 0.1.0 e 0.2.0 | o leitor vai **em silêncio** para o segundo item; a condição 1 pega |
| primeiro capítulo apagado, 0.2.4 e 0.2.5 | página de aviso, sem texto; as condições 2 e 3 pegam |

Sem o filtro, os dois últimos casos sairiam como aberturas rápidas. A sonda
prova o mecanismo em código compilado; **não** prova em Android.

**Página que muda depois.** Na sonda, o texto da primeira página teve tamanho
diferente entre a primeira abertura do processo e a seguinte (ex.: 852 e 835
caracteres na 0.2.5 **[M]**). O host observa mais 2 s e grava a última troca de
conteúdo. Se uma versão troca a página depois da marca e a outra não, a saída
mostra os dois instantes e **não dá veredito** daquela abertura, com o motivo
escrito. "Uma versão troca" quer dizer **metade ou mais** das execuções válidas
daquele lado *(decisão do desenho)*. A observação vale na fria e na primeira
quente.

**Quando o interno mudar.** Cada versão suportada tem um teste de widget do
host: nenhuma marca antes da página, uma depois, nenhuma com capítulo quebrado.
O mesmo teste roda contra a árvore local num workflow próprio, uma vez por
semana e quando o medidor muda, e é informativo: conserta-se o host. O CI comum
não ganha nenhum passo.

**Início da contagem:**

| medida | de | até |
|---|---|---|
| abertura fria | início do processo (`Process.getStartUptimeMillis`) | marca |
| abertura quente | o host manda abrir, com o processo vivo | marca |

A fria inclui o início do Android e do Flutter, iguais dos dois lados. Isso
**dilui** a diferença: uma melhora de 10% no Galley aparece menor. A saída
mostra também, como informação, o trecho "host manda abrir → marca" da fria.

O código do host é um só, conferido por `sha256`. Resultados com versões
diferentes da marca não se comparam.

#### 3.2 Validação única contra o vídeo

Feita **uma vez**, com o driver **antigo**, fora da main *(decisão do
desenho)*. O host novo aceita os mesmos argumentos de abertura do antigo, e só
o resultado vai para o repositório. Até passar, toda saída de `versoes` leva
"marca ainda não validada contra vídeo".

Compara-se só o **instante final**, no mesmo relógio (`BOOTTIME`): a marca
contra o primeiro quadro estável do vídeo. Os inícios são diferentes por
definição e ficam fora.

**A conta.** Mesmo com a marca perfeita, a diferença não é constante:

- depois do `rasterFinish`, a tela espera o próximo vsync: de 0 a 1 quadro;
- a captura pode somar outro tanto: de 0 a 1 quadro (hipótese pessimista);
- há uns 2 ms de oscilação;
- em 5% das vezes o vídeo reconhece a página estável um quadro depois.

O critério, para cada tipo de abertura (fria e quente), com **16 aberturas por
versão** em **duas versões**:

1. pelo menos 12 das 16 diferenças (75%) a até 1 quadro da mediana delas;
2. a mediana da diferença muda no máximo **meio quadro** (8,3 ms) entre as
   duas versões. É a condição que protege a razão B/A.

| caso **[S]** | passa nos dois tipos |
|---|---|
| marca perfeita, sem deslize do vídeo | 98,3% |
| marca perfeita, deslize em 5% | **97,2%** |
| marca perfeita, deslize em 10% | 95,9% |
| marca com viés de meio quadro numa versão | 25% |
| marca com viés de 1 quadro numa versão | 0,0% |

Com a regra anterior (tudo dentro de um quadro, 20 aberturas), a marca perfeita
passaria em cerca de 1,5% das vezes. Exigir 90% em vez de 75% daria 63%, com
deslize de 5%.

Cada abertura é um trecho do vídeo, cortado pela página vazia de 500 ms entre
elas, nunca pela marca, e precisa de 1,5 s de tela parada. Isso só escolhe os
quadros; o instante comparado e o critério são os mesmos. Abertura em que a
página muda depois da marca não entra nas 16.

Uma diferença constante é aceitável: ela se cancela na razão. São 32 execuções
de 97,5 s no driver antigo, ~52 min **[E]**. Não passou: `versoes` segue com o
aviso e não alimenta a landing até a definição ser revista.

#### 3.3 O que mede

Tudo é comandado pelo host. Nenhum toque é injetado, então funciona onde o
fabricante bloqueia `input` por adb.

- **Abertura fria**, uma por execução.
- **Abertura quente**, três por execução; a mediana vira um valor.
- **Memória** (PSS), depois da página estável.

Viradas e rolagem ficam para depois da fatia 1: não há dado de dispersão
delas.

#### 3.4 Duas variantes instaladas juntas

`--a` e `--b` aceitam uma versão do pub.dev (`0.2.4`) ou um caminho local. Uma
tag ou um commit se mede com um worktree e o caminho dele. Árvore com mudança
não commitada é marcada, e o resultado não pode ser contribuído.

Cada variante é um app criado na hora pelo `flutter create`, com o código do
molde por cima, `applicationId` próprio (`…galleybench.a` e `…galleybench.b`) e
a ABI do aparelho. Assim o molde não carrega arquivos do Android presos a uma
versão do Flutter. O livro vai dentro
do APK. As versões resolvidas das dependências vão para o resultado; se
diferirem entre os lados (ex.: `xml`), a saída avisa.

- Como cada app é criado com o próprio pacote, o `namespace` e o `applicationId`
  coincidem, e `<pacote>/.MainActivity` funciona. Mudar só o `applicationId`
  quebraria essa forma.
- Qual versão recebe `a` ou `b` é sorteado por sessão, para um efeito do nome
  ou da ordem de instalação não acompanhar sempre a mesma versão.

**Versões suportadas** *(decisão do desenho)*: garantia da 0.2.0 em diante;
antes disso, "tenta e avisa". O Flutter pode ser qualquer um que atenda ao
mínimo das duas versões (3.47.0 hoje **[M]**), **o mesmo nos dois lados** e
gravado no resultado. O molde usa só o que esse mínimo tem. Resultados com
Flutter diferente não se juntam.

**Instalação** *(decisão do desenho)*. As duas variantes são instaladas **uma
vez**, no começo da sessão, com a pessoa presente. Nada é reinstalado no meio. O
`adb install` pode parar num aviso do Play Protect na tela do celular: aos 15 s
a ferramenta diz "olhe o celular"; aos 3 min sem resposta desiste, remove o que
instalou e explica como tentar de novo.


| erro | orientação |
|---|---|
| `INSTALL_FAILED_USER_RESTRICTED` | ligar "Instalar via USB" nas opções do desenvolvedor (Xiaomi e similares **[K]**) |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | há um host assinado por outro PC: pede para removê-lo |
| aviso do Play Protect | explica o que é o app e pede que a **pessoa** aceite ou recuse; a ferramenta não desliga a proteção |
| política de empresa | o aparelho não serve; nada foi alterado |

#### 3.5 Ordem, perfis e tempo

Os pares são AB, BA, AB, BA… Um par só vale com as duas execuções válidas, no
mesmo bloco e a até 1 °C uma da outra. Se uma falha, o par inteiro é refeito.

Uma execução leva ~35 s **[E]**: encerrar e abrir 6, três quentes 10, memória
3, observação final 2, espera 14.

Perfil **rápido**: `large`, 12 pares.

| parte | tempo |
|---|---|
| conferir e instalar | 1,5 min |
| aquecimento, 8 × 35 s | 4,5 min |
| 24 execuções × 35 s | 14 min |
| pares refeitos, ~10% | 1,5 min |
| limpar e calcular | 0,5 min |
| **total provável** | **~22 min [E]**, de 18 a 35 |

Perfil **completo** (PR 3): `small` e `large`, 30 pares cada, **~1 h 25 [E]**.

Compilar fica fora da conta: 42,5 s por host no PC do usuário **[M]**, em
cache.

**O que cada perfil enxerga [S]**, com a regra publicada (seção 3.6) e o ruído
do Galley medido por vídeo; faixa entre fria e quente nos dois livros:

| diferença real | 12 pares | 30 pares |
|---|---|---|
| 5% | 28–50% de chance | 58–88% |
| 10% | 69–80% | 98–100% |
| 20% | 98–100% | 100% |

#### 3.6 Saída

```
Abertura fria (large)    B/A 0,86 [0,81; 0,92]   0.2.5 é mais rápida
Abertura quente (large)  B/A 0,98 [0,93; 1,04]   não dá para afirmar
Memória (large)          B/A 1,01 [0,99; 1,03]   sem diferença maior que 5%
```

(Valores ilustrativos.) A razão é a mediana das razões dos pares, com IC por
bootstrap. O número de pares é **fixo**: nenhuma medida decide parada, então as
três têm veredito, com confiança de 98,3% cada (95% para o conjunto).

- **mais rápida / mais lenta:** o IC inteiro fica fora de 1;
- **sem diferença maior que 5%:** o IC inteiro cabe em 0,95–1,05;
- **não dá para afirmar:** o resto.

Com versões iguais, "sem diferença maior que 5%" só aparece em 4–22% das
aberturas no rápido e em 28–80% no completo **[S]**. O comum é "não dá para
afirmar", e a etapa 3 do comando avisa isso antes.

Repetir com o perfil completo depois de um "não dá para afirmar" é uma nova
sessão. Os dados das duas **nunca se juntam**, e o resultado declara quantas
sessões do mesmo par houve naquele aparelho.

### 4. `leitores`

Continua medindo **de fora**, igual para todos. Concorrentes, versões fixadas,
hosts de código mínimo e "margem clara" seguem a spec de 12-04.

#### 4.1 Perfil da landing

- **Abertura e memória:** `small` e `large`. Os dois ficam porque a frase
  "abre livros mais rápido" exige margem clara em ambos (spec de 12-04, §11).
- **Viradas:** só o `large`, 5 sequências de 15 viradas por leitor, em número
  fixo *(decisão do desenho)*.
- **APK**, sem aparelho.
- Perfil **completo**: soma `ja`, `ar` e rolagem.

**O que se perde sem o `small` nas viradas:** a landing não pode falar de
viradas em livro curto, nem em trocas de capítulo frequentes. A frase diz
"num livro grande". Com ele, o provável passaria de 2 h.

Uma execução de abertura, antes e depois:

| etapa | hoje [M] | novo [E] |
|---|---|---|
| limpar dados e abertura de aquecimento | 8,4 s | 0 (ver `cosmos_epub`, abaixo) |
| portão e repouso | 55,5 s | ~25 s |
| preparo da gravação | 2,4 s | 3 s |
| fria, quente e esperas do método | 25,6 s | ~24 s |
| vídeo, traço, térmica e análise | 5,5 s | ~3 s (análise em paralelo) |
| **total** | **97,5 s** | **~55 s** |

Conta com o Galley e quatro leitores:

| parte | provável | máximo |
|---|---|---|
| conferir, instalar, aquecer | 9 min | 9 min |
| abertura: 56 execuções em média **[S]** (máx. 100) × 55 s | 51 min | 92 min |
| limpeza por execução do `cosmos_epub`, 8,4 s | 1,5 min | 3 min |
| viradas: 4 leitores × 5 × ~95 s | 32 min | 32 min |
| execuções refeitas, ~10% (9,6% na campanha antiga **[M]**) | 8 min | 12 min |
| limpar e relatório | 2 min | 2 min |
| **total** | **~1 h 45 [E]** | **~2 h 30 [E]** |

Na primeira vez somam-se a calibração, de 15 a 20 min **[E]**, e a compilação
dos hosts, de uns 5 min **[M]**. Se os ~95 s por sequência não se confirmarem,
corta-se o número de viradas, nunca a regra de decisão.

**O que dá o ganho:** a repetição sequencial (4.2); o portão relativo ao regime
(2.3); viradas em ritmo fixo de 3 s, sem a espera por captura de tela (~4,9 s
por gesto hoje **[E]**); e a edição `virada` do livro, que já começa no
primeiro capítulo, no lugar das 8 a 32 viradas de cada leitor até lá **[M]**.

**`cosmos_epub`:** guarda a posição de leitura, e o host usa hoje o mesmo
`bookId` para todos os livros. Sem cuidado, um livro herdaria a posição do
outro. Passa a haver um `bookId` por livro, e leitor que guarda posição
continua com limpeza e aquecimento em **cada** execução.

**Falha sistemática desiste cedo.** Três tentativas seguidas com o mesmo motivo
e nenhuma válida: a célula sai como "falhou", com o motivo à vista. Cabo,
bloqueio e térmica não contam.

#### 4.2 Três medidas na mesma execução: quem decide a parada

*(decisão do desenho)*

- A **primária é a abertura fria**. Só ela decide quando a célula (leitor ×
  livro) para. As avaliações são em 5, 6, 8 e 10 execuções. Para com veredito
  claro a 99% (95% na última), com o IC todo entre 0,91 e 1,10, ou com IC
  estreito (limites a até 1,20× um do outro).
- **Abertura quente e memória** saem das mesmas execuções. Mostram razão e IC
  de 95%, **sem veredito e sem poder de parada**.
- O IC da primária que se publica é o da avaliação que decidiu.
- O veredito congela ali. As execuções que o Galley faz a mais, por causa de
  outro leitor, não entram na comparação já parada: cada comparação usa só as
  rodadas em que **os dois** rodaram.
- As viradas têm número fixo e também saem só com razão e IC.

A primária foi escolhida por ser o que o leitor sente primeiro, **antes** de
haver dado novo. Fica dito que, na campanha antiga, era na quente que o Galley
perdia algumas células. Por isso a quente aparece com o mesmo destaque
visual da fria, e nenhuma frase da landing pode citar uma sem a outra.

**Erros da regra [S]**, célula a célula:

- na margem exata de 1,10, afirma "Galley melhor" em 1,0–4,6% das vezes;
- com razão real de 1,25, detecta em 76–100%, na maioria das células; o pior
  caso é 55%;
- largura típica do IC das secundárias: 1,12× a 1,38× na quente, 1,08× a 1,11×
  na memória.

São reamostragens de 8 a 10 valores de um único dia: ordem de grandeza, não
garantia. As viradas ganham regra própria só depois da primeira campanha.

#### 4.3 Reaproveitar resultados dos concorrentes: **não**

A ideia seria medir só o Galley e um leitor-âncora quando nada mudou nos
concorrentes. *(decisão do desenho: não)*

- Entre duas sessões **do mesmo dia**, a mediana de cada célula se moveu 2% no
  caso típico, 5,3% no p90 e até 7,9% **[M]**.
- O movimento não foi comum: na fria do `small`, o Galley foi −1%, o
  `flutter_epub_viewer` +7% e o `flutter_readium` −4% **[M]**. Uma âncora não
  prova que os outros ficaram parados.
- Com 10 execuções, a âncora acusa uma deriva de 10% em 78% das vezes; de 5%,
  em 38% **[S]**.
- Não há medida de um dia para outro.

Perde-se a ordem intercalada para poupar uns 35 min **[E]** de máquina. A
proposta volta se três sessões em dias diferentes mostrarem cada leitor
variando menos de 3%.

#### 4.4 Ajustes do celular

A lista de ajustes globais começa **vazia** *(decisão do desenho)*. A casca
comum dos hosts resolve tela, brilho, tema e taxa na própria janela, igual para
todos. Modo avião, Wi-Fi e Não perturbe são sugeridos à pessoa.

Um ajuste só entra na lista com prova de que, sem ele, a medida falha ou piora.
O candidato conhecido é ligar o serviço de traços no Android 9 e 10 **[K]**.
Para cada um que entrar:

1. o valor original é gravado no PC **e** num arquivo no aparelho **antes** de
   aplicar;
2. a restauração roda em toda saída, inclusive Ctrl+C, `kill` e terminal
   fechado, e confere o valor lido;
3. antes de **cada** execução, os ajustes são conferidos; se mudaram, o bloco
   fecha e é reaberto;
4. a comparação usa valores normalizados (`0` e `0.0` são iguais); se o dono
   mudou no meio, vale a escolha dele, com aviso;
5. a etapa 3 do comando mostra o que muda e como desfazer à mão;
6. o próximo `medir`, em qualquer modo, avisa e restaura antes de tudo.

**Limite declarado:** com cabo solto, PC desligado ou celular reiniciado, o
ajuste fica alterado até alguém rodar `medir` ou `medir restaurar`. Um vigia no
aparelho resolveria parte disso, mas **saiu do escopo inicial**. Volta à mesa
se a lista deixar de ser vazia e uma prova mostrar que ele sobrevive.

**Traços.** O `stopPerfetto` atual puxa o traço e não o apaga; sobraram cerca
de 75 MB **[E]** no celular. Passa a apagar depois de conferir o tamanho, e a
limpeza final varre pela pasta própria.

#### 4.5 Calibração automática

Roda uma vez por aparelho e fica em cache, amarrada a modelo, Android, WebView,
resolução, densidade, taxa, hosts e versão da ferramenta.

| o quê | como |
|---|---|
| resolução, densidade, barras, recorte | lidos do sistema; a região medida é a tela sem as barras |
| taxa de atualização | 60 Hz pedidos na janela; vale a taxa real, e todo limite em quadros vem dela. Mudou no meio, execução inválida |
| ABI | a primeira da lista do aparelho que o Flutter compila |
| gestos | em dp: virada de 256 dp (até ⅔ da largura), rolagem de 427 dp (até metade da altura); equivalem aos do A13 |
| botão "Abrir" | a casca comum informa a posição |
| referência de cada leitor | três aberturas terminam na mesma imagem (IoU ≥ 0,90), com tinta suficiente |
| atraso do medidor | atraso conhecido de 500 ms no host `baseline`, 5 vezes |

**Aceite:** relógio do vídeo disponível, atraso com variação de até um quadro,
referência estável em todos os leitores, `input` funcionando. Falhou, a
mensagem diz o quê e o que ainda dá para fazer:

```
Este aparelho não serve para "leitores" do jeito que está: ele bloqueia
toques por adb. Nas opções do desenvolvedor, ligue "Depuração USB
(configurações de segurança)" e tente de novo. "versoes" não precisa disso.
```

A igualdade de texto por tela usa as escalas de fonte achadas no A13. Em outro
aparelho, a ferramenta mede a tinta por tela e registra a diferença.

### 5. O que cada aparelho precisa ter

| | precisa | sem isso |
|---|---|---|
| `versoes` | Android 7 (API 24) ou mais novo, instalação por adb | não roda |
| `leitores`, abertura | cabo USB, `screenrecord` com relógio embutido, `input` por adb | só `versoes` |
| `leitores`, viradas | Perfetto com os eventos de quadro | sai sem viradas, dito no resultado |

A ferramenta testa cada item, em vez de supor pela versão do Android. O relógio
do vídeo só foi confirmado no Android 14 do A13. Aparelho que não seja o A13
sai como **"experimental"** até a primeira contribuição completa dele.

Emulador só serve para testar a ferramenta.

### 6. Honestidade

- **O Galley perdeu, publica-se.** O resultado contém todas as células do
  perfil, inclusive perdas, empates e "falhou". Célula faltando sem motivo é
  erro.
- **Regras congeladas.** Perfis, limites e livros ficam num arquivo versionado;
  o `sha256` dele vai no resultado, e versões diferentes não se misturam.
- **Sem escolher a melhor sessão.** O resultado declara quantas sessões do
  mesmo par houve no aparelho.
- **Fator anunciado** é o limite inferior do IC (spec de 12-04, §11), com
  aparelho, versão e data.
- Falsificação não dá para impedir. Na landing só entram sessões do mantenedor
  ou repetidas por outra pessoa.

| dado | onde fica |
|---|---|
| valores de cada execução, inválidas com motivo, temperaturas, ordem | no JSON, no git (~50 KB **[E]**) |
| traços e curva de tinta das campanhas da landing | asset de uma release própria, com `sha256` no JSON; só do mantenedor |
| vídeos | só no PC de quem mediu |

### 7. Contribuição

A ferramenta grava o arquivo já no lugar,
`benchmark/device/results/<medidor>/<modelo>/<data>-<id>.json`, mostra o
conteúdo inteiro e os passos para abrir o PR *(decisão do desenho)*. Ela não
envia nada.

**Lista de permissão.** Só estes campos existem:

- fabricante, modelo comercial, SoC, RAM arredondada, versão do Android e do
  patch, versão da WebView, resolução, densidade, taxa e ABI;
- versões dos leitores, Flutter, ferramenta e regras; `sha256` de APKs e
  livros;
- valores, ordem, temperaturas, bateria em faixas de 10%, motivos de inválida
  (códigos, nunca texto livre);
- data, sem hora.

Não existem: serial, fingerprint do build, nome do aparelho, contas, lista de
apps, idioma, operadora, caminhos do PC e mensagens de erro cruas.

Um teste comum da ferramenta lê todos os arquivos de `results/`, recusa chave
desconhecida e recalcula razões e ICs. Como já roda no CI, valida o PR sem um
serviço à parte e sem executar nada que venha dele.

### 8. PC e APKs prontos

- **Fatia 1:** Linux. Precisa de Flutter e SDK do Android.
- **APKs prontos do Galley (PR 3)** *(decisão do desenho)*: um par por versão
  publicada, numa release própria, com `sha256`, mais a ferramenta compilada.
  Quem mede versões publicadas passa a precisar só do `adb`. A licença é nossa,
  e os livros são de domínio público. Uma automação manual à parte gera isso;
  a de lançamento, por tag `v*`, não muda.
- **`leitores`** pede também `ffmpeg`; o `trace_processor` é baixado e
  conferido. Os hosts dos concorrentes são compilados no PC de quem mede,
  sem APKs publicados *(decidido pelo usuário, 2026-12-23)*.
- **macOS e Windows:** adiados, inclusive no CI.

### 9. Testes

**adb falso:** um executável no lugar do `adb`, com um aparelho simulado em
memória (pacotes, arquivos, processos, temperatura, tela). As respostas são
escritas à mão ou saem de gravações limpas.

**Identificadores.** Nos testes, o serial é sempre `APARELHO-FALSO-1` ou `-2`,
vindos de uma constante. Um teste recusa qualquer outro valor depois de `-s` ou
em saídas de `adb devices` gravadas. Além disso, um script local compara os
arquivos do commit com os seriais dos aparelhos **conectados** e recusa se
achar algum, sem gravar o serial em lugar nenhum.

**Falhas injetadas:**

| falha | esperado | PR |
|---|---|---|
| tela bloqueada, app sem foco | pausa ou inválida, nenhuma tentativa gasta à toa | 2 |
| cabo solto, antes e durante | espera, refaz, continua | 2 |
| Ctrl+C, terminal fechado, processo morto | limpa na saída ou no próximo `medir` | 2 |
| app não abre ou morre | inválida, com motivo | 2 |
| aparelho que não esfria, ou par com mais de 1 °C | espera, refaz, bloco novo | 2 |
| página errada, aviso, sem texto, duas marcas | inválida, nunca número | 1 |
| disco cheio, no PC e no celular | para com mensagem e limpa | 3 |
| retomada após morte em cada etapa | mesmo resultado que sem a morte | 3 |
| traço ou vídeo cortado | inválida, com motivo | 6 |
| ajuste mudado pelo dono no meio | vale o do dono, com aviso | 5 |

**Testes centrais:** depois de qualquer falha e do próximo `medir`, o aparelho
simulado fica igual ao inicial; e, em `versoes`, **nenhum** comando que altere
ajuste chega ao adb falso. As simulações da estatística viram teste, com
semente fixa.

### 10. Landing

O `results.json` atual (v1) aceita só frases prontas, um aparelho e uma data. O
v2 traz razão, IC, aparelho, versão e data por célula, e um gerador o monta a
partir de `results/`. Ele fica para o PR da landing: o formato depende do
design. Até lá, a página continua em "em andamento".

**Pede OK de design do usuário**, com proposta feita pela skill impeccable:

- como mostrar razão e intervalo para quem não é técnico;
- perdas e empates com o mesmo peso das vitórias, e fria ao lado de quente;
- muitos aparelhos: seletor, lista ou só o principal;
- comparação de versões na landing ou numa página própria.

## Adiado

| item | motivo | volta quando |
|---|---|---|
| vigia no aparelho | nenhum ajuste global para devolver; sobrevivência não provada | a lista da seção 4.4 deixar de ser vazia |
| relógio alternativo do vídeo | sem segundo aparelho, não se sabe se é preciso | um aparelho falhar por isso |
| `enviar` automático | os passos na tela bastam para as primeiras contribuições | houver contribuições frequentes |
| macOS e Windows, inclusive no CI | ninguém para testar com aparelho | alguém quiser usar num deles |
| pergunta "o que medir" no comando sem argumentos | até o PR 6 só existe `versoes` | PR 6 |
| trava de dois `medir` ao mesmo tempo | raro, e o choque dá execução inválida, nunca número errado | acontecer com alguém |
| `results.json` v2 | depende do design e de resultados reais | PR 7 |
| viradas e rolagem em `versoes` | dispersão desconhecida | depois da primeira campanha `leitores` |
| regra sequencial nas viradas | idem | idem |
| `tag:` e `ref:` em `--a` e `--b` | caminho local com worktree resolve | houver pedido |
| comandos em inglês, perfil rápido de `leitores`, emulador noturno | pouco ganho agora | houver pedido |

## Respostas à checagem

| pergunta | resposta | seção |
|---|---|---|
| 1. validar a marca sem vídeo nem livros? | livros no PR 1; validação com o driver antigo, uma vez | 3.2 |
| 2. critério marca × vídeo | instante final, 75% em ±1 quadro, medianas a até meio quadro | 3.2 |
| 3. referência térmica | depois do aquecimento, e par a até 1 °C | 2.3 |
| 4. `versoes` precisa de ajustes globais? | não; janela do host | 2.1 |
| 5. página certa e final? | posição, trecho, aviso, falha de pintura e observação de 2 s | 3.1 |
| 6. três medidas na regra sequencial | a fria decide; as outras só IC; congela na parada; só rodadas em comum | 4.2 |
| 7. viradas em quantos livros? | só `large`, 5 sequências fixas | 4.1 |
| 8. limpeza única serve ao `cosmos_epub`? | não; `bookId` por livro e limpeza a cada execução | 4.1 |
| 9. vigia restaura e o PC volta | sem vigia; ajustes, se houver, conferidos antes de cada execução | 4.4 |
| 10. versões do Galley e do Flutter | 0.2.0 em diante; Flutter igual nos dois lados, a partir do mínimo delas | 3.4 |
| 11. quem cumpre os aceites externos? | não bloqueiam: aceite no A13, demais aparelhos experimentais | 5 e critérios |

## Emendas à spec de 2026-12-04

Aplicadas no PR 4, na seção "Emendas" dela, com data e link para cá.

| onde | antes | agora |
|---|---|---|
| §3 "Outros aparelhos" | só o Galaxy A13 | qualquer Android que passe na calibração; cada um é um resultado próprio |
| §4 e §6(b), cronômetro interno | proibido | segue proibido contra outros leitores; liberado **só** entre versões do Galley |
| §5, aparelho e commit | A13; commit do 0.1.0 | aparelho livre; versões publicadas |
| §5, §7.2, ABI | `android-arm` | a do aparelho |
| §8, livros | mesma edição em tudo | mais a edição `virada`, só para as viradas |
| §9.1, preparação | ajustes globais e verificação de instalação | nenhum ajuste no começo; nunca a verificação |
| §9.2, portão | referência em repouso; +3 °C / +2 °C | referência depois do aquecimento; ±2 °C |
| §9.2, repouso | 30 s fixos | 10 s no mínimo, mais o portão |
| §9.2, repetições **[U]** | 10 por célula | abertura: sequencial, de 5 a 10; viradas: 5 |
| §9.2, prelúdio | limpar e aquecer a cada execução | uma vez por sessão, menos em leitor que guarda posição |
| §10.3, virada por vídeo | resposta e assentamento no vídeo | pelo traço |
| §10.9, plano | cenários A a F | perfis `landing` e `completo`; a CPU da abertura (B) sai |
| §11, medidas | todas com veredito | veredito só na abertura fria; as outras, razão e IC |
| §11, intervalos de ordem | 2º e 9º de 10 | abaixo de 8 execuções, mínimo e máximo |
| §11, segundo dia | repetir uma célula | sai do perfil landing |
| §12, lugar | `benchmark/competitors/readers/` | `benchmark/device/` |
| §13, resultados | pasta por campanha, com capturas | um JSON por sessão |
| §14, vídeo da landing | parte da campanha | tarefa à parte, opcional |

## Integração e plano de PRs

O trabalho antigo soma 426 arquivos e cerca de 43 mil linhas **[M]**. A
`bench/comparativo` foi **retirada do GitHub** por conter dado de aparelho;
existe só em cópia local e não será publicada de novo. Dela se copia código,
arquivo por arquivo, em commits novos sobre a main. O histórico não vai.

Ficam de fora: `results/`, `builds/`, a calibração do A13, capturas, o
relatório antigo e o que é fixo do A13. Antes de cada PR, uma varredura procura
serial, caminhos do usuário, contas e nomes de apps nos arquivos que entram. As
gravações de teste são refeitas ou limpas.

Linhas **[E]**, com testes, sem moldes gerados e arquivos de lock:

| PR | conteúdo | linhas | reuso |
|---|---|---|---|
| **1** | esta spec; livros; molde do host com a marca e os filtros; duas variantes; testes da marca por versão | ~1.000 | médio |
| **2** | `medir versoes` rápido em Linux: conferência simples, pares, térmica, razão e IC, JSON local, limpeza, adb falso, CI | ~1.500 | médio |
| — | *validação contra o vídeo, com o driver antigo, fora da main* | — | — |
| **3** | retomada, perfil completo, contribuição, APKs prontos do Galley, guia | ~1.500 | baixo |
| **4** | spec de 12-04 com emendas; análise de vídeo e traço | ~4.000 | alto |
| **5** | hosts dos leitores, calibração automática, registro de ajustes | ~4.000 | médio |
| **6** | `medir leitores`: perfis, regra sequencial, desistência, relatório | ~2.500 | médio |
| **7** | `results.json` v2, gerador e página aprovada | ~1.200 | baixo |

São 7 PRs e ~15.700 linhas; antes, 12 e ~25.400. **A fatia 1 é o PR 1 mais o
PR 2**; o PR 2 tem teto de ~2.500 linhas próprias, testes
incluídos. Se passar, sai conteúdo do PR 2 para o 3, nunca os filtros da marca, a limpeza ou o adb falso.

A ordem é a da tabela. O PR 4 não depende do 3, e os dois podem andar juntos.

**Uso do celular [E]:**

| quando | para quê | tempo |
|---|---|---|
| sessão B, com o PR 2 pronto | ~30 min com o usuário (conferência, instalação, prova curta, saídas); depois sozinho: ritmo térmico, validação contra o vídeo, primeiro número, aceite 4 | ~3 h 05 |
| sessão C, com os PRs 3, 5 e 6 prontos | ~50 min com o usuário (instalação, calibração, uma execução de cada leitor); depois sozinho: primeira campanha e perfil completo | ~4 h a 5 h |

A validação usa a gravação e a análise da ferramenta antiga, **sem** os ajustes
globais dela: tela e brilho são da janela do app novo. Só o
código da branch local `cmp-lockcheck` é usado; ela fica até o PR 6.

## Critérios de aceite

1. **Fatia 1:** com o guia, `versoes` compara duas versões publicadas no A13
   em até 35 min e devolve razão e IC.
2. Nenhum comando de `versoes` altera ajuste do celular (teste), e as
   configurações lidas antes e depois são iguais no A13.
3. A marca passou na validação da seção 3.2, ou a saída leva o aviso.
4. **Mesma versão dos dois lados**, três sessões do perfil rápido, nove
   vereditos: no máximo **um** pode acusar diferença. Uma ferramenta correta
   reprova em 0,8–0,9% das vezes **[S]**; exigir zero reprovaria em 13–14%. Uma
   ferramenta com viés de 5% nas três medidas reprova em 98% ou mais.
5. `leitores` landing completa no A13 em até 2 h 30.
6. Nenhum campo fora da lista de permissão passa pelos testes, e nenhum teste
   contém serial real.
7. `dart pub publish --dry-run` não lista nada de `benchmark/device/`.

Outro fabricante e uma pessoa de fora são **desejados**, mas não seguram a
entrega: só há um A13.

## Riscos

- **O ritmo de 14 s de espera não foi medido.** Se o A13 pedir os 55 s antigos,
  o perfil rápido vai a uns 45 min e estoura o aceite 1; a medição de 20 min no PR 2 decide.
- **A marca depende de um nome interno.** Teste por versão e falha ruidosa. Se
  ficar caro, um evento público pode ser proposto em outra spec.
- **Sem controlar o sistema**, notificações, economia de energia e tarefas de
  fundo viram ruído. O par, a ordem alternada e a perda de foco cobrem parte; o
  aceite 4 mostra se basta.
- **As viradas não têm dado de dispersão.** Saem só com IC na primeira
  campanha.
- **Primária única:** uma perda na quente não vira veredito. A regra de
  destaque da seção 4.2 existe para não escondê-la.
- **`leitores` fora da Samsung** é promessa por provar: depende de `input`,
  relógio do vídeo e Perfetto.

## Decisões

**Do usuário (2026-12-23):** caminho A; `versoes` sem vídeo, com marca do app;
acelerar também `leitores`, que alimenta a landing; qualquer pessoa, qualquer
Android, qualquer um dos dois; campanha antiga descartada; resultado
informativo.

**Do desenho, revisáveis:** ordem pelo primeiro número útil; critério da
validação; térmica relativa ao regime; `versoes` sem ajustes globais; nunca
mexer na verificação de instalação; vigia fora do escopo inicial; filtros da
marca; primária na abertura fria; viradas só no `large`; sem reaproveitar
concorrentes; APKs prontos só do Galley; contribuição por arquivo e PR manual;
lista de adiados.

**Do usuário, na aprovação (2026-12-23):**

1. Repetições de 5 a 10, com parada antecipada, no lugar das 10 fixas de 12-04.
2. `leitores` pode recusar um aparelho, dizendo o motivo.
3. Os APKs dos **concorrentes não são publicados**: quem quer medir compila, com
   Flutter e o SDK. Os do Galley podem ser publicados.
4. O celular é emprestado. Ele já o restaurou à mão, e a campanha antiga foi
   apagada.

**Que resta ao usuário:** o design da landing (seção 10), decidido no PR 7.
