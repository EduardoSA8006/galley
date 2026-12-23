# Medidor em aparelho: versões do Galley e comparação com outros leitores

Data: 2026-12-23. Estado: rascunho do autor da spec, à espera da revisão do
usuário. O que o usuário decidiu está marcado *(decidido pelo usuário,
2026-12-23)*; o que o autor escolheu, *(decisão do autor da spec)*.

Todo número traz a origem: **[M]** medido, **[S]** simulado por reamostragem
sobre dados medidos, **[E]** estimado.

Insumos (locais, fora do git):

- `.superpowers/medicao-aparelho/levantamento.md` e os scripts da pasta:
  tempos, inválidas, dispersão e simulações da campanha de 2026-12-09 no
  Galaxy A13 (230 execuções do cenário A).
- Branches `bench/comparativo`, `cmp-campanha` e `cmp-lockcheck`: o driver
  atual, 82 commits fora da main.
- A spec do comparativo de 2026-12-04, chamada aqui de **spec de 12-04**.
  Ela **não está na main**; entra no PR 1, já com as emendas desta.

## Intenção

Hoje não dá para responder "a 0.2.5 ficou mais rápida que a 0.2.4 num celular
de verdade?", e a comparação com outros leitores nunca terminou.

- Uma execução de abertura leva 97,5 s **[M]**; 57% disso é espera térmica e
  10% é a abertura em si.
- A campanha completa levaria cerca de 31 h **[E]**.
- Só funciona num modelo de aparelho, num PC Linux, com calibração manual.

Esta spec desenha **uma ferramenta com dois medidores**:

| | `versoes` | `leitores` |
|---|---|---|
| Pergunta | esta versão do Galley ficou melhor que aquela? | como o Galley se sai contra os outros pacotes? |
| Como mede | marca do próprio app, sem vídeo | de fora, com vídeo, igual para todos |
| Quando | a qualquer momento | a cada atualização grande do Galley |
| Tempo | ~20 min **[E]** | ~1 h 40 **[E]** |

Qualquer pessoa, com qualquer Android, deve conseguir usar qualquer um dos
dois *(decidido pelo usuário, 2026-12-23)*. O limite honesto disso está em
"O que cada aparelho precisa ter".

## Metas

1. Um comando só, que não exige conhecer adb, Perfetto nem o projeto.
2. `versoes` rápido em ~20 min e `leitores` da landing em até ~2 h, com o
   tempo mostrado **antes** de começar.
3. O celular volta ao estado original em todo caminho de saída.
4. Resultado com intervalo de confiança e com "não dá para afirmar" quando
   for o caso.
5. Resultados de terceiros por PR, sem dado pessoal, validados no CI.
6. Os dois medidores alimentam a landing, com cada aparelho separado.

## Não metas

- Bloquear PR ou lançamento: o resultado é informativo *(decidido pelo
  usuário, 2026-12-23)*.
- iOS. Segue fora, como na spec de 12-04 (§3).
- Comparar milissegundos de aparelhos diferentes.
- Aproveitar os dados da campanha de 2026-12-09: ela foi descartada
  *(decidido pelo usuário, 2026-12-23)*. Os números dela só dimensionam esta
  spec e não aparecem na landing.
- API nova no pacote `galley`, ou qualquer mudança em `lib/`.

## Restrições

- Funcionar com versões do Galley **já publicadas**, sem republicá-las.
- Sem root.
- Toda mudança no celular é registrada antes de ser feita e desfeita depois.
  Não existe ajuste "por fora" da ferramenta.
- O código dos concorrentes não é alterado (spec de 12-04, §4).
- Nada disto entra no pacote do pub.dev. O `.pubignore` já exclui
  `/benchmark/`, `/docs/`, `/test/` e `/tool/`.
- Terceiros nunca enviam vídeo, captura nem traço.

## Abordagens consideradas

- **A. Dois medidores sobre um núcleo comum (escolhida pelo usuário).** Marca
  interna entre versões do Galley, onde os dois lados têm a mesma
  arquitetura; medição externa contra outros leitores. Aparelho, ajustes,
  retomada, estatística e envio são o mesmo código.
- **B. Só acelerar o comparativo por vídeo e usá-lo também entre versões.**
  Um método só, mas toda comparação de versões pagaria gravação, calibração e
  exigências de aparelho que ela não precisa. O vídeo ainda arredonda a
  medida para um quadro (16,7 ms a 60 Hz).
- **C. Jetpack Macrobenchmark.** Ferramenta oficial e madura, mas é um módulo
  Gradle em Kotlin e mede "totalmente desenhado" por um sinal do app, que os
  leitores concorrentes não emitem. Não resolve `leitores`, e em `versoes`
  traria uma segunda base de código para o que o host já consegue marcar.

## Desenho

### 1. Um comando de entrada

Pacote novo em `benchmark/device/`, fora do pacote publicado:

```sh
cd benchmark/device
dart run medir            # pergunta o que medir
dart run medir versoes    # ex.: --a 0.2.4 --b 0.2.5
dart run medir leitores
dart run medir restaurar  # desfaz ajustes pendentes no celular
dart run medir enviar     # prepara o resultado para um PR
```

`versions`, `readers`, `restore` e `submit` são sinônimos em inglês. As
mensagens saem em português ou inglês, conforme o idioma do sistema.

Etapas, iguais nos dois medidores:

1. **Confere o PC.** O que falta aparece com o comando a digitar naquele
   sistema (ex.: `sudo pacman -S android-tools`, `brew install ffmpeg`).
2. **Confere o celular.** Detecta "não autorizado", vários aparelhos, tela
   bloqueada, bateria baixa e instalação por USB bloqueada. Cada caso traz
   instrução em linguagem comum.
3. **Escolhe o perfil** e mostra a conta: quantas execuções, quanto tempo no
   mínimo, no provável e no máximo, e o que será alterado no celular.
4. **Pede uma confirmação.** Depois dela, nada mais é perguntado.
5. **Mede**, com progresso, tempo restante recalculado pelo ritmo real e o
   motivo de cada pausa.
6. **Restaura e confere** o celular.
7. **Mostra o resultado** e onde ele ficou.

Exemplo da etapa 3 (valores ilustrativos):

```
Comparar Galley 0.2.4 (A) com 0.2.5 (B) neste aparelho
Perfil rápido: 1 livro, 12 pares.  Provável: 20 min (de 15 a 30).
Detecta diferenças a partir de uns 10%. Menores: use --perfil completo.
Vou alterar e depois desfazer: brilho, animações, Não perturbe, tela ligada.
```

### 2. Núcleo comum

```text
benchmark/device/
  bin/medir.dart
  lib/src/core/      adb, processos, relógio, diário em disco
  lib/src/shared/    aparelho, ajustes, térmica, estatística, resultado
  lib/src/features/
    versoes/  leitores/  calibracao/  restauracao/  envio/
  hosts/             moldes dos apps (casca comum + leitor)
  results/           resultados aceitos (JSON pequeno)
  .runs/             brutos locais, ignorados pelo git
```

Dependências apontam para dentro: `features` usa `shared`, que usa `core`.
`versoes` e `leitores` não se importam.

**Ajustes com diário.** Toda alteração é um objeto com quatro operações: ler,
aplicar, restaurar e conferir. Antes de aplicar, o valor original é gravado
em disco no PC **e** num arquivo no aparelho. Nenhum outro código pode mudar
configuração; um teste varre o fonte por `settings put` e equivalentes fora
desse módulo.

Entram no diário também o que na campanha antiga foi feito à mão:

| item | como desfaz |
|---|---|
| animações, brilho, Não perturbe, tema, tela ligada, taxa de atualização | valor original, ou apaga a chave que não existia |
| verificação de instalação por adb | idem |
| lista de isenção do Doze e grupo de espera dos hosts | remove só o que a ferramenta incluiu |
| bateria adaptável | valor original, onde houver chave; senão não mexe e avisa |
| modo avião, Wi-Fi | só em `leitores`; por adb onde funcionar; senão pede e lembra no fim |
| apps, livros, vídeos, traços e arquivos temporários | apaga só o que tem o prefixo da ferramenta |

O valor original só volta se o atual ainda for o que a ferramenta aplicou. Se
o dono mudou o brilho no meio, vale a escolha dele, e a ferramenta avisa.

**Toda saída restaura:**

| situação | o que acontece |
|---|---|
| fim normal, erro, Ctrl+C | restaura antes de sair; um segundo Ctrl+C não pula a etapa |
| cabo solto | espera 10 min, mostrando a instrução; reconectou, continua |
| PC desligado ou processo morto | um vigia no aparelho (script sob o usuário `shell`) restaura as configurações depois de 15 min sem sinal do PC |
| celular reiniciado no meio | o vigia morre junto; o próximo `medir` acha o diário e restaura antes de qualquer coisa |
| PC trocado ou pasta apagada | `medir restaurar` lê o diário do próprio aparelho |

O vigia não desinstala apps, só devolve configurações; o resto fica para o
próximo `medir`. Se ele sobrevive à retirada do cabo é **suposição a
provar** no PR 2, em Android de fabricantes diferentes. Se não sobreviver, a
garantia nesse caso passa a ser o `medir restaurar`, e a etapa 3 diz isso.

O arquivo do diário no aparelho é o último a ser apagado, e só depois da
conferência.

**Pausa e retomada.** Cada execução é gravada de forma atômica. Ao rodar de
novo com o mesmo par, perfil e aparelho, a ferramenta oferece continuar. Uma
sessão retomada mantém a semente e a ordem. Se mudaram o Android, a WebView,
os APKs ou as regras, ela recomeça e diz por quê. O PC é impedido de dormir
durante a medição.

**Tela.** A ferramenta nunca apaga a tela. O detector de bloqueio pronto na
`cmp-lockcheck` entra aqui: bloqueou, pausa e pede para desbloquear, sem
gastar tentativa. Na campanha antiga isso custou 10 execuções em 40 s
**[M]**.

**Traços.** O `stopPerfetto` atual puxa o traço e não o apaga do aparelho;
sobraram cerca de 75 MB **[E]**, a partir de 230 arquivos **[M]**. Passa a
apagar depois de conferir o tamanho do arquivo puxado, e a limpeza final
varre pelo prefixo.

**Térmica.** Sai o repouso fixo de 10 min por sessão e o de 30 s por
execução. No lugar:

- **Início:** espera a temperatura parar de variar (menos de 0,3 °C em
  2 min), com teto de 10 min.
- **Aquecimento:** as primeiras execuções não contam, até o aparelho entrar
  no regime da medição.
- **Entre execuções:** no mínimo 10 s, e o portão abre com a CPU a até 2 °C
  da mediana inicial da **própria sessão** e sem alerta térmico do Android.
- Se o portão não abre em 5 min, a referência é refeita **uma vez**, começando
  um bloco novo; pares e rodadas nunca atravessam blocos.

Nos dados antigos a abertura fria variou cerca de 3% por °C (correlação
fraca, 0,24) e a quente não variou **[M]**. Por isso o portão existe, e por
isso a ordem alternada é obrigatória. Aparelho sem sensor legível usa a
temperatura da bateria e o alerta do Android, e o resultado registra isso.

### 3. `versoes`

#### 3.1 A marca "página pintada"

**Definição.** O instante `rasterFinish` do primeiro quadro em que a árvore
do leitor contém uma página com conteúdo.

**Como obter, sem API nova.** O host procura, no fim de cada quadro, o objeto
de desenho `RenderGalleyPage` com `snapshot` não nulo dentro do
`GalleyReader`. No primeiro que achar, guarda o número do quadro e espera o
`FrameTiming` de mesmo número. O host continua importando só
`package:galley/galley.dart`; o acesso é pelo nome do tipo.

`ReaderReady`, que é público, **não serve** como marca: ele avisa que a página
está pronta, antes de ela ser pintada.

**Sonda feita [M]:** app Linux em release, versões 0.1.0, 0.2.0, 0.2.4 e
0.2.5 baixadas do pub.dev, dois livros, três aberturas cada. A marca saiu nas
24 aberturas, sempre depois do `ReaderReady` e sempre com `FrameTiming`
correspondente. Isso prova que o mecanismo funciona em código compilado nas
versões publicadas. **Não** foi provado em Android.

**Quando o interno mudar.** Depender de um nome interno é frágil, então a
falha tem de ser ruidosa:

- sem marca, a execução é inválida (`marca-ausente`); nunca vira número;
- cada versão suportada tem um teste de widget do host: nenhuma marca antes da
  página, exatamente uma depois;
- o mesmo teste roda contra a árvore local no CI, para acusar a mudança no PR
  que a fez. Ele é informativo e não bloqueia: conserta-se o host.

**Início da contagem:**

| medida | de | até |
|---|---|---|
| abertura fria | início do processo (`Process.getStartUptimeMillis`) | marca |
| abertura quente | o host manda abrir, com o processo vivo | marca |

Os dois relógios são o monotônico do Android; isso é conferido em cada
execução (a marca tem de cair entre o início e o fim vistos pelo adb).

**Marcas idênticas nos dois lados.** O código do host é um só, copiado para as
duas variantes e conferido por `sha256`. O resultado grava a versão da marca,
e resultados com versões diferentes dela não se comparam.

**Validação única contra o vídeo**, antes de publicar qualquer número:

- 10 aberturas frias e 10 quentes, com a marca e o vídeo na mesma execução,
  em duas versões do Galley, num aparelho;
- passa se a diferença marca–vídeo variar no máximo um quadro e se a razão
  A/B pelos dois métodos diferir menos de 2%;
- uma diferença constante é aceitável: ela se cancela na razão;
- não passou, `versoes` não publica abertura até a definição ser revista.

#### 3.2 O que mede

Tudo é comandado pelo próprio host. Nenhum toque é injetado, então funciona
também onde o fabricante bloqueia `input` por adb.

- **Abertura fria** e **três aberturas quentes** por execução (a mediana das
  três vira um valor).
- **Memória** (PSS), depois da página estável.
- **Viradas:** 15 chamadas de `next()` com a animação padrão; quadros acima do
  intervalo da tela, por `FrameTiming`.
- **Rolagem:** só no perfil completo, pelos mesmos quadros.
- **Tamanho do APK**, sem aparelho.

Viradas e rolagem saem **sem veredito** no começo: não há dado de dispersão
delas. O PR 4 mede essa dispersão e só então congela a regra.

#### 3.3 Duas variantes instaladas juntas

`--a` e `--b` aceitam:

| forma | origem |
|---|---|
| `0.2.4` | pub.dev |
| `tag:v0.2.5`, `ref:main` | git, com o commit resolvido e gravado |
| `local` ou um caminho | árvore local; mudanças não commitadas são marcadas e o resultado não pode ser enviado |

Cada variante é uma cópia gerada do molde, com `applicationId` próprio
(`…galleybench.a` e `…galleybench.b`), o mesmo Flutter e a mesma ABI, lida do
aparelho. As versões resolvidas das dependências vão para o resultado; se
diferirem entre os lados (ex.: `xml`), isso aparece na saída, porque faz parte
do que o usuário recebe.

Dois cuidados que o código atual não tem:

- `am start` usa hoje `<pacote>/.MainActivity`, que só acha a classe quando o
  pacote é igual ao `namespace`. Passa a usar o nome completo.
- Os rótulos A e B são sorteados entre os dois `applicationId`, para um efeito
  do nome ou da ordem de instalação não acompanhar sempre a mesma versão.

Versão antiga que não compila com o molde ou com o Flutter atual sai com "não
compila com esta ferramenta", sem adaptação escondida.

**Instalação em aparelho restrito.** A ferramenta reconhece os erros e explica:

| erro | orientação |
|---|---|
| `INSTALL_FAILED_USER_RESTRICTED` | ligar "Instalar via USB" nas opções do desenvolvedor (Xiaomi e similares) |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | há um host assinado por outro PC: pede para removê-lo (só pacotes da ferramenta) |
| política de empresa | o aparelho não serve; nada foi alterado |
| Play Protect | verificação de adb desligada durante a sessão e restaurada |

#### 3.4 Ordem e perfis

Os pares são AB, BA, AB, BA… Um par só vale com as duas execuções válidas e no
mesmo bloco térmico; se uma falha, o par inteiro é refeito.

| perfil | conteúdo | conta | total |
|---|---|---|---|
| rápido | `large`, 12 pares + 1 sequência de viradas por versão | 24 × 35 s = 14 min; viradas 3; preparo e fim 3 | **~20 min [E]** |
| completo | `small` e `large`, 30 pares cada, viradas e rolagem | 120 × 35 s = 70 min; gestos 12; preparo e fim 3 | **~1 h 25 [E]** |

Compilar fica fora da conta: 42,5 s para o host do Galley no PC do usuário
**[M]**, e o resultado fica em cache.

Os 35 s por execução são estimativa: parar e abrir 6 s, três quentes 10 s,
memória 3 s, espera térmica 16 s. A ferramenta mostra o ritmo real depois do
primeiro par.

**O que cada perfil enxerga [S]**, com o ruído do Galley medido por vídeo e a
correção para três medidas por livro:

| diferença real | rápido, 12 pares | completo, 30 pares |
|---|---|---|
| 5% | 21–27% de chance | 60–75% |
| 10% | 73–86% | ~100% |
| 20% | ~100% | ~100% |

O ruído da marca pode ser menor que o do vídeo; não se conta com isso. O
perfil rápido, então, serve para diferenças a partir de uns 10%.

#### 3.5 Saída

```
Abertura fria (large)    B/A 0,86 [0,81; 0,92]   0.2.5 é mais rápida
Abertura quente (large)  B/A 0,98 [0,93; 1,04]   não dá para afirmar
Memória (large)          B/A 1,01 [0,99; 1,03]   sem diferença maior que 5%
```

(Valores ilustrativos.) A razão é a mediana das razões dos pares, com IC por
bootstrap e confiança corrigida pelo número de medidas do perfil (98,3% para
três). Os vereditos:

- **mais rápida / mais lenta:** o IC inteiro fica fora de 1;
- **sem diferença maior que 5%:** o IC inteiro cabe em 0,95–1,05;
- **não dá para afirmar:** o resto, com a sugestão de usar o perfil completo.

Aqui o número de pares é fixo; não se espia o resultado para decidir parar.

### 4. `leitores`

Continua medindo **de fora**, igual para todos: a página está pintada quando a
imagem gravada chega ao estado final. Concorrentes, versões fixadas, hosts de
código mínimo e regra de "margem clara" seguem a spec de 12-04.

#### 4.1 Aceleração

O que a landing mostra define o perfil:

| perfil | conteúdo |
|---|---|
| **landing** (padrão) | abertura fria e quente, memória, viradas e APK; livros `small` e `large` |
| rápido | só abertura e memória, nos mesmos livros |
| completo | landing + `ja` + `ar` + rolagem |

`small` e `large` ficam porque a frase "abre livros mais rápido" exige margem
clara nos dois (spec de 12-04, §11).

Uma execução de abertura, antes e depois:

| etapa | hoje [M] | novo [E] |
|---|---|---|
| limpar dados e abertura de aquecimento | 8,4 s | 0 (uma vez por leitor e livro na sessão) |
| portão e repouso | 55,5 s | ~25 s |
| preparo da gravação | 2,4 s | 3 s |
| fria, quente e esperas do método | 25,6 s | ~24 s |
| vídeo, traço, térmica e análise | 5,5 s | ~3 s (análise em paralelo) |
| **total** | **97,5 s** | **~55 s** |

Conta do perfil landing, com o Galley e quatro leitores:

| parte | conta | tempo |
|---|---|---|
| preparo, repouso adaptativo, instalar | | ~5 min [E] |
| abertura, memória | 57 execuções em média **[S]** (p95 66, máx. 100) × 55 s | ~52 min [E] |
| viradas | 4 leitores × 6 execuções (de 5 a 10) × ~95 s | ~38 min [E] |
| restaurar e relatório | | ~2 min [E] |
| **total** | | **~1 h 40 [E]**, até ~2 h 30 se tudo for ao máximo |

Na primeira vez somam-se a calibração, de 15 a 20 min **[E]**, e a compilação
dos hosts, de uns 5 min **[M]** no PC do usuário. Sem nenhuma mudança por
execução, só com menos execuções, a abertura levaria ~93 min.

A incerteza maior está nas viradas, das quais não há dado. Se o PR 10 mostrar
que o total passa de 2 h 30, corta-se o número de viradas por sequência, nunca
a regra de decisão.

**Mudanças que dão o ganho:**

1. **Repetição sequencial.** Rodadas completas até 5 execuções por célula;
   depois, avaliação em 5, 6, 8 e 10. A célula para com veredito claro a 99%
   (95% na última avaliação), com o IC todo entre 0,91 e 1,10, ou com IC
   estreito (limites a até 1,20× um do outro).
   - Erro **[S]**: quando a razão real está exatamente na margem de 1,10, a
     regra afirma "melhor" em 1,1–1,9% das vezes, contra 1,7–2,1% com 10
     fixas. Sem o rigor de 99% subiria a 3,3%.
   - Preço **[S]**: com razão real de 1,25, a chance de afirmar cai de 89–94%
     para 83–90%.
   - Corte **[S]**: no cenário A inteiro, 41% menos execuções.
   - O Galley só para quando todos os concorrentes daquele livro pararam.
2. **Abertura fria e quente na mesma execução**, como já é, com a memória lida
   entre elas.
3. **Viradas em ritmo fixo de 3 s**, no lugar da espera por captura de tela
   (~4,9 s por gesto hoje **[E]**). O traço mostra depois se a tela ainda se
   mexia; o gesto contaminado é marcado, com a mesma regra para todos. São 15
   por sequência, no lugar de 30.
4. **Edição `virada` do livro grande**, que já começa no primeiro capítulo.
   Hoje cada leitor que pagina precisa de 8 a 32 viradas para chegar lá
   **[M]**, número achado à mão.
5. **Falha sistemática desiste cedo.** Três tentativas seguidas com o mesmo
   motivo e nenhuma válida: a célula sai como "falhou", com o motivo à vista.
   Falhas do ambiente (cabo, bloqueio, térmica) não contam. O `cosmos_epub`
   em árabe gastou 8 tentativas assim e iria até 20 **[M]**.
6. **Vídeo só para abertura.** Resposta e quadros perdidos das viradas saem do
   traço; o cenário de virada por vídeo deixa de existir.

#### 4.2 Reaproveitar resultados dos concorrentes: **não** (recomendação)

A ideia: se a versão do leitor, o host, o aparelho, o Android, a WebView e a
calibração são os mesmos, guardar os resultados dos concorrentes e medir só o
Galley e um leitor-âncora.

| | medir tudo | Galley + âncora |
|---|---|---|
| tempo | ~1 h 40 [E] | ~1 h 05 [E] |

O que os números dizem:

- Entre duas sessões **do mesmo dia**, com tudo igual, a mediana de cada
  célula se moveu 2% no caso típico, 5,3% no p90 e até 7,9% **[M]**.
- O movimento **não foi comum**: na fria do `small`, o Galley foi −1%, o
  `flutter_epub_viewer` +7% e o `flutter_readium` −4% **[M]**. São amostras
  de 4 a 6 execuções, então parte é ruído, mas uma âncora só não tem como
  provar que os outros não se mexeram.
- Uma âncora com 10 execuções acusa uma deriva de 10% em 78% das vezes na
  fria; de 5%, em 38% **[S]**.
- Não há medida de um dia para outro.

Recomendo **não**, porque se perde a proteção principal, a ordem intercalada,
para poupar uns 35 min de máquina sem ninguém olhando. A condição também
quase nunca valeria: a WebView e o Android se atualizam sozinhos entre dois
lançamentos.

Revisão possível: se três sessões completas, em dias diferentes, mostrarem
que **cada** leitor varia menos de 3%, a proposta volta com dado. O resultado
já grava tudo o que essa conta precisa.

#### 4.3 Calibração automática

Roda uma vez por aparelho e fica em cache, amarrada a modelo, Android,
WebView, resolução, densidade, taxa, hosts e versão da ferramenta. Qualquer
diferença refaz.

| o quê | como |
|---|---|
| resolução, densidade, barras, recorte | `wm` e `dumpsys window`; a região medida é a tela sem as barras, com folga |
| taxa de atualização | fixa em 60 Hz quando o aparelho aceita, e confere; senão usa a ativa. Todo limite em quadros vem da taxa real. Mudou no meio, a execução é inválida |
| ABI | a primeira da lista do aparelho que o Flutter compila |
| gestos | em dp: virada de 256 dp (até ⅔ da largura), rolagem de 427 dp (até metade da altura); equivalem aos valores usados no A13 |
| botão "Abrir" | a casca comum informa a posição; nada de procurar na imagem |
| referência de cada leitor | três aberturas têm de terminar na mesma imagem (IoU ≥ 0,90), com tinta suficiente |
| atraso do medidor | atraso conhecido de 500 ms no host `baseline`, 5 vezes |

**Relógio do vídeo.** O método atual lê metadados que o `screenrecord` embute
no arquivo e só foi confirmado no Android 14 do A13. Para outros aparelhos
haverá um segundo caminho: a casca comum pinta um quadro de sincronia, com
instante conhecido, no começo de cada gravação. É **suposição a provar** no
PR 9, comparando os dois caminhos no mesmo aparelho.

**Critério de aceite:** relógio disponível por um dos caminhos; atraso medido
com variação de até um quadro; referência estável em todos os leitores;
`input` funcionando. Falhou, a mensagem diz o quê e o que ainda dá para fazer:

```
Este aparelho não serve para "leitores": o Android dele bloqueia toques
por adb. Nas opções do desenvolvedor, ligue "Depuração USB (configurações
de segurança)" e tente de novo. "versoes" funciona aqui do jeito que está.
```

A igualdade de texto por tela (spec de 12-04, §7.4) usa as escalas de fonte
achadas no A13. Em outro aparelho elas não são reajustadas; a ferramenta
compara a tinta por tela com a do Galley e registra a diferença.

### 5. O que cada aparelho precisa ter

"Qualquer Android" tem limites, que a ferramenta testa em vez de supor pela
versão:

| | precisa | sem isso |
|---|---|---|
| `versoes` | Android 7 (API 24) ou mais novo, instalação por adb | não roda |
| `leitores`, abertura | `screenrecord`, `input` por adb e relógio do vídeo | só `versoes` |
| `leitores`, viradas | Perfetto com os eventos de quadro | sai sem viradas, dito no resultado |

Emulador é recusado para resultado; só serve para testar a ferramenta.

### 6. Honestidade

- **O Galley perdeu, publica-se.** O resultado enviado contém todas as células
  do perfil, inclusive perdas, empates e "falhou". O validador recusa JSON com
  célula faltando sem motivo.
- **Regras congeladas.** Perfis, limites, margens e livros ficam num arquivo
  versionado; o `sha256` dele vai no resultado. Mudou a regra, muda a versão, e
  versões diferentes não se misturam na landing.
- **Sem escolher a melhor sessão.** Cada sessão tem um identificador criado no
  começo. Ao enviar, a ferramenta lista as outras sessões completas do mesmo
  par e aparelho e declara quantas houve.
- **Fator anunciado** é o limite inferior do IC, como na spec de 12-04 (§11).
- **Frase da landing** cita aparelho, versão e data.
- Falsificação não dá para impedir. O CI pega erro e incoerência; na landing
  só entram sessões do mantenedor ou repetidas por outra pessoa.

**Brutos:**

| dado | onde fica |
|---|---|
| valores de cada execução, inválidas com motivo, temperaturas, ordem | no JSON, no git (~50 KB **[E]**) |
| traços e a curva de tinta das campanhas da landing | asset de uma release `bench-device-<data>`, com `sha256` no JSON; só do mantenedor |
| vídeos | só no PC de quem mediu, apagáveis com `medir limpar` |

Com a curva de tinta por quadro qualquer um refaz a conta da abertura sem o
vídeo. Quem duvidar do vídeo pode repetir a medição.

### 7. Contribuição

`medir enviar` grava
`benchmark/device/results/<medidor>/<modelo>/<data>-<id>.json`, mostra o
conteúdo inteiro e explica como abrir o PR. Se houver `gh`, oferece abrir; nunca
envia sozinho.

**Privacidade por lista de permissão.** Só estes campos existem no esquema:

- fabricante, modelo comercial, SoC, RAM (arredondada), versão do Android e do
  patch, versão da WebView, resolução, densidade, taxa e ABI;
- versões dos leitores, Flutter, ferramenta e regras; `sha256` de APKs e
  livros;
- valores, ordem, temperaturas, bateria em faixas de 10%, motivos de
  inválida (códigos, nunca texto livre);
- data, sem hora, com o tempo relativo ao início.

Não existem: serial, fingerprint do build, nome do aparelho, contas, lista de
apps, idioma, operadora, caminhos do PC e mensagens de erro cruas. Chave
desconhecida é erro, na ferramenta e no CI. O nome de quem contribui é o do
próprio PR.

**Validação no CI**, só leitura e sem executar nada do PR: esquema, tamanho até
200 KB, livros e regras conhecidos, ordem alternada, número de execuções,
valores plausíveis e razões e ICs recalculados a partir dos brutos. Os APKs são
compilados em cada PC, e o build não é reproduzível bit a bit; por isso o
`sha256` deles identifica, mas não prova. A revisão humana decide o resto.

Modelos seguidos: tabela por chip com comando e versão fixos
([llama.cpp](https://github.com/ggml-org/llama.cpp/discussions/4167)) e
verificador automático mais revisão
([MLPerf](https://github.com/mlcommons/policies/blob/master/submission_rules.adoc)).

### 8. Suporte de PC

| | Linux | macOS | Windows |
|---|---|---|---|
| estado | funciona hoje | não testado | não testado |
| falta | — | `trace_processor` e `sha256` por plataforma | idem; trocar `which` e `chmod`; `gradlew.bat`, `apkanalyzer.bat`; caminhos e fim de linha |

`versoes` precisa só do Flutter e do SDK do Android. `leitores` pede também
`ffmpeg`; o `trace_processor` é baixado e conferido pela ferramenta.

Os três sistemas entram no CI **sem aparelho**: testes completos e o comando
`medir versoes --simulado`, de ponta a ponta contra um adb falso. Isso prova a
ferramenta, não a medição. macOS e Windows ficam como "experimental" até
alguém completar uma sessão real em cada um.

Exigir Flutter e SDK já é um obstáculo para quem não programa. O PR 12,
opcional, publica a ferramenta e os APKs prontos numa release.

### 9. Testes

**adb falso.** Um executável de verdade, no lugar do `adb`, com um aparelho
simulado em memória: configurações, pacotes, arquivos, processos, temperatura
e tela. As respostas saem de gravações reais já limpas, com ao menos dois
fabricantes e três versões do Android conforme aparecerem contribuições.

**Falhas injetadas**, cada uma em pontos diferentes da sessão:

| falha | esperado |
|---|---|
| tela bloqueada | pausa, retoma, nenhuma tentativa gasta |
| cabo solto, antes e durante uma execução | espera, refaz a execução, continua |
| processo morto em **cada** etapa | o próximo `medir` restaura e retoma |
| Ctrl+C, uma e duas vezes | restaura |
| disco cheio, no PC e no celular | para com mensagem e restaura |
| traço ou vídeo cortado | inválida, com motivo |
| app não abre ou morre no meio | inválida; três seguidas encerram a célula |
| aparelho quente que não esfria | pausa e bloco novo |
| marca ausente ou duplicada | inválida, nunca número |
| ajuste mudado pelo dono no meio | mantém o do dono e avisa |

**Teste central:** depois de qualquer falha e do próximo `medir`, o estado do
aparelho simulado é **igual** ao inicial. Roda com sequências sorteadas, com a
semente impressa.

**Estatística:** as simulações desta spec viram teste, com semente fixa e
limite para o erro.

**Emulador no CI:** uma vez por noite, `versoes` com um par, sem julgar
números, para pegar mudança no `adb`, no `am start` ou no build.

Todo conserto segue a regra da casa: teste que falha antes, conserto, teste de
regressão.

### 10. Landing

O `results.json` v1 aceita só frases prontas, um aparelho e uma data. O v2:

```json
{
  "v": 2,
  "versions": [
    {
      "device": "<modelo>", "android": "14", "date": "2027-01-10",
      "base": "0.2.5", "head": "0.3.0", "source": "https://…/arquivo.json",
      "metrics": [
        { "id": "open-cold", "book": "large", "ratio": 0.86,
          "ci": [0.81, 0.92], "verdict": "faster" }
      ]
    }
  ],
  "readers": [
    {
      "device": "<modelo>", "android": "14", "date": "2027-01-10",
      "galley": "0.3.0", "source": "https://…/arquivo.json",
      "cells": [
        { "metric": "open-cold", "book": "large",
          "reader": "flutter_readium", "version": "0.10.2",
          "ratio": 1.66, "ci": [1.58, 1.71], "verdict": "galley-better" }
      ]
    }
  ],
  "claims": [], "methodologyUrl": "https://…"
}
```

(Valores ilustrativos.) Um gerador monta o arquivo a partir de `results/`;
ninguém escreve número à mão. Cada aparelho é um bloco, sem média entre eles.
O v1 continua aceito.

Neste trabalho entram o leitor do v2, o gerador e os testes. Sem
`results.json`, a página continua em "em andamento", como hoje.

**Pede OK de design do usuário**, com proposta feita pela skill impeccable:

- como mostrar razão e intervalo para quem não é técnico;
- como mostrar perdas e empates com o mesmo peso das vitórias;
- o que fazer com muitos aparelhos: seletor, lista ou só o principal;
- se a comparação de versões fica na landing ou numa página própria.

## Emendas à spec de 2026-12-04

Aplicadas ao texto dela no PR 1, na seção "Emendas", com data e link para cá.

| onde | antes | agora |
|---|---|---|
| §3 "Outros aparelhos" | só o Galaxy A13 | qualquer Android que passe na calibração; cada aparelho é um resultado próprio |
| §4 e §6(b), cronômetro interno | proibido | continua proibido contra outros leitores; liberado **só** entre versões do Galley, onde a arquitetura é a mesma |
| §5, aparelho e commit | A13; commit do 0.1.0 | aparelho livre; versões publicadas ou commit marcado |
| §5, §7.2, ABI | `android-arm` | a do aparelho |
| §8, livros | mesma edição em tudo | mais a edição `virada`, só para as viradas |
| §9.1, preparação | ajustes à mão e "nunca hibernam" | só ajustes do diário; o que não dá por adb é avisado |
| §9.1, taxa | 60 Hz do A13 | 60 Hz se possível; senão, a ativa, registrada |
| §9.2, portão | repouso de 10 min da 1ª sessão; +3 °C / +2 °C | referência da própria sessão, adaptativa |
| §9.2, repouso | 30 s fixos | 10 s no mínimo, mais o portão |
| §9.2, repetições **[U]** | 10 por célula | sequencial, de 5 a 10 |
| §9.2, prelúdio | limpar e aquecer a cada execução | uma vez por leitor e livro na sessão |
| §10.3, virada por vídeo | resposta e assentamento no vídeo | pelo traço |
| §10.9, plano | cenários A a F | perfis `landing`, `rápido` e `completo`; a CPU da abertura (B) sai |
| §11, intervalos de ordem | 2º e 9º de 10 | abaixo de 8 execuções, mínimo e máximo |
| §11, segundo dia | repetir uma célula | sai do perfil landing; várias sessões do mesmo aparelho são mostradas lado a lado |
| §12, lugar | `benchmark/competitors/readers/` | `benchmark/device/` |
| §13, resultados | `results/<data>-a13/` com CSV, capturas e quadros | um JSON por sessão; capturas não são versionadas |
| §14, vídeo da landing | parte da campanha | tarefa à parte, opcional |

A repetição **[U]** e o aparelho único **[U]** eram decisões do usuário. O
pedido de 2026-12-23 muda o aparelho; a mudança das repetições está na lista
de decisões dele, abaixo.

A pendência "Repouso adaptativo" e a "sem nada fixo do A13" ficam cobertas
aqui. A "Comparativo → `results.json`" muda para o v2.

## Integração e plano de PRs

O trabalho existente soma 426 arquivos e cerca de 43 mil linhas **[M]**. Ele
não entra por merge: cada PR sai da main e traz a sua parte por cópia, com um
commit novo. O histórico da branch **não** vai para a main.

Fica de fora: `results/`, `builds/`, a calibração do A13, as capturas, o
relatório antigo, a análise de gestos por vídeo e tudo o que é fixo do A13.

**Varredura obrigatória**, em cada PR, sobre os arquivos que entram: serial,
caminhos do usuário, nomes de apps, contas, fingerprint. As gravações de
teste são limpas ou refeitas. A varredura vira um teste, com padrões genéricos
e sem listar os dados procurados.

Tamanhos **[E]**, em linhas sem moldes gerados e arquivos de lock. "Reuso" é
código já revisado nas branches.

| PR | conteúdo | linhas | reuso | depende de |
|---|---|---|---|---|
| 1 | docs: esta spec, a de 12-04 com emendas e o plano | ~900 | alto | — |
| 2 | núcleo: adb, bloqueio, diário e restauração, vigia, térmica, `stopPerfetto` corrigido, adb falso | ~3.500 | médio | 1 |
| 3 | host do Galley com a marca, variantes por origem, testes da marca nas versões publicadas | ~1.500 | baixo | 2 |
| 4 | `versoes` completo: assistente, pares, retomada, estatística, saída | ~2.800 | médio | 3 |
| 5 | CI nos três sistemas, emulador noturno, guia em português e inglês | ~700 | baixo | 4 |
| 6 | `enviar`, esquema, validador no CI | ~1.200 | baixo | 4 |
| 7 | análise de vídeo e traço | ~4.500 | alto | 2 |
| 8 | hosts dos quatro leitores e do `baseline`, livros | ~2.500 | alto | 3 |
| 9 | calibração automática e relógio alternativo | ~2.500 | baixo | 7, 8 |
| 10 | `leitores`: perfis, sequencial, desistência, relatório | ~3.500 | médio | 9 |
| 11 | `results.json` v2, gerador e página aprovada | ~1.200 | baixo | 6, 10, OK de design |
| 12 | opcional: ferramenta e APKs prontos em release | ~600 | baixo | 10, decisão do usuário |

Os PRs 2 e 7 passam do tamanho confortável e podem ser divididos no plano
(ex.: 2a adb e adb falso, 2b diário e restauração). Do 1 ao 4, o usuário já
tem o medidor de versões; 7 e 8 podem andar em paralelo com 5 e 6.

**Precisam do celular:** validação da marca (PR 4, ~40 min **[E]**), prova do
vigia (PR 2), dispersão das viradas (PR 4), relógio alternativo (PR 9) e a
primeira sessão `leitores` (PR 10). Antes da primeira, o celular do usuário
tem de ser restaurado da campanha antiga com a ferramenta **antiga**; as
branches e a pasta de resultados só podem ser apagadas depois disso.

## Critérios de aceite

1. Uma pessoa que não participou do projeto completa `versoes` só com o guia.
2. Em cada falha da seção 9, o aparelho simulado termina igual ao começo; no
   aparelho real, Ctrl+C, cabo solto e PC desligado foram testados.
3. A marca passou na validação contra o vídeo.
4. A mesma versão dos dois lados (0.2.5 × 0.2.5) não dá "mais rápida" nem
   "mais lenta" em três sessões do perfil rápido.
5. `versoes` rápido termina em até 30 min e `leitores` landing em até 2 h 30,
   no A13.
6. Um segundo modelo de aparelho, de outro fabricante, completa os dois ou
   recebe a mensagem correta de por que não serve.
7. Nenhum campo fora da lista de permissão passa pela ferramenta ou pelo CI.
8. `dart pub publish --dry-run` não lista nada de `benchmark/device/`.

## Riscos

- **A marca depende de um nome interno.** Coberto por teste em cada versão e
  por falha ruidosa. Se ficar caro, um evento público de "página pintada" pode
  ser proposto em outra spec, só para versões futuras.
- **As viradas não têm dado de dispersão.** O tempo de `leitores` pode subir.
- **Regra sequencial calibrada num dia e num aparelho.** Cada campanha
  guarda o necessário para refazer a simulação; mudança de regra vale só para
  as seguintes.
- **Menos repouso pode aumentar o ruído.** O PR 4 mede com 10 s e com 30 s
  antes de congelar.
- **Fabricantes que matam processos ou bloqueiam adb.** O pid é conferido, e a
  mensagem explica.
- **Aparelho do usuário como única fonte no começo.** A landing cita o
  aparelho e não generaliza.

## Decisões

**Do usuário (2026-12-23):** caminho A; `versoes` sem vídeo com marca do app;
acelerar também `leitores`, que alimenta a landing; qualquer pessoa, qualquer
Android, qualquer um dos dois; campanha antiga descartada; resultado
informativo, sem bloquear lançamento.

**Do autor, revisáveis:** contribuição por PR com JSON (destino deixado a
critério do autor); não reaproveitar resultados de concorrentes; marca pelo
nome do tipo, sem API nova; perfis e número de pares; restaurar só o que ainda
está como a ferramenta deixou; 60 Hz quando possível; vídeos nunca saem do PC;
`benchmark/device/` como lugar novo; `versoes` com número fixo de pares.

**Que restam ao usuário:**

1. Aceitar a repetição sequencial (5 a 10) no lugar das 10 fixas que ele
   definiu em 12-04.
2. Aceitar que `leitores` mostre "este aparelho não serve" em alguns modelos,
   como limite de "qualquer Android".
3. O design da seção da landing (lista da seção 10) e se a comparação de
   versões aparece nela.
4. Publicar APKs prontos, inclusive os dos concorrentes, numa release (PR 12).
5. Emprestar o celular para as provas listadas, depois de restaurá-lo.
