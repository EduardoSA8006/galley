# Galley — Comparativo contra leitores concorrentes no Android

- **Data:** 2026-12-04
- **Status:** **aprovado pelo usuário em 2026-12-04**; **emendado em 2026-12-07** (ver "Emendas")
- **Documento pai:** `2026-11-24-galley-arquitetura-design.md` (§2 meta 2, §6 "Comparação com concorrentes" e "Quando vale"); SP2 (`2026-11-24-galley-sp2-benchmark-design.md`), dono do `benchmark/`.
- **Depende de:** SP1 a SP7 mergeados (SP7b: PR #11, `7c17710`). Nada do pacote `galley` muda: o projeto inteiro vive em `benchmark/competitors/readers/` e em `docs/`.
- **Fontes:** levantamento de concorrentes (2026-12-04, dados do pub.dev nessa data); levantamento de evidências para a landing (2026-12-04, só leitura, sobre `97251b2`); `benchmark/README.md` (render, "Aparelho físico", `size`); `docs/PENDENCIAS.md` ("Benchmark", "Aparelho físico", "Plano de publicação"); as notas do crash do AOT do Dart, fora do repositório, em `/home/eduardo8006/Documentos/projetos/flutter-contrib/DART-aot-linearscan-crash.md` (no repositório: `docs/PENDENCIAS.md` e `benchmark/bin/bench_runner.dart`).
- **Entrega:** uma campanha de medição no aparelho, com harness, dados brutos, relatório e um vídeo; um plano e um PR (§16).

Legenda das decisões: **[U]** decisão do usuário (2026-12-04), inclusive as propostas do coordenador que o usuário aceitou; **[A]** chamada do autor deste spec, com o motivo, para revisão (lista na §19).

## Emendas

- **2026-12-07 [U] mudança de método aprovada pelo usuário: instante do toque e relógio vídeo ↔ aparelho.** Sonda: `.superpowers/sdd/2026-12-04-galley-comparativo-concorrentes/sonda-toque.md`. O círculo do `show_touches` **não aparece** para toques injetados por `input` no A13; os trechos que dependiam dele (§9.1, §10.1, §10.2, §10.3, §14) estão marcados "substituído pelo método de 2026-12-07". O método novo:
  - **Tempo de cada quadro:** a trilha de metadados do Winscope que o `screenrecord` do Android 14 embute no MP4 (assinatura `#VV1NSC0PET1ME2#`: `realToElapsedTimeOffsetNanos` + o BOOTTIME em ns de cada quadro). PTS do vídeo = `ts[i] − ts[0]`; o offset bate com o `clock_snapshot` do Perfetto em < 1 µs.
  - **Instante de cada toque injetado:** um Perfetto mínimo (só atrace `input`, ~180 KB por 30 s) gravado junto com **toda** execução de vídeo; o `down`/`up` é a fatia `interceptMotionBeforeQueueing` (ou a subida do contador `iq` do InputDispatcher) em BOOTTIME, com precisão de µs, igual para Flutter, WebView e nativo.
  - **Removidos:** o toque de sincronia, o `syncAfter`, o alinhamento por intervalo de offset, a assinatura do círculo (`touchSignature`, `touchOverText`, `touchBoxes`). O `date` anterior ao `input` erra o toque em 62–82 ms (sobe o `cmd input`) e por isso nunca é o instante do toque. Nunca misturar MONOTONIC com BOOTTIME (no A13, BOOTTIME − MONOTONIC ≈ 205 639 s). Erro total ≤ 1 quadro, só pela quantização do vídeo; o timestamp do quadro cai 5–14 ms depois do início do `composite` que o produziu, igual para qualquer app.
  - **Perfetto completo e vídeo continuam separados** (§10.2); só o Perfetto mínimo de `input` acompanha o vídeo (carga desprezível).
- **2026-12-07 decisões da execução (registro SDD, já decididas; refletidas aqui):**
  - **Alvo do APK:** `android-arm` (armeabi-v7a): o userland do A13 é de 32 bits; `targetPlatform` obrigatório em `campaign.yaml` e conferido no `freeze` e no `install` (§7.2, §10.8).
  - **Memória:** só o `TOTAL PSS` (o do Android já inclui o Swap PSS); o Swap PSS fica nos dados (§10.6).
  - **Janela de animação por gesto:** do `down` ao fim do assentamento medido pelo vídeo; paradas dentro dela contam como quadros perdidos (antes a janela fechava no primeiro intervalo ≥ 200 ms) (§10.4).
  - **Quadros perdidos comparados pela DIFERENÇA** das taxas por execução, em pontos percentuais, com `droppedMarginPp` 1,0 congelado (§11).
  - **Assentamento censurado à direita**, em vez de invalidar a execução; **gestos perdidos ou contaminados marcados por gesto**, com `maxLostGestureFraction` 0,1 (§10.3).
  - **Renderer da WebView obrigatório na soma de memória** de `flutter_epub_viewer` e `flutter_readium` (`webviewRenderer`); ausente → `'sem-renderer'` (§10.6).
  - **Build "de fábrica" com restrição transitiva:** concorrente que não compila de fábrica pode usar uma restrição de dependência transitiva dentro da faixa que ele próprio declara (`epub_view`: `html<0.15.7`; `cosmos_epub`: `isar_community 3.3.2`), registrada como `outOfTheBox` (§7.3, §17).

## 1. Intenção e porquê

Antes de publicar o Galley 0.1.0 no pub.dev, a landing page (galley.eduardoalves.online) quer apresentar o diferencial do pacote: **leve, várias vezes mais rápido que os leitores existentes e capaz de renderizar muitas escritas**. Hoje não há evidência para "mais rápido" nem para "mais leve":

- Nunca houve comparação de **render** contra outro leitor. O que existe é o `compare` do SP2, que mede só parsers de container (Galley × `epubx` × `epub_plus` × `epub_pro`), e nenhum número dele foi gravado no repositório.
- Os poucos números diretos que existem são **desfavoráveis**: abertura de livro pequeno no `compare` (concorrentes ~0,8 ms, Galley ~1,3 ms; PENDENCIAS "Benchmark") e memória do leitor de CSS contra o `csslib` (PENDENCIAS, SP4).
- Os números próprios do Galley (`render/*`: primeira página em 0,6–0,8 s, virada sem jank, RSS ~280 MiB, APK +3,00 MiB) são de desktop com raster por software, não de aparelho, e a tabela do checklist de aparelho físico (`benchmark/README.md`) está vazia.

**[U]** Medir antes do lançamento, numa comparação real e em ambiente controlado: números head-to-head reproduzíveis, no aparelho do usuário, mais um vídeo gravado localmente para a landing. **[U]** Se o Galley perder em alguma métrica, o resultado verdadeiro é publicado assim mesmo; as melhorias vêm depois, como itens de PENDENCIAS. A landing só anuncia o que tiver **margem clara** (§11).

## 2. Metas

1. Números comparáveis de **abertura** (tempo até o texto visível, fria e quente, em quatro livros), **virada de página** (latência e quadros perdidos), **rolagem**, **memória** (PSS), **CPU** e **tamanho do APK**, para o Galley e para os concorrentes da §7, no mesmo aparelho e nas mesmas condições.
2. Medição **de fora** do app, pelas ferramentas do Android, igual para todas as arquiteturas (widgets Flutter, WebView, SDK nativo).
3. Reprodutível por terceiros: harness, versões fixadas, livros por `sha256`, dados brutos e relatório no repositório, com o passo a passo para refazer.
4. Uma lista de **afirmações permitidas** para a landing, cada uma ligada à métrica, ao intervalo e às condições que a sustentam.
5. Um vídeo lado a lado do Galley e do concorrente mais rápido fazendo a mesma coisa, gravado no aparelho.
6. Os pontos em que o Galley perde ou empata viram itens de PENDENCIAS; a tabela "Aparelho físico" do `benchmark/README.md` ganha a primeira linha (Android).

## 3. Não-metas

- **Gate de CI.** A campanha é manual, num aparelho só; não bloqueia PR nem release. A decisão de transformá-la no gate contra concorrentes da 1.0 fica para o passo 4 do plano de publicação (§15).
- **iOS, web e desktop.** Só Android. Web está fora do Galley por decisão do spec de arquitetura; iOS fica para outra campanha.
- **Outros aparelhos.** Só o Galaxy A13 do usuário **[U]**; o relatório diz que os números valem para ele e não generaliza.
- **Recursos de leitura** (busca, seleção, marcações, notas, TTS): fora do comparativo; cada concorrente tem um conjunto diferente e o lançamento não depende disso.
- **Nota de fidelidade visual.** As capturas de cada livro em cada leitor entram como registro (§10.10), sem pontuação.
- **O readlivra** **[U]**: irrelevante aqui.
- Concorrentes fora da §7.1 (`flureadium`, FolioReader e derivados, `sakura_epub` e os demais do levantamento).
- Bencher: os resultados não sobem para o Bencher (não há testbed de aparelho); ficam no repositório **[A]**.

## 4. Anti-metas

- **Montagem que favoreça o Galley:** host diferente por concorrente sem motivo registrado, livro escolhido porque um concorrente falha nele, configuração padrão do Galley contra configuração ruim do concorrente, ordem fixa de execução (o primeiro a rodar pega o aparelho frio), corte de execuções ruins do Galley.
- **Afirmação sem dado:** nenhuma frase da landing sem linha correspondente na lista de afirmações (§15); nenhuma extrapolação de um livro para "livros" nem do A13 para "Android".
- **Ajustar o Galley para o benchmark antes de medir.** A campanha mede o commit marcado (§12) como está; otimizações vêm depois, numa campanha nova, sem apagar a anterior.
- Alterar o código dos concorrentes (patch, fork) para fazê-los compilar ou rodar mais rápido. Falha de build é resultado registrado **[U]**.
- Escolher a execução do vídeo pela melhor do Galley e pela pior do concorrente (§14).
- Medir de dentro do app com cronômetro próprio **[U]** (§6).

## 5. Restrições

- **Aparelho [U]:** Samsung Galaxy A13 (SM-A135M), Exynos 850 (8× Cortex-A55), ~3,8 GB de RAM, Android 14 (API 34), One UI, 1080 × 2408 a 60 Hz. Sem root: nada de `drop_caches`, de fixar frequência de CPU nem de cortar a carga por software do kernel.
- **Toolchain [U]:** Flutter 3.50.1 estável (Dart 3.14.0), o mesmo em todos os hosts; build **release**. O CI do benchmark segue em 3.47.5; esta campanha é à parte.
- **Commit do Galley medido [A]:** o commit que vira o 0.1.0 (ainda no `xml` 6.6.1), porque os números da landing descrevem o que os usuários instalam. A campanha é repetida depois da migração para o `xml` 7.2.0 (`docs/superpowers/specs/2026-12-04-galley-xml7-migracao-refatoracao-design.md`) e os resultados são atualizados.
- Nenhuma dependência nova no pacote `galley`. As dependências dos concorrentes ficam só nos apps host (`publish_to: none`); `benchmark/` já está fora do `.pubignore` e da análise da raiz (`analysis_options.yaml`), e cada host tem a sua análise.
- O host do Galley usa só a API pública (`package:galley/galley.dart`), como o `example/`.
- Licenças: os quatro concorrentes são MIT ou BSD-3; os livros são domínio público ou CC-BY-SA (§8). Os bytes dos livros seguem a regra do corpus: não entram no git (§8).
- Arquitetura dos hosts: o mínimo de código, iguais entre si (§7.2); não se aplica a regra feature-first/MVVM do pacote, porque cada host é um `main.dart` de poucas dezenas de linhas **[A]**.

## 6. Abordagens consideradas

Discutidas na conversa; **[U] escolhida a (a)**.

| Abordagem | Troca | Decisão |
|---|---|---|
| **(a) Um app host mínimo por leitor, todos iguais, medidos de fora** por ferramentas do Android (Perfetto, `dumpsys meminfo`, `screenrecord`, tamanho do APK, CPU) dirigidas por um script no PC via adb | justa entre arquiteturas: o que se mede é o que chega à tela e o que o sistema contabiliza, sem depender de onde cada pacote desenha; mais trabalho de montagem e de análise de vídeo | **escolhida** |
| (b) Um app só com todos os leitores e cronômetros internos | menos montagem; mas injusta com os leitores de WebView, cujo desenho acontece fora do Flutter (o callback "carregou" não é o texto na tela), e mistura memória e APK de todos num processo | descartada |
| (c) Cronômetro manual | rápido de começar; impreciso (±100 ms), não reprodutível | descartada |

## 7. Concorrentes e apps host

### 7.1 Lista **[U]**

| Leitor | Versão fixada | Arquitetura | Cenários |
|---|---|---|---|
| Galley | commit marcado (§12) | motor próprio em Dart, `Canvas` | abertura, virada, rolagem, memória, CPU, APK |
| `flutter_epub_viewer` | 2.2.1 | WebView (`flutter_inappwebview`) + epub.js | abertura, virada, rolagem, memória, CPU, APK |
| `flutter_readium` | 0.10.2 (Readium kotlin-toolkit 3.4.0) | SDK nativo (WebView dentro do navigator) | abertura, virada, rolagem, memória, CPU, APK |
| `epub_view` | 3.3.0 | widgets Flutter (`flutter_html` + `epubx`) | abertura, **só rolagem** (não pagina), memória, CPU, APK |
| `cosmos_epub` | 1.0.1 | widgets Flutter, paginação própria, page-flip | abertura, virada, memória, CPU, APK — **só se o host compilar**; falha de build é resultado registrado |

Mais um host **`baseline`** **[A]**: o mesmo app sem leitor (tela inicial e uma tela vazia). Serve para o delta de APK (quanto cada leitor acrescenta), para a memória de base do Flutter e para a calibração do medidor de tempo (§10.2). Versões são as do `pubspec.lock` de cada host, commitado; a versão do kotlin-toolkit vem do Gradle (`dependencies` exportado para o registro da campanha).

### 7.2 Requisitos comuns a todos os hosts

- Criados com o mesmo `flutter create` (Flutter 3.50.1), mesmo `applicationId` com sufixo (`online.eduardoalves.galleybench.<leitor>`), mesmo `minSdk` 24 (o maior exigido, do `flutter_readium`), `targetSdk` padrão do template, build `flutter build apk --release --split-per-abi --target-platform android-arm` (armeabi-v7a: o userland do A13 é de 32 bits; emenda de 2026-12-07; `targetPlatform` é campo obrigatório de `campaign.yaml` e é conferido no `freeze` e no `install`), R8 e encolhimento padrão do template.
- **Configuração Android única [A]:** todos os hosts usam a configuração mais exigente que algum concorrente pede — AGP 9.1.1+, Gradle 9.3.1+, Kotlin 2.3+, `compileSdk` 37+, core library desugaring e `MainActivity` estendendo `FlutterFragmentActivity` —, desde que o Galley e os demais compilem com ela. Motivo: AGP e R8 mudam o tamanho do APK e o código gerado; um host diferente por leitor seria uma variável a mais. Se algum host não compilar com ela, só esse host volta ao template padrão, e o relatório registra a diferença.
- **Mesma estrutura de app:** tela inicial com a cor de fundo do leitor e um botão "Abrir" numa posição fixa (faixa inferior da tela, fora da área de texto); a rota do leitor ocupa a tela inteira, sem barra de app, com a barra de status visível em todos; tema claro; `textScaler` do sistema (escala 1,0).
- **Entrada por intent:** `am start -n <pacote>/.MainActivity --es book <id> --es mode <paginated|scroll> --ez autoOpen <bool>`. Com `autoOpen` o leitor abre direto (abertura fria); sem ele, fica na tela inicial até o toque em "Abrir" (abertura quente). Fechar o leitor (voltar) descarta o controller do leitor e volta à tela inicial.
- **Livro em caminho igual:** `/sdcard/Android/data/<pacote>/files/books/<id>.epub`, empurrado por adb e conferido por `sha256sum` no aparelho antes de cada campanha. Cada leitor abre pelo **arquivo** (a API de arquivo de cada um, §7.3), nunca por asset nem por bytes em memória.
- **Posição inicial:** o começo do livro (sem posição salva). Hosts que persistem posição (`cosmos_epub`, com `isar`/`get_storage`) têm os dados apagados (`pm clear` antes da rodada de abertura fria, e o `bookId` fixo) para que toda abertura comece do mesmo lugar.
- Nada além do leitor: sem analytics, sem anúncios, sem pacotes extras; o código comum (leitura dos extras, tela inicial) é copiado igual em cada host, não um pacote compartilhado, para não somar dependências **[A]**.

### 7.3 Por concorrente

- **Galley:** `EpubBook.open(path)` + `GalleyController` + `GalleyReader`, preferências padrão, transição `slide`, modo paginado ou rolagem contínua conforme `mode`.
- **`flutter_epub_viewer`:** `EpubViewer(epubSource: EpubSource.fromFile(File(path)))`, fluxo paginado (padrão) ou rolado conforme `mode`; nenhum controle extra na tela. Depende da WebView do sistema (Android System WebView): a versão é registrada (`dumpsys webviewupdate`) e as atualizações automáticas da Play Store ficam desligadas durante a campanha.
- **`flutter_readium`:** `openPublication(path)` + `ReadiumReaderWidget`, `EPUBPreferences(scroll: false|true)`; requisitos de host da §7.2. Também usa a WebView do sistema.
- **`epub_view`:** `EpubController(document: EpubDocument.openFile(File(path)))` + `EpubView`; só rolagem contínua. Comparado em abertura, memória, CPU, APK e no cenário de rolagem; não entra nas viradas.
- **`cosmos_epub`:** `CosmosEpub.initialize()` + `openLocalBook(localPath: path, bookId: 'bench', ...)`; a inicialização (`isar_community`, `get_storage`) conta no tempo de abertura, porque é parte do custo de usar o pacote. A análise do pub.dev dele falha (0/20 plataformas) **[U]**: se o build release falhar, o log entra nos resultados e o pacote sai das tabelas com a linha "não compilou com Flutter 3.50.1 (motivo)".
- **Compilar "de fábrica" (emenda 2026-12-07):** nenhum patch no código do concorrente. Se um deles não compila com o Flutter 3.50.1, vale uma **restrição de dependência transitiva dentro da faixa que o próprio pacote declara** (`epub_view`: `html<0.15.7`; `cosmos_epub`: `isar_community 3.3.2`); o host fica marcado `outOfTheBox` no `campaign.json` e a restrição aparece em "diferenças de condição". Sem restrição possível, vale o resultado "não compilou".
- **Renderer da WebView (emenda 2026-12-07):** `flutter_epub_viewer` e `flutter_readium` têm `webviewRenderer: true` no `campaign.yaml`; a soma de memória (§10.6) exige o processo do renderer atribuído ao app; sem ele a execução é inválida com o motivo `'sem-renderer'`.

### 7.4 Igualdade das condições de leitura **[U]**

Mesmo livro, mesma tela, tema claro, fonte e tamanho e margens o mais próximos que cada pacote permitir:

- Cada leitor usa o CSS da editora e o seu tamanho de fonte "100%" (padrão). **Critério de igualdade [A]:** na primeira página de texto do livro pequeno, o número de caracteres visíveis por tela de cada leitor fica a ±15% do Galley; fora disso, ajusta-se o tamanho de fonte do concorrente pela API dele (quando há) até entrar na faixa, e o valor usado é registrado. Motivo: um leitor que mostra metade do texto por página trabalha menos por virada e vira o dobro de páginas por livro; a quantidade de texto por tela é o que o usuário compara, não o número do tamanho da fonte (cada pacote usa uma unidade).
- Família de fonte: a do livro, senão a serifada padrão de cada leitor; a família efetivamente usada é registrada (Galley e Flutter caem nas fontes do sistema; as WebViews também).
- O que não der para igualar (margens fixas, barra própria do leitor, animação de virada diferente, page-flip 3D do `cosmos_epub`) fica numa tabela "diferenças de condição" do relatório.

## 8. Livros **[U]**

Quatro livros, os mesmos bytes em todos os apps, tirados do corpus público já espelhado (`corpus/manifest.json`, release `corpus-v1`) **[A]**:

| id da campanha | origem | por quê |
|---|---|---|
| `small` | `pg-frankenstein` (Gutenberg #84, 294 KB) | livro pequeno típico do Gutenberg |
| `large` | `pg-war-and-peace` (Gutenberg #2600, 1,86 MB) | livro grande, centenas de capítulos |
| `ja` | `pg-rashomon` (Gutenberg #1982, 86 KB) | japonês horizontal (CJK) |
| `ar` | `es-regime-anticancer-arabic` (IDPF epub3-samples, 111 KB, CC-BY-SA-3.0) | árabe, RTL |

- **Edição de benchmark [A]:** um script determinístico (`books/prepare.dart`) tira do `spine` o item de capa (só imagem) e mais nada; os bytes de saída têm `sha256` registrado no `books/manifest.json`. Motivo: todos os leitores abrem no começo do livro, e uma capa só com imagem tornaria o "tempo até o texto" um tempo até a imagem. Os arquivos derivados não entram no git (mesma regra do corpus); o script e os hashes, sim.
- Antes de fechar a lista, conferir que o `ja` não declara `writing-mode` vertical (o Galley não faz texto vertical; um vertical compararia coisas diferentes) e que o `ar` tem `page-progression-direction="rtl"`. Se algum falhar na conferência, troca-se por outro do corpus com o mesmo papel, registrando o motivo.

## 9. Aparelho e controles

### 9.1 Preparação (uma vez por sessão de medição) **[U]/[A]**

- **Rede:** modo avião (Wi-Fi, dados e Bluetooth desligados); adb **por USB**. **[U]** O usuário troca para USB + Wi-Fi desligado + modo avião quando o agente pedir, e só nas sessões de medição; adb por Wi-Fi vale para compilar e sondar. Se o adb por Wi-Fi tiver de ser usado numa sessão de medição, isso é registrado na sessão (rádio ligado aquece e acorda a CPU).
- **Operação do aparelho [U] (2026-12-04):** o agente opera o A13 sozinho por adb durante as sessões: instala e desinstala os APKs dos hosts, `pm clear`, `am force-stop`/kill, `settings put` temporários (animações, tela sempre ligada), captura de tela (`screencap`/`screenrecord`) para ver o que está na tela e toques e deslizes (`input tap/swipe/keyevent`); o usuário diz que muita coisa se resolve sem ele. O `doctor` grava as configurações originais do usuário antes da sessão e as restaura depois, e a campanha termina com a desinstalação dos apps de teste.
- **Ajustes só da interface do One UI [U]:** RAM Plus desligada (com reinício), "Proteger bateria", modo avião e isentar os apps de teste da hibernação são tentados primeiro por adb e automação da interface (o agente navega pelos Ajustes com `input` + `screencap`). O que de fato exigir o usuário vira uma lista curta que o agente anuncia antes da sessão.
- **Carga [A]:** "Proteger bateria" do One UI ligado (limite de carga em 85%): no cabo, a bateria para em 85% e o aparelho deixa de carregar, o que dá bateria > 80% sem o calor da carga. O One UI não oferece pausa de carga por software sem root; `dumpsys battery unplug` só engana o gerenciador de energia, não corta a corrente, e por isso não é usado. Além disso, toda execução passa pelo portão de temperatura (§9.2). Se o nível cair abaixo de 80%, a sessão pausa até voltar.
- **Tela:** brilho automático desligado, brilho fixo (valor registrado), 60 Hz (o A13 não tem outro modo), tela sempre ligada no cabo (`svc power stayon usb`), tempo de tela longo, "Não perturbe" ligado, tema claro do sistema, tamanho de fonte e de tela padrão do sistema.
- **Animações do sistema [A]:** `window_animation_scale` e `transition_animation_scale` em 0 (tiram a animação de abrir activity, igual para todos e que só somaria ruído); `animator_duration_scale` fica em 1, porque o Flutter o lê como "desligar animações" e as viradas animadas são parte do que se mede.
- **Samsung:** economia de energia desligada, perfil de desempenho padrão, bateria adaptativa e "Otimização automática" desligadas, os hosts em "Apps que nunca hibernam" (§17); **RAM Plus desligada [A]** (memória virtual em armazenamento muda o PSS e a variação); atualizações automáticas da Play Store e da Galaxy Store desligadas.
- **Outros apps:** recentes limpos e `am kill-all` antes de cada rodada; sem apps em primeiro plano além do host medido.
- **[substituído pelo método de 2026-12-07]** ~~**`show_touches`** ligado nas execuções com vídeo (o círculo do toque é o marcador de início, §10.1) e desligado nas demais.~~ **`show_touches`** Não usado: o círculo não aparece para toques injetados no A13 (emenda de 2026-12-07). `show_touches` fica desligado; o instante do toque vem do Perfetto mínimo de `input` gravado com cada vídeo (§10.1).
- O driver grava um **instantâneo das condições** no começo de cada sessão: `getprop` (modelo, build fingerprint, versão de segurança), `settings list global|system|secure` filtrado, `dumpsys webviewupdate`, `dumpsys battery`, `dumpsys thermalservice`, temperaturas de `/sys/class/thermal/*`, memória livre (`/proc/meminfo`), lista de processos.

### 9.2 Por execução **[U]/[A]**

- **Portão de temperatura [A]:** no começo da campanha, o driver mede a temperatura de repouso (CPU e bateria, depois de 10 min com a tela ligada e nada rodando). Uma execução só começa com CPU ≤ repouso + 3 °C, bateria ≤ repouso + 2 °C e `Thermal Status: 0` no `thermalservice`; senão espera (consultando a cada 15 s) até 10 min, e passa da espera vira sessão pausada. Os valores no início e no fim de cada execução vão para os dados. Motivo: o Exynos 850 limita a frequência cedo (§17), e um portão relativo ao repouso funciona com qualquer temperatura ambiente.
- **Repouso mínimo** de 30 s entre execuções, mesmo com o portão aberto.
- **Repetições [U]:** 10 execuções válidas por célula (leitor × livro × cenário). Execução inválida (crash, portão violado no meio, página final errada, quadro de referência não encontrado) é refeita e contada no relatório.
- **Ordem alternada [U]:** cada rodada roda todos os leitores uma vez; a ordem das rodadas segue um quadrado latino equilibrado (desenho de Williams) **[A]**, para que nenhum leitor pegue sempre o aparelho mais frio ou o mesmo vizinho. Com *k* leitores par, um ciclo de *k* ordens em que cada leitor ocupa cada posição uma vez e precede cada outro leitor uma vez; com *k* ímpar, um ciclo de 2*k* ordens (as *k* do quadrado e as *k* espelhadas), em que isso vale duas vezes. O ciclo se repete pelas rodadas. *(Revisado em 2026-12-04, na revisão do plano: a regra anterior, "gira a cada rodada e se inverte nas rodadas pares", deixava a ordem fixa com 2 leitores e cada leitor em só duas posições com 4, contra a anti-meta da §4.)*
- O driver retoma de onde parou (acrescenta aos arquivos brutos) e a campanha pode ocupar vários dias **[A]**; cada sessão tem o seu instantâneo de condições. Estimativa: ~10 a 14 horas de aparelho, quase tudo repouso de temperatura.

## 10. Métricas e método

### 10.1 Marcadores e injeção de gestos

- **Gestos [A]:** todos por `adb shell input` (`tap`, `swipe x1 y1 x2 y2 ms`), disparados por um script de shell **empurrado para o aparelho** (`/data/local/tmp/bench/*.sh`), não um adb por gesto: o intervalo entre gestos fica regular e o atraso do adb sai da conta. O atraso de inicialização do comando `input` (~100–300 ms) não entra em nenhuma medida, porque o início de cada medida é o evento visto na tela ou no trace, não o momento do comando.
- **Virada:** swipe horizontal de 720 px em 150 ms numa linha fixa no meio da altura da área de texto, no sentido que **avança** naquele livro e leitor (para a esquerda em LTR; no `ar`, o sentido que o leitor usa para avançar em RTL, conferido na calibração). Swipe em vez de toque na borda **[A]**: todos os leitores paginados aceitam swipe; nem todos têm zonas de toque.
- **Rolagem:** swipe vertical de 1.200 px em 200 ms (para cima), mesma posição em todos.
- **Cadência:** um gesto a cada 1,5 s (tempo para qualquer animação assentar), 30 gestos por sequência.
- **[substituído pelo método de 2026-12-07]** ~~**Marcador no vídeo:** com `show_touches`, o círculo do toque aparece no primeiro quadro em que o sistema entrega o `ACTION_DOWN`; esse quadro é o início das medidas por vídeo. A faixa do gesto (±80 px em volta da linha do swipe) e as barras de status e de navegação ficam fora da região analisada (ROI).~~ **Marcador no vídeo:** O instante de cada toque injetado vem do **Perfetto mínimo de `input`** (§Emendas): `down`/`up` = `interceptMotionBeforeQueueing` (ou `iq` do InputDispatcher) em BOOTTIME. O tempo de cada quadro do vídeo vem da trilha Winscope do MP4 (BOOTTIME por quadro); `tempo_no_vídeo(t) = (t − ts[0]) / 1e6` ms. Sem toque de sincronia. Falta de trilha Winscope → execução inválida `'sem-winscope'`; toque não achado no trace → gesto perdido (§10.3). A faixa do gesto (±80 px em volta da linha do swipe) e as barras de status e de navegação ficam fora da região analisada (ROI).
- **Marcador no trace:** o script grava `B|…|gesture-<n>` e `E|…` no `trace_marker` antes e depois de cada gesto; se o SELinux do One UI negar a escrita para o usuário `shell`, as janelas saem do horário do script convertido pelo `clock_snapshot` do trace. Em qualquer caso o início exato do gesto é o evento de entrada (`deliverInputEvent` do processo do app, categoria `input` do atrace) dentro da janela.

### 10.2 Tempo até o texto visível (abertura)

Medido por **vídeo** (`screenrecord`), que vê o que chega à tela em qualquer arquitetura:

- **Captura [A]:** `screenrecord --size 540x1204 --bit-rate 8000000` no aparelho, só nas execuções de abertura (sem o Perfetto completo ao mesmo tempo, para não somar carga; o Perfetto mínimo de `input`, §10.1, acompanha o vídeo). Meia resolução basta para detectar texto e alivia o codificador; o `screenrecord` só emite quadro quando a tela muda, com o tempo de apresentação de cada um (granularidade de 16,7 ms a 60 Hz).
- **Extração:** `ffmpeg` no PC corta a ROI (área de texto), converte para cinza e entrega quadros brutos com os tempos (`-fps_mode passthrough`) ao analisador.
- **Início:**
  - **Abertura fria** (processo novo: `am force-stop`, depois `am start ... --ez autoOpen true`): o primeiro quadro em que a tela (fora das barras) difere do quadro estático anterior, ou seja, a janela inicial do app. O tempo entre o `am start` e esse quadro é do sistema e fica de fora, igual para todos **[A]**; o `am start -W` (`TotalTime`) vai para os dados como referência.
  - **[substituído pelo método de 2026-12-07]** ~~**Abertura quente** (processo vivo, leitor já aberto e fechado uma vez no mesmo processo, mesmo livro): toque em "Abrir"; o início é o quadro em que o círculo do `show_touches` aparece.~~ **Abertura quente** (processo vivo, leitor já aberto e fechado uma vez no mesmo processo, mesmo livro): toque em "Abrir"; o início é o instante `down` desse toque, tirado do Perfetto mínimo de `input` e convertido ao tempo do vídeo pela trilha Winscope.
  - O cache de páginas do sistema **não** é limpo (sem root): "fria" quer dizer processo e motor novos, com o arquivo do livro e o APK possivelmente em cache, igual para todos. O relatório diz isso.
- **Fim — duas medidas [A]:**
  - **`text-stable` (principal):** o primeiro quadro cuja máscara de tinta na ROI (pixels com luminância abaixo de um limiar, depois de binarizar) tem IoU ≥ 0,90 com a máscara do **quadro final estável** — o último quadro da execução, depois de 3 s sem mudança na ROI. Comparar com o quadro final, e não procurar "qualquer tinta", faz com que spinner, placeholder, texto provisório e reflow não contem como página pronta.
  - **`first-ink` (secundária):** o primeiro quadro com tinta na ROI acima de 0,5% dos pixels. Mostra quem pinta algo cedo e depois refaz.
  - O resultado é o tempo entre o quadro de início e o de fim; o tempo de quadro do vídeo dá incerteza de ±1 quadro (±16,7 ms), dita no relatório.
- **Conferência da página:** o quadro final estável de cada execução é comparado (IoU) com o quadro de referência daquele leitor e livro, capturado na calibração; abaixo de 0,85 a execução é inválida (abriu em outro lugar, mostrou erro).
- **Calibração do medidor [A]:** o host `baseline` tem um modo de "atraso conhecido": o toque em "Abrir" mostra um texto fixo depois de exatamente 500 ms (marcado no relógio do app). Dez execuções devem dar 500 ms + uma constante com espalhamento ≤ 1 quadro; senão o pipeline de vídeo está errado. Além disso, 3 execuções por leitor são conferidas à mão quadro a quadro (o detector deve concordar a ±1 quadro).
- **Memória após abrir** sai da mesma execução (§10.6), 5 s depois do quadro final estável.

### 10.3 Latência de virada e de rolagem (vídeo)

Execuções próprias, com `screenrecord` e o Perfetto mínimo de `input` (§10.1; antes, com `show_touches`), depois de abrir o livro e esperar a página estável, a partir do começo do primeiro capítulo de texto:

- **[substituído pelo método de 2026-12-07]** ~~**`turn-response`:** do quadro do círculo do toque (`ACTION_DOWN`) ao primeiro quadro em que a ROI muda fora da faixa do gesto. É a resposta ao dedo.~~ **`turn-response`:** do instante `down` do toque injetado (Perfetto `input`, BOOTTIME) ao primeiro quadro, também em BOOTTIME pela trilha Winscope, em que a ROI muda fora da faixa do gesto. É a resposta ao dedo, medida igual para todos os leitores.
- **[substituído pelo método de 2026-12-07]** ~~**`turn-settle`:** do primeiro quadro em que o círculo some (fim do gesto, `ACTION_UP`) ao último quadro que muda a ROI antes de 300 ms parados. Depende da duração da animação que cada pacote escolheu (page-flip 3D é mais longo que slide), e por isso é **secundária** e vem com a duração da animação de cada leitor ao lado; não sustenta afirmação de "mais rápido" sozinha **[A]**.~~ **`turn-settle`:** do instante `up` do toque (Perfetto `input`) ao último quadro que muda a ROI antes de 300 ms parados. Depende da duração da animação que cada pacote escolheu (page-flip 3D é mais longo que slide), e por isso é **secundária** e vem com a duração da animação de cada leitor ao lado; não sustenta afirmação de "mais rápido" sozinha **[A]**. **Censurada à direita** (emenda 2026-12-07): se o assentamento não fecha antes do gesto seguinte ou do fim da gravação, o valor entra como censurado (≥ o medido) em vez de invalidar a execução.
- **Conferência:** depois das 30 viradas, a página final é comparada com a referência "página 31" daquele leitor (calibração); divergência invalida a execução (virada perdida ou dupla).
- **Gestos perdidos ou contaminados (emenda 2026-12-07):** gesto cujo toque não aparece no trace de `input`, virada perdida ou dupla, ou outro evento na janela é marcado **por gesto** e excluído das medianas da execução; a execução só é inválida se a fração de gestos perdidos ou contaminados passar de `maxLostGestureFraction` = 0,1 (congelado com os limiares).
- Rolagem: as mesmas duas medidas, com o swipe vertical.

### 10.4 Quadros perdidos (Perfetto, igual para todas as arquiteturas)

Execuções próprias com Perfetto (`perfetto` do sistema, configuração em `perfetto/reading.pbtxt`): `android.surfaceflinger.frametimeline`, `linux.ftrace` (`sched_switch`, `sched_wakeup`, `cpu_frequency`, `cpu_idle`, `print` para os marcadores), atrace `gfx`, `view`, `input`, `webview`, `am`, e `linux.process_stats`.

Por que não o jank que cada pacote informa: o Flutter conta no `FrameTiming`, a WebView no compositor dela, o Readium na WebView dentro de uma `View` nativa — são relógios e definições diferentes. O que todas têm em comum é o **SurfaceFlinger**: cada quadro que chega à tela é um buffer apresentado numa camada. A métrica usa só isso **[U]/[A]**:

- **Camadas do leitor:** as camadas do FrameTimeline (`actual_frame_timeline_slice`, `layer_name`) cujo nome contém o pacote ou a activity do host — inclui a `SurfaceView` do Flutter, a janela da activity (onde a WebView desenha pelo HWUI) e camadas de platform view. Seleção por **nome**, não por pid, porque parte do desenho da WebView pode vir de outro processo.
- **Camada de conteúdo:** em cada janela de gesto, a camada do leitor com mais apresentações é a que anima; o relatório diz qual foi, por leitor. As outras ficam nos dados por camada.
- **[substituído por decisão de 2026-12-07]** ~~**Janela de animação:** da primeira apresentação da camada de conteúdo depois do evento de entrada até a última antes de 200 ms sem apresentação.~~ **Janela de animação:** do instante `down` do toque (Perfetto `input`) até o **fim do assentamento medido pelo vídeo** (§10.3); paradas de apresentação dentro da janela contam como quadros perdidos (emenda 2026-12-07; a janela antiga fechava no primeiro intervalo ≥ 200 ms e escondia a parada que se queria contar).
- **Quadro perdido:** dentro da janela, cada intervalo entre apresentações consecutivas maior que 1,5 × período de vsync (16,67 ms) conta `round(intervalo / 16,67) − 1` quadros perdidos.
- **Medidas por sequência:** quadros perdidos por gesto (mediana e soma), fração de gestos com pelo menos um quadro perdido, p50/p90/p99/máximo do intervalo entre apresentações e o `jank_type` do FrameTimeline quando existe (apps com `Choreographer`/HWUI o têm; a `SurfaceView` do Flutter pode não ter, e por isso ele é só secundário).
- **Conferência cruzada [A]:** nas execuções de vídeo da §10.3, lacunas no tempo de apresentação dos quadros do vídeo durante uma animação também são quadros perdidos vistos pelo usuário. Se a contagem por vídeo e por Perfetto divergir em mais de 1 quadro por gesto na mediana para algum leitor, o relatório aponta e o número de Perfetto continua o principal (o `screenrecord` pode perder quadros sozinho sob carga).
- SQL das consultas em `perfetto/*.sql`, rodadas pelo `trace_processor_shell` (versão fixada, com `sha256`, baixada pelo driver).

### 10.5 Cenários de rolagem

Para os leitores que oferecem rolagem contínua (Galley em `scroll`, `epub_view`, `flutter_epub_viewer` e `flutter_readium` com fluxo rolado) **[A]**: 30 swipes verticais no livro `large`, mesmas medidas das §10.3 e §10.4. O `epub_view` só entra aqui e nas medidas de abertura, memória, CPU e APK **[U]**. A física de rolagem (distância do fling) difere entre WebView e Flutter; o relatório traz a distância rolada por swipe (medida no vídeo, pelo deslocamento do conteúdo) para que a comparação seja lida com isso.

### 10.6 Memória (PSS)

- `dumpsys meminfo <pacote>` **depois de abrir** (5 s após a página estável) e **depois das 30 viradas** (5 s após a última), sem forçar coleta de lixo nem `trim-memory`.
- **Soma por app [A]:** o PSS do processo do app **mais** o dos processos isolados que trabalham para ele — o renderer da WebView (`com.google.android.webview:sandboxed_process*`, ligado ao app pelo `dumpsys activity processes`/bindings) e qualquer serviço do pacote em outro processo. Sem isso, os leitores de WebView pareceriam mais leves do que são.
- **Atribuição do renderer (emenda 2026-12-07):** em `flutter_epub_viewer` e `flutter_readium` (`webviewRenderer`), o processo do renderer da WebView precisa estar atribuído ao app; se não for achado, a execução é inválida com `'sem-renderer'` (nunca se mede só o processo do app).
- **[substituído por decisão de 2026-12-07]** ~~**Valor principal:** `TOTAL PSS` + `TOTAL SWAP PSS` (o A13 usa zRAM; memória trocada continua sendo do app); `Graphics`/`GL mtrack` e `Native Heap` vão para os dados à parte.~~ **Valor principal:** `TOTAL PSS` apenas: o `TOTAL PSS` do Android já inclui o Swap PSS (somar os dois contaria a memória trocada duas vezes); `TOTAL SWAP PSS`, `Graphics`/`GL mtrack` e `Native Heap` vão para os dados à parte. (Emenda 2026-12-07; o A13 usa zRAM e a RAM Plus fica desligada.)
- Referência: o mesmo valor do host `baseline` (Flutter sem leitor) e o "acrescentado pelo leitor" (app − baseline) **[A]**.

### 10.7 CPU

- Nas execuções de Perfetto (§10.4): tempo de CPU somado de todas as threads dos processos do app (os mesmos da §10.6), pelas fatias de `sched`, por sequência de 30 gestos e por gesto; também a fração em cada faixa de frequência (o Exynos 850 tem 8 núcleos iguais, então não há separação big/LITTLE).
- Na abertura: CPU do `am start` até o quadro estável, pelos mesmos processos, numa execução de Perfetto à parte com a mesma abertura (o vídeo e o Perfetto não rodam juntos).
- Conferência: `utime + stime` de `/proc/<pid>/stat` antes e depois, lido pelo adb.

### 10.8 Tamanho do APK

- APK release android-arm (`app-armeabi-v7a-release.apk`; emenda 2026-12-07) de cada host: bytes do arquivo, bytes de `lib/armeabi-v7a/` (motor + `libapp.so` + nativos do pacote), `classes*.dex`, assets, e o tamanho de download estimado pelo `apkanalyzer`.
- Delta de cada leitor sobre o `baseline`, como no job `size`.
- Os leitores de WebView usam a WebView do sistema (já instalada): o relatório diz isso ao lado do número, para não comparar o APK sem o custo de memória da WebView.

### 10.9 Plano de execução

| Cenário | Livros | Leitores | Medidas | Instrumento |
|---|---|---|---|---|
| A. Abertura fria + quente | `small`, `large`, `ja`, `ar` | todos | `text-stable`, `first-ink`, `am start -W`, PSS após abrir | vídeo + `dumpsys` |
| B. Abertura com Perfetto | `small`, `large` | todos | CPU da abertura | Perfetto |
| C. Viradas, vídeo | `large`, `ja`, `ar` | paginados | `turn-response`, `turn-settle`, quadros perdidos por vídeo | vídeo |
| D. Viradas, Perfetto | `large`, `ja`, `ar` | paginados | quadros perdidos, intervalos, CPU, PSS após viradas | Perfetto + `dumpsys` |
| E. Rolagem, vídeo e Perfetto | `large` | com rolagem (§10.5) | as mesmas de C e D | vídeo / Perfetto |
| F. APK | — | todos + `baseline` | §10.8 | `apkanalyzer` |

Uma execução de A abre frio, mede, volta à tela inicial, abre quente e mede de novo (duas medidas por execução).

### 10.10 Capturas por escrita

Na calibração, uma captura (`screencap`) da primeira página de texto de cada livro em cada leitor, reduzida (JPEG, 540 px de largura), vai para o repositório: registro de como cada um renderiza japonês e árabe e base visual da afirmação "renderiza muitas escritas" (§15). Defeitos visíveis (forma árabe quebrada, tofu, ordem errada) são anotados no relatório como observação, sem pontuação.

## 11. Estatística e "margem clara" **[A]**

- **Por célula:** mediana das 10 execuções e o intervalo de ordem (2º e 9º valores ordenados, que cobre a mediana com ~98% de confiança sem supor distribuição), mais mínimo e máximo.
- **Comparação:** a razão das medianas (concorrente ÷ Galley, nas métricas em que menor é melhor) com IC de 95% por bootstrap percentil (10.000 reamostragens de cada lado, semente fixa registrada), como o modo `ab` já faz com razões de medianas.
- **Margem clara** em favor de um leitor, numa métrica e célula, exige as duas coisas:
  1. o IC de 95% da razão inteiro além de 10% (≥ 1,10 ou ≤ 0,91); e
  2. os intervalos de ordem das duas medianas sem sobreposição.
  Abaixo disso, o relatório diz "sem diferença clara". Os 10% são a folga para o que o controle não tira (temperatura, ordem, cache do sistema) e são da mesma ordem do limite que o projeto já usa para regressão de tempo de parede.
- **Quadros perdidos (emenda 2026-12-07 [U]):** comparados pela **diferença**, não pela razão (com medianas perto de zero a razão degenera). Para cada execução, a taxa de quadros perdidos (perdidos sobre esperados na janela do §10.4); a comparação é a diferença das medianas das taxas (concorrente − Galley, em **pontos percentuais**) com IC de 95% por bootstrap da diferença, mesma semente. Margem clara a favor de um leitor: o IC inteiro além de `droppedMarginPp` = **1,0 pp** e os intervalos de ordem sem sobreposição. Sem fator "N×": a frase diz a diferença em pontos percentuais. Só entre leitores com janela de animação comparável (§10.4).
- **Fatores ("N× mais rápido"):** só com margem clara, e o número anunciado é o **limite inferior** do IC da razão, arredondado para baixo com uma casa ("pelo menos 2,3×"). "Várias vezes" só se esse limite for ≥ 2.
- **Generalização:** uma afirmação sobre "abrir livros" exige margem clara em `small` e `large`; senão a frase cita o livro. Uma afirmação contra "os leitores existentes" exige margem clara contra **cada** concorrente medido naquela métrica; senão cita os nomes.
- **Reprodutibilidade [A]:** num segundo dia, repetir uma célula (abertura fria do `large`, Galley e o concorrente mais rápido, 10 execuções); a mediana de cada um deve cair dentro do intervalo de ordem do primeiro dia. Se não cair, o relatório registra e a margem exigida para anunciar passa a ser a do pior dos dois dias.

## 12. Layout no repositório

O diretório `benchmark/competitors/` já tem o `epubx_runner` (comparação de parsers do SP2). O comparativo de leitores entra ao lado **[A]**:

```
benchmark/competitors/
  epubx_runner/                 (existente)
  readers/
    README.md                   como montar, rodar e refazer; condições exigidas
    campaign.yaml               leitores, livros, cenários, repetições, limiares
    books/
      manifest.json             id → origem no corpus, sha256 de origem e da edição de benchmark
      prepare.dart              tira a capa do spine (determinístico)
    hosts/
      baseline/                 Flutter sem leitor (+ modo "atraso conhecido")
      galley/                   path: ../../../.. (o pacote do repo)
      flutter_epub_viewer/
      flutter_readium/
      epub_view/
      cosmos_epub/
    device/                     scripts de shell empurrados ao aparelho (gestos, marcadores)
    perfetto/                   reading.pbtxt, open.pbtxt, *.sql
    driver/                     pacote Dart (CLI): prepara aparelho, instala, roda, coleta, analisa, gera relatório
    results/
      2026-12-xx-a13/           uma pasta por campanha (§13)
```

- **Driver em Dart [A]** (`dart run driver/bin/bench_readers.dart <comando>`), como o resto do `benchmark/`: comandos `doctor` (confere aparelho, condições, ferramentas), `build`, `install`, `calibrate`, `run --scenario ... [--resume]`, `analyze`, `report`, `video`; o `doctor` grava e restaura as configurações originais do usuário (§9.1) e a campanha termina desinstalando os apps de teste. Ferramentas externas: `adb`, `ffmpeg`, `apkanalyzer` (SDK) e `trace_processor_shell` (versão e `sha256` fixados).
- O commit do Galley medido ganha a tag `bench-competitors-<data>`; o host do Galley depende do pacote por `path`, e o relatório traz o sha.
- Cada host tem `pubspec.lock` commitado e a sua análise (`flutter analyze`), fora da raiz como os satélites do `size`.

## 13. Formato dos dados e relatório

Por campanha, em `results/<data>-a13/`:

- **`campaign.json`:** aparelho (modelo, fingerprint, kernel, nível de patch, WebView, RAM Plus), toolchain (Flutter, Dart, AGP, Gradle, Kotlin, `compileSdk`, `targetPlatform`), hosts `outOfTheBox` com a restrição transitiva usada, versões de cada leitor e do kotlin-toolkit, commit e tag do Galley, `sha256` dos livros e dos APKs, limiares (IoU, tinta, temperatura de repouso e portão), semente do bootstrap, sessões (início, fim, instantâneo de condições, USB ou Wi-Fi), diferenças de condição (§7.4) e falhas de build com o log.
- **`runs.csv`:** uma linha por medida — `session`, `round`, `order_pos`, `reader`, `reader_version`, `book`, `scenario`, `metric`, `value`, `unit`, `run_id`, `valid`, `invalid_reason`, `cpu_temp_start`, `cpu_temp_end`, `batt_temp_start`, `batt_level`, `charging`, `timestamp`.
- **`runs/<run_id>.json`:** o detalhe de cada execução (quadros e tempos de cada gesto, PSS por processo, intervalos por camada, linhas do `dumpsys` relevantes).
- **`frames/<run_id>.csv`:** a saída do analisador de vídeo (tempo de apresentação, tinta, IoU com o final), para auditar o detector sem o vídeo.
- **`screens/`:** capturas da §10.10 e os quadros de referência da calibração (JPEG reduzidos).
- **`report.md`:** gerado pelo `report`. Cabeçalho com aparelho, toolchain, versões, condições e o aviso "um aparelho, estes livros". Uma tabela por métrica e livro: leitor, mediana [intervalo], razão contra o Galley [IC 95%], veredito (Galley melhor com margem clara / sem diferença clara / Galley pior com margem clara). Depois: diferenças de condição, falhas de build, execuções inválidas por motivo, camada de conteúdo por leitor, a conferência vídeo × Perfetto, a reprodutibilidade do segundo dia e a lista de afirmações permitidas (§15).
- **Não entram no git [A]:** os vídeos das execuções e os traces Perfetto (dezenas de MB cada). Vão compactados como asset de uma release `bench-competitors-<data>` do GitHub, como o espelho do corpus, com os `sha256` no `campaign.json`. Tudo o que o relatório usa sai dos arquivos commitados.

## 14. Vídeo para a landing **[U]**

1. **Quem:** o Galley e o concorrente **mais rápido** — o de melhor mediana em `text-stable` da abertura fria do `large` entre os que paginam, porque o vídeo mostra abrir e virar **[A]**.
2. **O quê:** abertura fria do `large` e 10 viradas, o mesmo script de gestos nos dois, sem círculo do toque (o `show_touches` não aparece para toques injetados no A13, emenda de 2026-12-07; o espectador vê a tela reagir, e o alinhamento usa o `down` do Perfetto `input`).
3. **Captura:** `screenrecord` em resolução cheia (1080 × 2408; se o codificador do Exynos 850 recusar, 720 × 1600, registrado), 20 Mbit/s, numa sessão à parte das medições, com as mesmas condições da §9.
4. **Qual execução [A]:** grava-se 5 execuções de cada leitor e usa-se, de cada um, a de `text-stable` **mais próxima da mediana da campanha**, nunca a melhor do Galley nem a pior do concorrente.
5. **Montagem (`driver video`, com `ffmpeg`):** os dois lado a lado (`hstack`), alinhados no quadro do toque de abertura; velocidade real (sem acelerar nem cortar o meio); rótulo com o nome e a versão de cada pacote; legenda fixa "Samsung Galaxy A13, build release, mesmo livro e mesmos gestos; execução mediana de 10"; e, no fim, o número da campanha com o intervalo.
6. **Saída:** MP4 (H.264) e WebM (VP9), 720 px de altura total, alvo de até ~5 MB, mais um pôster (quadro PNG). Os arquivos vão para a release da campanha (§13); a landing os usa de lá ou os copia, com o link para o `report.md`.
7. Se o Galley não for mais rápido com margem clara nessa medida, o vídeo **não é publicado** como argumento de velocidade; pode ser substituído por outro cenário em que haja margem clara, dito na legenda, ou por nenhum.

## 15. Como o resultado alimenta a landing, PENDENCIAS e a 1.0

- **Lista de afirmações permitidas** (seção do `report.md` e `claims.json`): cada item tem a frase em português e em inglês, a métrica, as células que a sustentam, a razão e o IC, e as condições. A landing **só** usa frases dessa lista, cada uma com a nota "medido num Samsung Galaxy A13, <data>; metodologia e dados: <link>". A frase segura de escritas da landing continua a do levantamento ("latino, CJK horizontal com ruby, árabe e hebraico (RTL/bidi), hifenização em 5 idiomas") e pode citar as capturas da §10.10; cirílico e grego seguem fora até ter teste.
- **"Leve"** só com margem clara em PSS **e** em APK; se o APK do Galley for maior que o de algum concorrente (os de WebView usam a WebView do sistema), a frase diz exatamente em que eixo é mais leve.
- **PENDENCIAS:** uma seção "Comparativo contra concorrentes (A13, <data>)" com um item por métrica e célula em que o Galley perde ou não tem margem clara: o número, o concorrente, a hipótese de causa e o próximo passo. Itens existentes que a campanha toca são atualizados com referência: "Aparelho físico" (Android coberto em parte; iOS segue pendente), "Abertura de livros pequenos", "Estouros de fatia do agendador" (se os quadros perdidos aparecerem nas viradas), "Tamanho do APK".
- **`benchmark/README.md`:** a primeira linha da tabela "Aparelho físico" (data, A13, commit, abertura, quadros perdidos, PSS) com link para o relatório, e uma seção curta apontando para `benchmark/competitors/readers/`.
- **1.0:** este harness é a base do passo 4 do plano de publicação (comparação de render contra concorrentes em aparelho). A decisão de como ele vira o "gate contra concorrentes" da 1.0 (campanha manual por release, quais métricas e com que margem) fica para aquele passo e vai como item de PENDENCIAS.
- A campanha não muda o código do Galley. Melhorias motivadas por ela são projetos à parte, medidos numa campanha nova com o mesmo harness; a antiga fica no repositório.

## 16. Critérios de aceitação

1. Hosts de todos os leitores da §7.1 e o `baseline` em `benchmark/competitors/readers/hosts/`, com `pubspec.lock`, compilando em release no Flutter 3.50.1 — ou a falha registrada com log e motivo (o `cosmos_epub` pode sair assim).
2. `driver doctor` passando no A13 com as condições da §9.1; instantâneo de condições em cada sessão.
3. Calibração: o modo "atraso conhecido" do `baseline` dentro de ±1 quadro; conferência de 3 execuções por leitor a ±1 quadro, feita pelo agente nos quadros de `screencap`/`screenrecord` **[U]**; quadros de referência capturados; critério de caracteres por tela (§7.4) cumprido ou a diferença registrada.
4. 10 execuções válidas por célula do plano da §10.9, com a ordem alternada; execuções inválidas contadas por motivo.
5. `report.md`, `campaign.json`, `runs.csv`, `runs/`, `frames/` e `screens/` commitados; vídeos e traces na release, com `sha256`.
6. Conferência vídeo × Perfetto dos quadros perdidos e a repetição do segundo dia no relatório.
7. Lista de afirmações permitidas (com as regras da §11) e o vídeo da §14 produzidos, ou a decisão de não publicar o vídeo registrada.
8. PENDENCIAS e `benchmark/README.md` atualizados (§15).
9. Um terceiro consegue refazer uma célula seguindo só o `README.md` do harness (conferido pelo usuário numa célula, com o aparelho dele).
10. Nada no pacote `galley` (`lib/`, `pubspec.yaml` da raiz) muda; o PR traz só `benchmark/competitors/readers/`, `docs/` e o `README.md` do benchmark.

## 17. Riscos

- **`flutter_readium` × toolchain:** exige AGP 9.1.1+, Gradle 9.3.1+, Kotlin 2.3+, `compileSdk` 37+ e `FlutterFragmentActivity`. O plugin Gradle do Flutter 3.50.1 pode não aceitar AGP 9 (API do AGP mudou na 9). Mitigação: tentar primeiro com a configuração única (§7.2); se o Flutter 3.50.1 não montar, registrar e tentar o mesmo host com a configuração mínima que funcione; se nada montar, ele sai como "não compilou com Flutter 3.50.1". Nunca usar outro Flutter só para ele (§17, toolchain).
- **`cosmos_epub`:** a análise do pub.dev falha (`isar_community`, código gerado `book_progress_model.g.dart`). Build falho é resultado registrado **[U]**; nada de patch.
- **`cosmos_epub` e `epub_view` (emenda 2026-12-07):** se não compilam de fábrica, vale a restrição transitiva dentro da faixa declarada (`isar_community 3.3.2` / `html<0.15.7`), registrada como `outOfTheBox`; patch no código continua proibido.
- **Crash do AOT do Dart 3.14.0** (dart-lang/sdk#64917, `linearscan.cc`, corrigido no 3.14.1; notas em `/home/eduardo8006/Documentos/projetos/flutter-contrib/DART-aot-linearscan-crash.md`, fora do repositório): o build release passa pelo `gen_snapshot`, e qualquer pacote (concorrente ou o próprio Galley) com o padrão do crash quebra o build. O Galley já contorna o caso conhecido no `bench_runner` (`benchmark/bin/bench_runner.dart`, `docs/PENDENCIAS.md`), não no pacote; o `example/` e o app do `size` precisam compilar em release no 3.50.1 antes de começar. **Regra [A]:** todos os hosts usam o mesmo Flutter. Se o gatilho conhecido estiver em código nosso (Galley, hosts, harness), contorna-se a forma do código, como no `bench_runner`. Só se o gatilho estiver dentro do código de um concorrente a campanha inteira volta para o Flutter 3.47.5 do CI, e o concorrente que não compilar ali é registrado como falha de build. A escolha e o motivo vão para o `campaign.json`. Misturar toolchains numa campanha é proibido.
- **Limitação térmica do Exynos 850:** limita a frequência cedo, sobretudo com a tela ligada e o codificador de vídeo rodando. Mitigação: portão de temperatura relativo ao repouso (§9.2), vídeo e Perfetto em execuções separadas, ordem alternada, frequências da CPU registradas no trace (uma execução com frequência máxima abaixo da normal é marcada).
- **Restrições de segundo plano da Samsung** ("Apps em suspensão", otimização automática, matar processo em cache): podem matar o processo entre a abertura fria e a quente, ou o processo do renderer da WebView. Mitigação: hosts em "nunca hibernam", otimização automática desligada, a abertura quente na mesma execução da fria, e o driver confere o pid antes e depois (pid mudou → execução inválida).
- **Atualização da WebView do sistema** no meio da campanha mudaria dois concorrentes. Mitigação: atualização automática desligada, modo avião, versão conferida em cada sessão; se mudar, as células afetadas são refeitas.
- **[substituído por decisão de 2026-12-07]** ~~**Swap e memória:** com ~3,8 GB e zRAM, o PSS pode cair por troca; por isso PSS + Swap PSS, RAM Plus desligada e memória livre no instantâneo.~~ **Swap e memória:** com ~3,8 GB e zRAM, o PSS pode cair por troca; por isso o valor principal é o `TOTAL PSS` do Android, que já inclui o Swap PSS (emenda 2026-12-07), com RAM Plus desligada e memória livre no instantâneo.
- **`screenrecord`:** pode perder quadros sob carga ou não aceitar a resolução cheia no Exynos 850; a medida principal de quadros perdidos é a de Perfetto, e o vídeo da landing cai para 720 × 1600 se preciso. Limite de 180 s por gravação (as sequências cabem).
- **`trace_marker` negado ao `shell`** pelo SELinux do One UI: plano B pelo `clock_snapshot` (§10.1).
- **Toque e relógio (emenda 2026-12-07):** o círculo do `show_touches` não aparece para toques injetados; a trilha Winscope pode faltar num `screenrecord` que não fecha limpo (sem vídeo, de qualquer forma) e o `interceptMotionBeforeQueueing` pode não ser emitido em outro build do Android. Mitigação: validação na calibração (Task 18) e execução inválida com motivo (`'sem-winscope'`, gesto perdido).
- **Camadas e FrameTimeline:** a `SurfaceView` do Flutter e as platform views podem não ter `jank_type`; por isso a métrica principal é o intervalo entre apresentações por camada, que não depende dele.
- **Igualdade impossível** (margens fixas, animações diferentes): registrada na tabela de diferenças; não invalida a comparação, mas limita as frases (§11).
- **O Galley perder:** resultado previsto e aceito **[U]**; o risco real seria escondê-lo, e as regras das §11 e §15 existem para impedir isso.

## 18. O que fica para quem implementa

- Coordenadas exatas da ROI, da faixa do gesto e do botão "Abrir"; limiares de tinta e de luminância (a partir da calibração, com os valores no `campaign.json`).
- Configuração Perfetto detalhada (tamanho do buffer, categorias exatas) e as consultas SQL, mantidas as definições da §10.4.
- A forma de ligar o renderer da WebView ao app na soma do PSS (bindings, `ps` com uid isolado), mantida a regra de somar.
- Os ajustes de fonte por concorrente para cumprir o critério da §7.4.
- Estrutura interna do driver (comandos, módulos) e do analisador de vídeo, mantidos os comandos da §12 e o formato da §13.
- Ordem das tarefas do plano (o `baseline` e a calibração vêm antes dos concorrentes; o `flutter_readium` cedo, por ser o de maior risco de build).
- Se a campanha cabe no 3.50.1 ou cai na regra de toolchain da §17 (primeiro contornar no nosso código; recuar para o 3.47.5 só se o gatilho estiver num concorrente).

## 19. Chamadas do autor (para revisão)

**Chamadas [A]:**
1. Host `baseline` (Flutter sem leitor) para delta de APK, memória de base e calibração com "atraso conhecido" (§7.1, §10.2).
2. Configuração Android única para todos os hosts, a mais exigente (AGP 9.1.1+, Gradle 9.3.1+, `compileSdk` 37+, `FlutterFragmentActivity`), com volta ao template só para quem não compilar (§7.2); código comum copiado em cada host, sem pacote compartilhado.
3. Igualdade de leitura por caracteres visíveis por tela a ±15% do Galley, ajustando o tamanho de fonte do concorrente quando a API permite (§7.4).
4. Livros do corpus (`pg-frankenstein`, `pg-war-and-peace`, `pg-rashomon`, `es-regime-anticancer-arabic`), com a capa tirada do spine numa edição de benchmark determinística, bytes fora do git (§8).
5. Carga: "Proteger bateria" (85%) + portão de temperatura relativo ao repouso (+3 °C CPU, +2 °C bateria, `Thermal Status: 0`); RAM Plus desligada; animações de janela e transição em 0, `animator_duration_scale` em 1; ordem das rodadas por quadrado latino equilibrado (desenho de Williams) (§9).
6. Medidas: gestos por script no aparelho e swipe como gesto universal de virada; tempo até o texto por vídeo com início no primeiro quadro da janela (fria) ou no `down` do Perfetto `input` (quente; o círculo do `show_touches` foi substituído em 2026-12-07), fim pelo IoU ≥ 0,90 com o quadro final estável (`first-ink` secundária); `turn-settle` só secundária; quadros perdidos por intervalo entre apresentações da camada de conteúdo no SurfaceFlinger, com conferência pelo vídeo; `TOTAL PSS` somando os processos da WebView (emenda 2026-12-07); CPU por `sched` (§10).
7. Margem clara = IC 95% da razão inteiro além de 10% **e** intervalos de ordem das medianas sem sobreposição; fator anunciado = limite inferior do IC; segunda rodada num outro dia para reprodutibilidade (§11).
8. Harness em `benchmark/competitors/readers/` com driver em Dart; vídeos e traces numa release do GitHub, não no git; resultados fora do Bencher (§3, §12, §13).
9. Vídeo: concorrente mais rápido na abertura fria do `large` entre os paginados; execução mais próxima da mediana; não publicar como argumento de velocidade sem margem clara (§14).
10. Toolchain único por campanha: o crash do AOT do Dart 3.14.0 é contornado primeiro no nosso código; só se estiver no código de um concorrente a campanha inteira volta para o Flutter 3.47.5, e o concorrente que não compilar é registrado como tal (§17).
11. Commit medido: o que vira o 0.1.0 (ainda no `xml` 6.6.1), com a campanha repetida após a migração para o `xml` 7.2.0 e os resultados atualizados (§5).
12. **[U] 2026-12-07:** instante do toque pelo Perfetto `input` e relógio do vídeo pela trilha Winscope, no lugar do círculo do `show_touches` e do toque de sincronia (Emendas).
13. **[U] 2026-12-07 (decisões da execução):** alvo `android-arm`; memória = `TOTAL PSS`; janela de animação do `down` ao fim do assentamento; quadros perdidos por diferença em pontos percentuais (`droppedMarginPp` 1,0); assentamento censurado; gestos perdidos com `maxLostGestureFraction` 0,1; renderer da WebView obrigatório; restrição transitiva `outOfTheBox` (Emendas).
