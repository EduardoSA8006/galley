# Galley — Comparativo contra leitores concorrentes no Android: plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Montar o harness de `benchmark/competitors/readers/` (hosts, driver, análise, relatório), rodar a campanha de medição no Galaxy A13 e entregar `report.md`, `claims.json`, o vídeo da landing e as atualizações de PENDENCIAS e do `benchmark/README.md`.

**Architecture:**
- **Hosts:** um app Flutter mínimo por leitor (`hosts/<id>/`), todos criados do mesmo `baseline`, com a mesma casca (`lib/bench_shell.dart` e `MainActivity.kt` idênticos) e a mesma configuração Android; só `lib/reader_page.dart` e a dependência mudam.
- **Driver:** pacote Dart `galley_bench_readers` (`driver/`), CLI `bench_readers` com um comando por arquivo. A lógica pura (análise de vídeo, quadros do SurfaceFlinger, PSS, estatística, relatório) fica separada da camada de aparelho (`adb`, `ffmpeg`, `trace_processor_shell`), que é injetável para os testes.
- **Medição de fora:** `screenrecord` para tempo até o texto e viradas; Perfetto para quadros perdidos e CPU; `dumpsys meminfo` para PSS; o APK no PC. Os gestos saem de scripts de shell empurrados ao aparelho.

**Tech Stack:** Flutter 3.50.1 estável (Dart 3.14.0) em todos os hosts, build release android-arm (armeabi-v7a, o userland do A13 é de 32 bits). Driver em Dart (`args`, `yaml`, `archive`, `crypto`, `path`, `galley_benchmark` por `path` para reaproveitar `bootstrapMedianRatio`, `loadManifest`, `CorpusFetcher` e `ZipWriter`). Ferramentas externas: `adb`, `ffmpeg`/`ffprobe`, `apkanalyzer`, `trace_processor_shell` (versão e `sha256` fixados).

**Spec:** `docs/superpowers/specs/2026-12-04-galley-comparativo-concorrentes-design.md` (aprovado em 2026-12-04). Os executores leem o spec junto com este plano.
- Decisões [U] são inegociáveis; [A] valem.
- O que a §18 deixa a quem implementa e as adaptações do plano: **(decisão do plano)**.
- Decisões tomadas pelo coordenador na revisão do plano (2026-12-04, achados C1–C2 e I1–I15): **(decisão do coordenador)**. A de maior alcance é a ordem das rodadas por quadrado latino equilibrado (Williams), que substitui "gira e inverte nas rodadas pares" e já está na §9.2 revisada do spec.
- Ajustes da varredura pré-execução (2026-12-04, achados F1–F18 em `.superpowers/sdd/2026-12-04-galley-comparativo-concorrentes/preflight.md`), todos aceitos pelo coordenador; marcados **(F#)** onde entram. O esboço da §12 do spec tem `path: ../../../..` para o host do Galley, que resolve para `benchmark/`; o plano corrige (F1) e o esboço não é vinculante.
- Modelo de formato: `docs/superpowers/plans/2026-12-03-galley-sp7b-busca-tts.md`.

## Emendas (2026-12-07)

Registradas com o spec (seção "Emendas" do spec de 2026-12-04). O que mudou no plano; as partes substituídas continuam no texto, riscadas, marcadas "substituído pelo método de 2026-12-07" (toque e relógio) ou "substituído por decisão de 2026-12-07" (decisões da execução):

- **[U] Método de toque e relógio (Tasks 8, 10, 11, 16, 17, 18, 21):** o círculo do `show_touches` não aparece para toques injetados por `input` no A13. O tempo de cada quadro vem da trilha Winscope do MP4 do `screenrecord` (BOOTTIME por quadro; PTS = `ts[i] − ts[0]`; bate com o `clock_snapshot` do Perfetto em < 1 µs); o instante de cada toque injetado vem de um Perfetto mínimo (só atrace `input`: `interceptMotionBeforeQueueing` / `iq` do InputDispatcher) gravado com **toda** execução de vídeo. Saem o toque de sincronia, o `syncAfter`, o alinhamento por intervalo de offset, `touchSignature`, `touchOverText` e `touchBoxes`. O `date` antes do `input` erra 62–82 ms e nunca é o instante do toque; nunca misturar MONOTONIC com BOOTTIME. Sonda: `.superpowers/sdd/2026-12-04-galley-comparativo-concorrentes/sonda-toque.md`.
- **Decisões da execução (registro SDD):** alvo `android-arm` com `targetPlatform` obrigatório em `campaign.yaml` (Tasks 1, 4, 13); memória = só `TOTAL PSS` (já inclui o Swap PSS; Task 13); janela de animação do `down` ao fim do assentamento medido pelo vídeo, paradas dentro contam como perdidas (Task 11); quadros perdidos comparados pela diferença das taxas por execução em pontos percentuais, `droppedMarginPp` 1,0 (Task 14); assentamento censurado à direita em vez de invalidar; gestos perdidos ou contaminados marcados por gesto, `maxLostGestureFraction` 0,1 (Tasks 10, 17); renderer da WebView obrigatório em `flutter_epub_viewer` e `flutter_readium` (`webviewRenderer`), ausente → `'sem-renderer'` (Tasks 1, 13, 17); restrição de dependência transitiva dentro da faixa declarada pelo concorrente, registrada como `outOfTheBox` (`epub_view`: `html<0.15.7`; `cosmos_epub`: `isar_community 3.3.2`; Tasks 7, 9); Task 18 Step 6 valida também o `BufferTX` contra o vídeo.

## Global Constraints

- **Nada muda no pacote `galley`:** `lib/`, `pubspec.yaml` da raiz e `test/` intocados. O PR traz só `benchmark/competitors/readers/`, `docs/` e `benchmark/README.md` (§16.10). Sem workflow novo de CI (§3: não é gate).
- **Anti-meta:** não ajustar o Galley para o benchmark antes de medir; não alterar código de concorrente (patch, fork) para compilar ou acelerar — falha de build é resultado registrado [U].
- **Toolchain único [U]:** Flutter 3.50.1 (Dart 3.14.0) em todos os hosts, build `flutter build apk --release --split-per-abi --target-platform android-arm`. Misturar toolchains numa campanha é proibido. Recuo para 3.47.5 só pela regra da §17 (Task 12).
- **Alvo do APK (emenda 2026-12-07):** `android-arm` (armeabi-v7a); `targetPlatform` é campo obrigatório de `campaign.yaml`, conferido no `campaign freeze` e no `install`. Concorrente que não compila de fábrica pode usar uma restrição transitiva dentro da faixa que ele declara (`outOfTheBox`), nunca um patch.
- **Configuração Android única [A]:** AGP 9.1.1+, Gradle 9.3.1+, Kotlin 2.3+, `compileSdk` 37+, `minSdk` 24, core library desugaring, `MainActivity` estendendo `FlutterFragmentActivity`, R8 e encolhimento do template. Só o host que não compilar volta ao template, registrado.
- **Hosts:** `applicationId` `online.eduardoalves.galleybench.<leitor>`; `publish_to: none`; `pubspec.lock` commitado; versões exatas (`flutter_epub_viewer: 2.2.1`, `flutter_readium: 0.10.2`, `epub_view: 3.3.0`, `cosmos_epub: 1.0.1`); host do Galley por `path` e só `package:galley/galley.dart`; nenhum pacote além do leitor (sem `path_provider`: o caminho vem do canal da activity).
- **Livros:** `small` = `pg-frankenstein`, `large` = `pg-war-and-peace`, `ja` = `pg-rashomon`, `ar` = `es-regime-anticancer-arabic`; edição de benchmark sem a capa só-imagem no spine; bytes fora do git, `sha256` no `books/manifest.json`.
- **Aparelho [U]:** Galaxy A13 (SM-A135M), Android 14, 1080 × 2408 a 60 Hz, sem root. O agente opera por adb (instalar, `pm clear`, `settings put` com instantâneo e restauração, `input`, `screencap`/`screenrecord`, Perfetto). Compilar e sondar: adb por Wi-Fi (`192.168.40.3:46579`). **Sessões de medição válidas:** adb por USB + Wi-Fi desligado + modo avião, trocados pelo usuário quando o agente pedir.
- **Limiares do spec:** IoU `text-stable` ≥ 0,90; conferência de página ≥ 0,85; `first-ink` > 0,5% dos pixels da ROI; quadro final estável = ≥ 3 s sem mudança na ROI até o fim do segmento (o `screenrecord` só emite quadro quando a tela muda: ausência de quadro é ausência de mudança); `turn-settle` fecha em 300 ms parados; janela de animação fecha em 200 ms sem apresentação; quadro perdido = intervalo > 1,5 × 16,67 ms, conta `round(intervalo / 16,67) − 1`.
- **Limiares congelados (decisão do coordenador):** todos os limiares (IoU, estabilidade, detector, portões de temperatura, margens da §11 **e a regra da margem do segundo dia (F11)**, mínimo de quadros de animação) ficam no `campaign.yaml` e, com o `calibration.json`, são commitados no fim da Task 18, **antes** da Task 19 começar; a Task 19 confere esse commit e grava os `sha256` no `campaign.json`; mudar um limiar depois exige `--reason` e reanálise de todos os leitores (Task 17).
- **[substituído pelo método de 2026-12-07]** ~~**Linha do tempo de eventos (C2):** toda ação do driver no aparelho grava o instante do relógio do aparelho (`date +%s%N` na mesma chamada de `adb shell`, antes da ação); um toque de sincronia sobre a tela inicial vazia, no começo de cada gravação, alinha esse relógio ao do `screenrecord`. Os segmentos de medida (abertura fria, quente, cada gesto) vão de um evento ao seguinte.~~ **Linha do tempo de eventos (C2):** toda ação do driver no aparelho grava o instante do relógio do aparelho (`date +%s%N`, referência apenas); o relógio do vídeo vem da trilha Winscope do MP4 (BOOTTIME por quadro, `realToElapsedTimeOffsetNanos` para converter o `date`) e o instante exato de cada toque injetado vem do Perfetto mínimo de `input` gravado com todo vídeo. Sem toque de sincronia. Os segmentos de medida (abertura fria, quente, cada gesto) vão de um evento ao seguinte.
- **Gestos:** virada = swipe horizontal de 720 px em 150 ms; rolagem = swipe vertical de 1.200 px em 200 ms; um gesto a cada 1,5 s; 30 por sequência; faixa do gesto ±80 px fora da ROI. Toque de abertura = pressão parada de 80 ms (`input swipe x y x y 80`), igual para todos (o toque de sincronia saiu em 2026-12-07).
- **Controles:** portão CPU ≤ repouso + 3 °C, bateria ≤ repouso + 2 °C, `Thermal Status: 0`, consulta a cada 15 s, até 10 min; repouso mínimo de 30 s; bateria ≥ 80%; 10 execuções válidas por célula; ordem das rodadas por quadrado latino equilibrado (desenho de Williams) **(decisão do coordenador)**, repetido em ciclo.
- **Estatística:** mediana + intervalo de ordem (2º e 9º de 10); razão concorrente ÷ Galley com IC 95% por bootstrap percentil, 10.000 reamostragens, semente fixa; margem clara = IC inteiro ≥ 1,10 ou ≤ 0,91 **e** intervalos de ordem sem sobreposição; fator anunciado = limite inferior do IC arredondado para baixo com uma casa; "várias vezes" só com limite ≥ 2. Só as métricas da lista `claimMetrics` (Task 14) geram afirmação; o APK tem regra própria, determinística, sem IC (Task 14).
- **Fora do git [A]:** vídeos das execuções e traces Perfetto (release `bench-competitors-<data>` do GitHub, com `sha256` no `campaign.json`). Dentro: `report.md`, `campaign.json`, `runs.csv`, `runs/`, `frames/`, `screens/`.
- Comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português; sem push (o PR é decisão do usuário).
- `dart format --output=none --set-exit-if-changed .`, `dart analyze --fatal-infos` e `dart test` verdes no driver em todo commit; `flutter analyze --fatal-infos` e `dart format --output=none --set-exit-if-changed .` verdes em cada host tocado (o CI da raiz roda o `dart format` no repositório inteiro, hosts e driver incluídos) (F15).
- Arquivo do driver que importa `package:galley_benchmark/src/...` ou `package:galley/src/...` leva `// ignore_for_file: implementation_imports`, como os adapters do `benchmark/` (Tasks 1, 3, 14, 18).
- A suíte do pacote continua verde: `flutter test --exclude-tags heavy,golden` na raiz e `cd benchmark && dart test -x slow` antes do commit final (Task 22).

## Review Focus

1. **Execução que não chega a uma página estável** (crash do host, tela de erro do leitor, segmento sem 3 s parados antes do evento seguinte, spinner que nunca some, espera estável que estoura o tempo): a execução é **inválida com motivo**, nunca um número. (Tasks 8, 16 e 17.)
2. **Processo que muda no meio** (a Samsung mata o host entre a abertura fria e a quente, ou o renderer da WebView reinicia): pid diferente antes e depois → inválida; o PSS nunca soma processos de execuções diferentes. (Tasks 13 e 17.)
3. **Retomada depois de interrupção** (adb cai, sessão pausada pelo portão, campanha em vários dias): nenhuma execução duplicada nem perdida, contagem de válidas por célula exata, ordem da rodada preservada. (Tasks 1 e 17.)
4. **Mediana zero ou amostras iguais** (0 quadros perdidos nos dois leitores, APK sem variância): a razão não existe ou o bootstrap degenera; o veredito é "sem diferença clara" com os valores absolutos no relatório, nunca `NaN`/`∞` nem fator inventado. (Task 14.)
5. **Célula ausente** (concorrente que não compilou, que não abre o `ar`, ou que não pagina): aparece no relatório como "falhou"/"não se aplica", e uma frase contra "os leitores existentes" não passa por cima dela. (Tasks 14 e 15.)

---

## Estrutura de arquivos

```
benchmark/competitors/readers/
  README.md                         como montar, rodar e refazer (22)
  campaign.yaml                     leitores, livros, cenários, limiares, ferramentas (1; 12, 18 ajustam)
  calibration.json                  ROI, faixas, botão, limiares, fonte por leitor (18); sem assinatura do toque (2026-12-07)
  books/manifest.json               id → corpus, sha256 de origem e da edição (3)
  builds/<host>.json, <host>.log    resultado de build por host; toolchain.json (2, 4–9, 12)
  hosts/{baseline,galley,flutter_epub_viewer,flutter_readium,epub_view,cosmos_epub}/  (2, 4–9)
  device/gestures.sh, open_warm.sh  gestos e marcadores, empurrados ao aparelho (16)
  perfetto/reading.pbtxt, open.pbtxt, layers.sql, buffer_tx.sql, input.sql, markers.sql, cpu.sql, clock.sql  (11)
  driver/
    bin/bench_readers.dart          registra os comandos (1)
    lib/src/paths.dart              readersRoot, caminhos (1)
    lib/src/config/campaign_config.dart  (1)
    lib/src/data/run_record.dart, runs_csv.dart, campaign_info.dart  (1)
    lib/src/build/gradle_versions.dart, build_host.dart  (1)
    lib/src/books/prepare_book.dart, book_checks.dart, chars.dart  (3; chars 18)
    lib/src/analysis/video_frames.dart, ink.dart, timeline.dart, time_to_text.dart  (8)
    lib/src/analysis/gestures_video.dart  (10)
    lib/src/analysis/presentations.dart, cpu.dart, trace_processor.dart  (11)
    lib/src/analysis/meminfo.dart, app_processes.dart, apk_size.dart  (13)
    lib/src/stats/comparison.dart, claims.dart  (14)
    lib/src/report/report.dart  (15)
    lib/src/device/adb.dart, device.dart, conditions.dart, thermal_gate.dart, stable_wait.dart  (16)
    lib/src/run/schedule.dart, runner.dart, scenarios.dart, run_detail.dart, calibration_file.dart  (17)
    lib/src/video/montage.dart  (21)
    lib/src/commands/<nome>_command.dart  um por comando (1 cria os esqueletos; cada task preenche o seu)
    test/…  espelha lib/src; fixtures em test/fixtures/
  results/<data>-a13/               campaign.json, builds/, runs.csv, runs/, frames/, screens/, sessions/, report.md, claims.json (18–21)
docs/comparativo-concorrentes-a13.md  resumo dos resultados para a landing (22)
```

**Comandos (decisão do plano).** A Task 1 cria `bin/bench_readers.dart` com todos os comandos registrados num `CommandRunner` (`package:args`), cada um num arquivo próprio que lança `UnimplementedError('Task N')` até a sua task: `build`, `campaign` (implementado na própria Task 1, F5), `prepare-books`, `doctor`, `install`, `calibrate`, `chars`, `run`, `analyze`, `report`, `video`, `pack`. Assim nenhuma task depois da 1 edita o `bin/`. Os comandos que tocam uma campanha (`doctor`, `install`, `calibrate`, `run`, `analyze`, `report`, `video`, `pack`) recebem `--campaign <c>` e trabalham em `results/<c>/` (F5).

**`books/prepare.dart` (decisão do plano, desvio de caminho da §12):** a lógica fica no driver (`prepare-books`), porque um script solto em `books/` não tem `pubspec` para importar `archive` e o `ZipWriter`; `books/` guarda só o `manifest.json`. O `README.md` do harness diz isso.

**Convenções de teste.**
- Toda lógica pura testada com fixtures em `driver/test/fixtures/`, sem aparelho. Quadros de vídeo sintéticos montados por `test/support/frames.dart` (`syntheticFrame(width, height, {List<Rect> inkBoxes, int background = 255})`).
- A camada de aparelho é a interface `Device` (Task 16); os testes da camada de aparelho e do orquestrador usam `FakeDevice` e `FakeClock` (`test/support/`, criados na Task 16, estendidos na 17) (F2).
- Testes que chamam `ffmpeg` ou `trace_processor_shell` têm a tag `tools` e pulam (`skip:`) se a ferramenta não estiver no `PATH`/cache; o `dart_test.yaml` do driver declara a tag.
- "FAIL esperado" = símbolo inexistente ou asserção com a mensagem indicada.
- Comandos de verificação do driver, sempre dentro de `benchmark/competitors/readers/driver/`, com o `dart` do Flutter 3.50.1: `dart pub get && dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart test`.

**Marcação de aparelho em cada task:** **Aparelho: não** · **Aparelho: Wi-Fi** (o agente opera, sem pedir nada ao usuário além da lista de ajustes de interface) · **Aparelho: sessão de medição** (o agente pede ao usuário USB + Wi-Fi desligado + modo avião e espera a confirmação).

---

### Task 1: Pacote do driver, `campaign.yaml`, dados brutos e comando `build`

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** não

**Files:**
- Create: `driver/pubspec.yaml`, `driver/analysis_options.yaml`, `driver/dart_test.yaml`, `driver/bin/bench_readers.dart`, `driver/lib/src/paths.dart`, `driver/lib/src/config/campaign_config.dart`, `driver/lib/src/data/{run_record,runs_csv,campaign_info}.dart`, `driver/lib/src/build/{gradle_versions,build_host}.dart`, `driver/lib/src/commands/*_command.dart` (12 arquivos: 11 esqueletos + `campaign_command.dart` completo), `campaign.yaml`, `.gitignore` do harness (`.books/`, `.tools/`, `results/**/raw/`, `results/**/release/`, `results/**/video/*.mp4`, `results/**/video/*.webm` — com `**` para cobrir `results/<c>/day2/raw/` da Task 20, F10)
- Test: `driver/test/config/campaign_config_test.dart`, `driver/test/data/{runs_csv,campaign_info}_test.dart`, `driver/test/build/gradle_versions_test.dart`, `driver/test/commands/campaign_command_test.dart`

(Caminhos relativos a `benchmark/competitors/readers/`.)

**Interfaces:**
- `pubspec.yaml`: `name: galley_bench_readers`, `publish_to: none`, `sdk: ">=3.13.0 <4.0.0"`; deps `args: ^2.7.0`, `yaml: ^3.1.4`, `archive: ^4.7.1`, `crypto: ^3.0.8`, `path: ^1.9.1`, `galley_benchmark: {path: ../../..}` (= `benchmark/`), `galley: {path: ../../../..}` (= raiz do repo: `driver` → `readers` → `competitors` → `benchmark` → raiz; usado só pelo `chars` da Task 18 via `package:galley/src/...`, F8); dev `test: ^1.25.0`, `flutter_lints: ^6.0.0`. Todas as dependências do driver entram aqui; nenhuma task depois acrescenta outra sem registrar no relatório.
- `analysis_options.yaml`: `include: ../../../analysis_options.yaml` (o `benchmark/analysis_options.yaml`, como o `epubx_runner`, que inclui `../../analysis_options.yaml` a partir de `benchmark/competitors/epubx_runner/`). `dart_test.yaml`: tag `tools`.
- `Directory readersRoot()` (pai do pacote do driver, achado a partir de `Platform.script`); `String hostDir(String id)`, `String resultsDir(String campaign)`.
- **`final class CampaignConfig`** com `static CampaignConfig load(String path)`:
  - `List<ReaderSpec> readers` — `ReaderSpec(id, package, version, {paginated, scroll, persistsPosition, enabled = true, disabledReason})`; `package` = `online.eduardoalves.galleybench.<id>`; `persistsPosition` = o leitor grava a posição de leitura no próprio armazenamento (`cosmos_epub: true`, os demais `false`; usado pelo `pm clear` da Task 17); `enabled: false` = leitor que não compilou (Task 12), pulado pelo agendador e tratado como `notApplicable` no relatório, sem sair da lista (F9);
  - `Map<String, HostSpec> hosts` — `HostSpec(id, package)` de todos os hosts, **incluindo o `baseline`** (que não é leitor); usado por `install`, `calibrate` e pelo cenário A (I1);
  - `List<BookSpec> books` — `BookSpec(id, corpusId)`;
  - `Map<Scenario, ScenarioSpec> scenarios`, `enum Scenario { a, b, c, d, eVideo, ePerfetto, f }` com `String get cliName` (`a`, `b`, `c`, `d`, `e-video`, `e-perfetto`, `f`; o nome usado em `--scenario`, em `runs.csv` e no `run_id`) e `static Scenario parse(String)` (F18c), `books`, `readers` (`all`, `paginated`, `scroll`) da tabela §10.9 e `withBaseline: bool` (`true` só em `a`, para o PSS de base, e em `f`);
  - `int repetitions` (10), `Thresholds` (`iouStable 0.90`, `iouReference 0.85`, `inkFraction 0.005`, `stableHoldMs 3000`, `settleQuietMs 300`, `animationGapMs 200`, `vsyncMs 16.67`, `dropFactor 1.5`, `minAnimationFrames 6`, `touchBoxHalfPx 40`, `pressMs 80`, `stablePollMs 1000`, `stableMinFirstPollMs 2000`, `stableFirstPollFactor 1.5`, `stableTimeoutMs 60000`, `diffThreshold` em níveis de cinza, valor inicial 2.0, ajustado na Task 18);
  - **Emenda 2026-12-07:** `Thresholds` ganha `maxLostGestureFraction 0.1` e perde `touchBoxHalfPx` (substituído: não há mais caixa de toque); `StatsSpec` ganha `droppedMarginPp 1.0`; os dois entram no `thresholdsSha256()`. `ReaderSpec` ganha `webviewRenderer: bool` (`true` em `flutter_epub_viewer` e `flutter_readium`) e `outOfTheBox: bool` com `depConstraint?` (a restrição transitiva usada, ou nula).
  - `GestureSpec turn(720, 150)`, `GestureSpec scroll(1200, 200)`, `cadenceMs 1500`, `gesturesPerSequence 30`, `bandHalfPx 80`;
  - `ThermalSpec(cpuDeltaC 3, battDeltaC 2, pollS 15, maxWaitS 600, minRestS 30, minBatteryPct 80)`;
  - `StatsSpec(resamples 10000, seed 20261204, marginHi 1.10, marginLo 0.91, day2Rule: 'scale-by-deviation')` — `day2Rule` é a regra do `marginAfterDay2` (Task 14), congelada com os limiares na Task 18 Step 10 (F11);
  - `ToolsSpec(traceProcessorVersion, traceProcessorUrl, traceProcessorZipSha256, traceProcessorSha256)` (preenchidos na Task 11, F16).
  - `String thresholdsSha256()` — `sha256` do JSON canônico (chaves ordenadas) de `Thresholds` + `ThermalSpec` + `StatsSpec`: o que a Task 19 congela e o `analyze` confere (I12).
  - Lança `FormatException` com o caminho da chave em campo ausente ou inválido.
- **`final class RunRecord`** com os campos da §13, na ordem: `session`, `round`, `orderPos`, `reader`, `readerVersion`, `book`, `scenario`, `metric`, `value` (`double?`), `unit`, `runId`, `valid`, `invalidReason`, `cpuTempStart`, `cpuTempEnd`, `battTempStart`, `battLevel`, `charging`, `timestamp`.
  - `runs.csv` tem **uma linha por medida e por execução**: métricas por gesto entram como agregado da execução (mediana por gesto, soma, fração); o detalhe por gesto fica em `runs/<run_id>.json` (`RunDetail`, definido e escrito pela Task 17) (decisão do plano).
  - Execução inválida grava **uma** linha com `metric = 'run'`, `value = null`, `valid = false` e o motivo.
- `runs_csv.dart`: `void appendRuns(File f, List<RunRecord> rs)` (cria o cabeçalho se o arquivo não existe; nunca reescreve linhas; usado pelo `run`), `void rewriteRuns(File f, List<RunRecord> rs)` (grava num temporário ao lado e renomeia; só o `analyze` usa, F18d), `List<RunRecord> readRuns(File f)`, `int validRuns(List<RunRecord> rs, {required String reader, required String book, required Scenario scenario})` (conta `runId` distintos com `valid`), `int lastRound(List<RunRecord> rs, Scenario scenario)` (maior `round` **daquele cenário**, 0 se nenhum).
- `campaign_info.dart`: `final class CampaignInfo` (os campos da §13 para `campaign.json`, com `sessions: List<SessionInfo>` — cada sessão com a sua temperatura de repouso medida —, `restBaseline` (a da primeira sessão, usada no portão de todas), `buildFailures`, `conditionDifferences`, `thresholds`, `seed`, `frozen: FrozenInputs(commit, campaignYamlSha256, calibrationSha256, thresholdsSha256)`, `apkSha256: Map<String, String>` host → sha256, `thresholdOverrides: List<(reason, timestamp, thresholdsSha256)>`, `assets: Map<String, String>` nome → sha256) com `toJson`/`fromJson` e `void addSession(SessionInfo s)`. `SessionInfo` tem `n`, `kind` (`usb`|`wifi`), `startedAt` e a temperatura de repouso (quando medida); `restBaseline` vem da primeira sessão `usb` com repouso medido (sessões Wi-Fi de calibração ficam registradas e não contam).
- **Comando `campaign` (F5), dono do `campaign.json`:**
  - `campaign init --campaign <c>` → cria `results/<c>/campaign.json` (aparelho esperado, `seed`, `thresholds`, toolchain lido de `builds/toolchain.json` se existir); recusa se o arquivo já existe;
  - `campaign freeze --campaign <c> --commit <sha> --builds <dir>` → preenche `frozen` (`commit`, `sha256` de `campaign.yaml` e `calibration.json`, `thresholdsSha256()`), `apkSha256` e `buildFailures` a partir de `<dir>/*.json` (e da `builds/toolchain.json`); recusa se `frozen` já está preenchido com outros valores;
  - os demais comandos só **acrescentam** ao `campaign.json` (`doctor` → sessões, `analyze --reason` → `thresholdOverrides`, `pack` → `assets`) por `CampaignInfo.load`/`save`.
- `gradle_versions.dart`: `AndroidToolchain parseAndroidToolchain({required String settingsGradle, required String wrapperProperties, required String appBuildGradle})` → `(agp, gradle, kotlin, compileSdk, minSdk, desugaring: bool, fragmentActivity: bool)`; o último lido do `MainActivity.kt` por parâmetro opcional `mainActivity`.
- `build_host.dart`: `Future<BuildResult> buildHost(String id, {required ProcessRunner run})` — `flutter --version --machine`, `flutter pub get`, `flutter build apk --release --split-per-abi --target-platform android-arm`; grava `builds/<id>.json` (`host`, `flutter`, `dart`, toolchain Android, `config: unified|template`, `ok`, `reason`, `apk`, `apkSha256`, `durationS`) e, só em falha, `builds/<id>.log` (o log inteiro). Falha cujo log contém `linearscan.cc` ganha `reason: 'dart-aot-64917'`.
- **`targetPlatform` (emenda 2026-12-07):** campo obrigatório de `campaign.yaml` (`android-arm`); ausente → `FormatException` com o caminho da chave; `campaign freeze` e `install` conferem que `builds/<id>.json` e o APK são desse alvo.
- `typedef ProcessRunner = Future<ProcessResult> Function(String exe, List<String> args, {String? workingDirectory});` (saída inteira em memória; usado também pelas Tasks 8, 11, 16).
- `typedef ProcessStarter = Future<Process> Function(String exe, List<String> args, {String? workingDirectory});` (saída em fluxo de bytes; para o `ffmpeg` da Task 8, F4).
- Comando `build --host <id>|--all [--out <dir>]`: grava `<dir>/<id>.json` (padrão `builds/`, o versionado); a Task 19 usa `--out results/<c>/builds` para não regravar `builds/*.json` (F12).

- [ ] **Step 1: Testes que falham**
  - `campaign_config_test`: o `campaign.yaml` do repositório carrega; 5 leitores (contados com o campo `enabled`, que a Task 12 pode virar para `false` sem quebrar este teste) + `baseline` fora da lista de leitores (é host, não leitor) e presente em `hosts` com `package == 'online.eduardoalves.galleybench.baseline'`; `epub_view` com `paginated: false, scroll: true`; `cosmos_epub` com `persistsPosition: true` e os demais `false`; cenário `a` com `withBaseline: true` e `c` com `false`; cenário `c` só com paginados e livros `large`, `ja`, `ar`; `eVideo` só `large`; `repetitions == 10`; `stats.marginHi == 1.10`; YAML sem `thresholds.iouStable` → `FormatException` contendo `thresholds.iouStable`; `thresholdsSha256()` igual em duas cargas do mesmo YAML e diferente se `iouStable` mudar para 0.91 ou `stats.day2Rule` mudar; leitor com `enabled: false` sem `disabledReason` → `FormatException`; `Scenario.parse('e-video') == Scenario.eVideo` e `Scenario.ePerfetto.cliName == 'e-perfetto'`.
  - `runs_csv_test`: `appendRuns` duas vezes no mesmo arquivo → um cabeçalho, linhas na ordem; ida e volta preserva `value == null` e `invalidReason`; `validRuns` conta 2 para dois `runId` válidos com 3 métricas cada e ignora um inválido; `lastRound` com o cenário `a` até a rodada 5 e o `d` até a 2 → `5` e `2`; `rewriteRuns` com 3 linhas sobre um arquivo de 5 → `readRuns` devolve as 3, um cabeçalho.
  - `campaign_info_test`/`campaign_command_test`: `init` cria o arquivo e recusa na segunda vez; `freeze` com `--builds` de fixture (2 hosts `ok`, 1 falho) → `apkSha256` com os 2, `buildFailures` com o falho e o motivo, `frozen.thresholdsSha256 == cfg.thresholdsSha256()`; `freeze` de novo com outro commit → recusa; `restBaseline` ignora uma sessão `wifi` anterior à primeira `usb`; ida e volta por JSON preserva tudo.
  - `gradle_versions_test`: fixture do `size/with_galley` (copiada para `test/fixtures/gradle/`) → `agp '9.1.0'`, `gradle '9.3.1'`, `kotlin '2.4.0'`, `compileSdk` `null` (vem do Flutter) e `fragmentActivity false`; fixture da configuração única → `9.1.1`, `37`, `desugaring true`, `fragmentActivity true`.
  - `build_host` com `ProcessRunner` falso: saída do `gen_snapshot` com `linearscan.cc` → `ok false`, `reason 'dart-aot-64917'`, `.log` escrito; com `--out <tmp>`, o JSON vai para `<tmp>/<id>.json` e `builds/` fica intocado.
- [ ] **Step 2:** FAIL (`dart test`).
- [ ] **Step 3:** Implementar; `campaign.yaml` com os valores da §§7.1, 8, 9, 10.9, 11 e os do `Thresholds` acima.
- [ ] **Step 4:** PASS + `dart format`/`dart analyze --fatal-infos`; `dart run bin/bench_readers.dart --help` lista os 12 comandos.
- [ ] **Step 5: Commit** `feat(bench): driver do comparativo de leitores, campaign.yaml e dados brutos`

---

### Task 2: Host `baseline`, casca comum e configuração Android única

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** não

**Files:**
- Create: `hosts/baseline/**` (`flutter create --org online.eduardoalves.galleybench --project-name baseline --platforms android`, com `pubspec.lock`), `hosts/baseline/lib/{main,bench_shell,reader_page}.dart`, `hosts/baseline/android/app/src/main/kotlin/online/eduardoalves/galleybench/baseline/MainActivity.kt`
- Test: `hosts/baseline/test/bench_shell_test.dart`

**Interfaces:**
- **Canal da activity** `MethodChannel('galleybench/launch')`, método `launchArgs` → `{'book': String?, 'mode': String?, 'autoOpen': bool, 'filesDir': String}` (`intent.getStringExtra`, `getBooleanExtra`, `getExternalFilesDir(null)`). `MainActivity : FlutterFragmentActivity`.
- **`lib/bench_shell.dart`** (idêntico byte a byte em todos os hosts; a Task 4 em diante copia):
  - `enum BenchMode { paginated, scroll, delay, blank }` e `final class BenchLaunch { book, mode, autoOpen, bookPath }`, `bookPath = '$filesDir/books/$book.epub'`;
  - `Future<BenchLaunch> readLaunch()`;
  - `void runBench({required Color background, required Widget Function(BenchLaunch) reader})`: `MaterialApp` tema claro, sem banner; tela inicial com fundo `background` e um `FilledButton` "Abrir" de 240 × 64 px lógicos, centrado na faixa inferior (fundo a 96 px da borda inferior do `SafeArea`), `Key('abrir')`; com `autoOpen` empurra a rota do leitor no primeiro quadro; a rota do leitor ocupa a tela, sem barra de app, barra de status visível; voltar faz `pop` (o `State` do leitor descarta o controller no `dispose`).
- **`lib/reader_page.dart` do baseline:** `blank` → tela vazia com o fundo; `delay` → mostra o texto fixo "Calibração 500 ms" depois de um `Timer(const Duration(milliseconds: 500))` simples, sem reagendar; um `Stopwatch` só registra no log o tempo real decorrido (o `FakeAsync` do teste de widget avança `Timer`, não `Stopwatch`; a exatidão real é conferida pela própria calibração, que mede a constante). O toque em "Abrir" chega do driver como pressão parada de 80 ms (`input swipe x y x y 80`); o `onPressed` dispara no `up`, atraso que a constante da calibração absorve e que é igual em todos os hosts.
- **Android:** `settings.gradle.kts` com AGP `9.1.1` (ou a menor ≥ 9.1.1 disponível) e Kotlin ≥ `2.3`; wrapper Gradle `9.3.1`; `app/build.gradle.kts` com `compileSdk = 37`, `minSdk = 24`, `isCoreLibraryDesugaringEnabled = true` + `coreLibraryDesugaring(...)`, `applicationId = "online.eduardoalves.galleybench.baseline"`.
- `analysis_options.yaml` como o do `size/with_galley` (`flutter_lints`, exclui `build/**` e `android/**`).

- [ ] **Step 1: Testes que falham** (`bench_shell_test`, canal simulado com `TestDefaultBinaryMessengerBinding`):
  - `autoOpen: false` → a tela inicial mostra `Key('abrir')` e nenhuma rota de leitor; tocar → rota do leitor;
  - `autoOpen: true` → rota do leitor depois do primeiro `pump`;
  - `mode: 'delay'`: aos 499 ms (`tester.pump`) o texto não existe; aos 500 ms existe;
  - voltar (`tester.binding.handlePopRoute()`) → tela inicial;
  - `bookPath == '/x/books/small.epub'` para `filesDir: '/x'`.
- [ ] **Step 2:** FAIL (`flutter test`).
- [ ] **Step 3:** Implementar. Se o SDK `android-37` faltar: `sdkmanager "platforms;android-37"`.
- [ ] **Step 4: Sonda de build.** `dart format --output=none --set-exit-if-changed . && flutter analyze --fatal-infos && flutter test`; depois `flutter build apk --release --split-per-abi --target-platform android-arm`. Sai `build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk`. Se a configuração única não montar no 3.50.1 (o plugin Gradle do Flutter recusa o AGP 9.1.1, por exemplo), **parar e relatar**: isso derruba a §7.2 para todos e é decisão do coordenador com o usuário.
- [ ] **Step 5: Commit** `feat(bench): host baseline com a casca comum e a configuração Android única`

---

### Task 3: Livros da campanha (`prepare-books`)

**Modelo sugerido:** sonnet · **Aparelho:** não (rede só se o `.corpus-cache/` não tiver os 4 livros)

**Files:**
- Create: `driver/lib/src/books/{prepare_book,book_checks}.dart`, `books/manifest.json`
- Modify: `driver/lib/src/commands/prepare_books_command.dart`
- Test: `driver/test/books/prepare_book_test.dart`, `driver/test/books/book_checks_test.dart`

**Interfaces:**
- `PreparedBook removeImageOnlyCover(Uint8List epub)` → `(bytes, removedIdref: String?)`:
  - candidato = o **primeiro** `itemref` linear do spine; sai só se o `<body>` do documento não tem texto não branco e tem pelo menos um `img` ou `svg:image`;
  - a edição do OPF é textual: apaga só o elemento `<itemref …idref="X"…/>` (e o espaço da linha), o resto do OPF fica byte a byte;
  - zip reescrito com o `ZipWriter` do `galley_benchmark` na ordem original, `mimetype` primeiro e sem compressão (`deflate: false`), as demais entradas com `deflate` (determinístico); entradas lidas com `package:archive` (`ZipDecoder`).
- `bool declaresVerticalWriting(Uint8List epub)`: `writing-mode`/`-epub-writing-mode`/`-webkit-writing-mode` com `vertical-*` em qualquer CSS ou atributo `style`, ou `<meta name="primary-writing-mode" content="vertical-…">`.
- `String? pageProgressionDirection(Uint8List epub)`.
- `books/manifest.json`: `{"books": [{"id", "corpusId", "sourceSha256", "benchSha256", "removedIdref", "bytes"}]}`.
- Comando `prepare-books --out <dir> [--update-manifest]`: grava `<dir>/<id>.epub` com o `BookSpec.id` (`small.epub`, `large.epub`, `ja.epub`, `ar.epub`; o nome que o `install` da Task 16 e o `bookPath` da casca esperam, F18a); baixa pelo `CorpusFetcher(cacheDir: <repo>/.corpus-cache)` com o `corpus/manifest.json` da raiz, prepara, confere `benchSha256` (diverge → sai 1, salvo `--update-manifest`), roda as conferências da §8 (`ja` sem vertical, `ar` com `rtl`) e sai 1 se alguma falhar.

- [ ] **Step 1: Testes que falham** (EPUBs montados no teste com o `ZipWriter`):
  - capa só com `<img>` no spine[0] → `removedIdref == 'cover'`, o OPF de saída é o de entrada menos a linha do `itemref`, as outras entradas têm os mesmos bytes descomprimidos;
  - spine[0] com `<p>Capa</p>` + `<img>` → nada sai (`removedIdref == null`);
  - capa SVG (`<svg><image …/></svg>`) → sai;
  - duas chamadas com a mesma entrada → `sha256` igual; a primeira entrada do zip é `mimetype`, método 0;
  - `declaresVerticalWriting` → `true` para `p { -epub-writing-mode: vertical-rl }`, `false` para `horizontal-tb`;
  - `pageProgressionDirection` → `'rtl'` e `null`;
  - `prepare-books --out <tmp>` com um manifesto de fixture de 1 livro (`id: small`) → existe `<tmp>/small.epub`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar.
- [ ] **Step 4: Rodar de verdade.** `dart run bin/bench_readers.dart prepare-books --out ../.books --update-manifest` (a pasta `.books/` já está no `.gitignore` da Task 1). Conferir: o `ja` não é vertical e o `ar` é `rtl`; se algum falhar, trocar por outro do corpus com o mesmo papel (tags `cjk`/`rtl`) e registrar o motivo no relatório. Rodar de novo sem `--update-manifest` → sai 0 (determinístico).
- [ ] **Step 5:** PASS. **Commit** `feat(bench): edição de benchmark dos quatro livros do comparativo`

---

### Tasks 4 a 9: sondas de build dos hosts (uma por leitor)

Regras comuns às seis (Tasks 4, 5, 6, 7 e 9 são leitores; a 12 consolida):
- Copiar `hosts/baseline/` para `hosts/<id>/`, trocar só: `name` (`bench_<id>`), `applicationId`/`namespace`/pasta do `MainActivity.kt`, a dependência do leitor (versão exata) e `lib/reader_page.dart`. `bench_shell.dart` e o corpo do `MainActivity.kt` ficam idênticos (a Task 16 tem o teste de consistência que confere).
- `reader_page.dart` define `const double kFontScale = 1.0;` (ajustado só na Task 18, pela API do leitor) e abre **pelo arquivo** (`launch.bookPath`), na posição inicial, tema claro, preferências padrão.
- `dart format --output=none --set-exit-if-changed .` e `flutter analyze --fatal-infos` no host (F15), depois `dart run ../../driver/bin/bench_readers.dart build --host <id>` (grava `builds/<id>.json`).
- **Se falhar com a configuração única:** registrar o log; tentar o mesmo host com o template do `flutter create` 3.50.1 (só para ele) e gravar `config: template`. Nunca patch nem fork do concorrente; nunca outro Flutter só para ele.
- **Se a falha for o crash do AOT** (`reason: dart-aot-64917`): achar o gatilho pelo log do `gen_snapshot` (função na pilha). No código do host ou do harness → contornar a forma do código, como em `benchmark/bin/bench_runner.dart`. Dentro do concorrente → **parar** e entregar à Task 12 (a regra da §17 recua a campanha inteira). Dentro de `lib/` do Galley → **parar e relatar**: a §17 manda contornar no nosso código e a §16.10 proíbe mexer em `lib/`; é decisão do usuário.
- Sem aparelho: o primeiro contato com o A13 é a Task 18.
- Commit por host: `feat(bench): host do <leitor> no comparativo` (com `builds/<id>.json` e, se houver, o `.log`).

### Task 4: Host do Galley e builds release do 3.50.1

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** não

**Files:** Create `hosts/galley/**`, `builds/galley.json`

**Interfaces:**
- Consumes: casca da Task 2; `build` da Task 1.
- `pubspec.yaml`: `galley: {path: ../../../../..}` — cinco níveis: `hosts/galley` → `hosts` → `readers` → `competitors` → `benchmark` → raiz do repo (F1; o `../../../..` do esboço da §12 do spec resolve para `benchmark/`). Conferir com `flutter pub deps` que `galley` resolve para a raiz.
- `reader_page.dart`: `EpubBook.open(launch.bookPath)`; `GalleyController(layout: GalleyLayout(mode: launch.mode == BenchMode.scroll ? ReadingMode.scroll : ReadingMode.singlePage))`; `controller.open(book)`; `GalleyReader(controller: controller, transition: PageTransitions.slide)`; `dispose` descarta o controller. Fundo da casca = fundo do tema padrão do Galley.

- [ ] **Step 1:** Criar o host pelas regras comuns.
- [ ] **Step 2:** `flutter analyze --fatal-infos` e `build --host galley`.
- [ ] **Step 3: Pré-condição da §17.** `cd example && flutter build apk --release --target-platform android-arm` e `cd benchmark/size/with_galley && flutter build apk --release --split-per-abi --target-platform android-arm` no 3.50.1. Resultado no relatório; o crash em `lib/` segue a regra comum. Esses builds podem reescrever `example/pubspec.lock` e `benchmark/size/with_galley/pubspec.lock`: restaurar os dois (`git checkout -- <arquivo>`) depois e nunca commitá-los (§16.10). Atenção: o `example/pubspec.lock` já pode estar modificado antes da task; não incluí-lo em commit nenhum.
- [ ] **Step 4: Commit** `feat(bench): host do Galley no comparativo`

### Task 5: Host do `flutter_readium` (maior risco de build)

**Modelo sugerido:** opus · **Aparelho:** não

**Files:** Create `hosts/flutter_readium/**`, `builds/flutter_readium.json`

**Interfaces:**
- `flutter_readium: 0.10.2`. `reader_page.dart`: `openPublication(launch.bookPath)` + `ReadiumReaderWidget` com `EPUBPreferences(scroll: launch.mode == BenchMode.scroll)`; tamanho de fonte pela `EPUBPreferences` quando `kFontScale != 1.0`.
- A versão do kotlin-toolkit sai de `./gradlew :app:dependencies --configuration releaseRuntimeClasspath` (em `android/`), filtrada por `org.readium.kotlin-toolkit`, gravada em `builds/flutter_readium.json` (`readiumToolkit`; o spec espera 3.4.0).
- **Renderer da WebView (emenda 2026-12-07):** `webviewRenderer: true` no `campaign.yaml`; a soma de PSS da Task 13 exige o processo do renderer atribuído ao app, senão `'sem-renderer'`.

- [ ] **Step 1:** Criar o host; conferir os requisitos do pacote (AGP 9.1.1+, Gradle 9.3.1+, Kotlin 2.3+, `compileSdk` 37+, `FlutterFragmentActivity`, desugaring) contra a configuração única.
- [ ] **Step 2:** `flutter analyze --fatal-infos` e `build --host flutter_readium`.
- [ ] **Step 3: Se não montar** (ex.: o plugin Gradle do Flutter 3.50.1 recusa a API do AGP 9): registrar; tentar a menor configuração que monte **sem mudar o Flutter** e só neste host; se nada montar, `ok: false` com o motivo "não compilou com Flutter 3.50.1".
- [ ] **Step 4:** Exportar a versão do kotlin-toolkit. **Commit** `feat(bench): host do flutter_readium no comparativo`

### Task 6: Host do `flutter_epub_viewer`

**Modelo sugerido:** sonnet · **Aparelho:** não

**Files:** Create `hosts/flutter_epub_viewer/**`, `builds/flutter_epub_viewer.json`

**Interfaces:** `flutter_epub_viewer: 2.2.1`. `EpubViewer(epubSource: EpubSource.fromFile(File(launch.bookPath)), epubController: EpubController())` — o 2.x exige o `epubController`; ele é criado e não é usado (nenhuma chamada nele); fluxo paginado (padrão) ou rolado conforme `mode` (pela configuração de exibição do pacote), nenhum controle extra na tela; `webviewRenderer: true` (emenda 2026-12-07: renderer da WebView obrigatório na soma de PSS, ausente → `'sem-renderer'`); fonte pela mesma configuração quando `kFontScale != 1.0`.

- [ ] **Step 1:** Criar o host. **Step 2:** analyze + `build --host flutter_epub_viewer`. **Step 3:** Commit `feat(bench): host do flutter_epub_viewer no comparativo`

### Task 7: Host do `epub_view`

**Modelo sugerido:** sonnet · **Aparelho:** não

**Files:** Create `hosts/epub_view/**`, `builds/epub_view.json`

**Interfaces:** `epub_view: 3.3.0`. `EpubController(document: EpubDocument.openFile(File(launch.bookPath)))` + `EpubView`; só rolagem contínua (se não compilar de fábrica, restrição transitiva `html<0.15.7`, dentro da faixa declarada, marcada `outOfTheBox`; emenda 2026-12-07): `mode: paginated` mostra a mesma vista (o driver nunca o pede, `campaign.yaml` diz `paginated: false`).

- [ ] **Step 1:** Criar o host. **Step 2:** analyze + `build --host epub_view`. **Step 3:** Commit `feat(bench): host do epub_view no comparativo`

### Task 9: Host do `cosmos_epub`

(Número 9 porque roda na onda O4; a 8 é lógica pura da O3.)

**Modelo sugerido:** sonnet · **Aparelho:** não

**Files:** Create `hosts/cosmos_epub/**`, `builds/cosmos_epub.json` (e `.log` se falhar)

**Interfaces:** `cosmos_epub: 1.0.1`. `await CosmosEpub.initialize()` dentro do fluxo de abertura (conta no tempo, §7.3) + `openLocalBook(localPath: launch.bookPath, bookId: 'bench', …)`; os demais parâmetros nos padrões do pacote.

- [ ] **Step 1:** Criar o host. **Step 2:** analyze + `build --host cosmos_epub`.
- [ ] **Step 3: Falha esperada possível** (`isar_community`, `book_progress_model.g.dart`): registrar log e motivo; o pacote sai das tabelas com "não compilou com Flutter 3.50.1 (motivo)". Nada de gerar código nem patch. **Emenda 2026-12-07:** antes de declarar falha, tentar a restrição transitiva `isar_community 3.3.2` (dentro da faixa que o pacote declara); se compilar, o host fica `outOfTheBox` com a restrição registrada em `builds/cosmos_epub.json` e em "diferenças de condição".
- [ ] **Step 4:** Commit `feat(bench): host do cosmos_epub no comparativo` (ou `docs(bench): falha de build do cosmos_epub registrada`).

---

### Task 8: Analisador de vídeo — quadros, tinta, IoU, linha do tempo e tempo até o texto

**Modelo sugerido:** opus · **Aparelho:** não

**Files:**
- Create: `driver/lib/src/analysis/{video_frames,ink,timeline,time_to_text}.dart`, `driver/test/support/frames.dart`
- Test: `driver/test/analysis/{ink,timeline,time_to_text,video_frames}_test.dart`

**Interfaces:**
- `final class GrayFrame { double tMs; int width, height; Uint8List pixels; }`; `final class Rect { int left, top, width, height; }` (do driver, sem `dart:ui`; usado também pela Task 16).
- `List<double> parseFramePts(String ffprobeCsv)`: uma linha por quadro (`best_effort_timestamp_time` em segundos) → ms.
- **`Stream<GrayFrame> extractFrames(String video, {required ProcessRunner run, required ProcessStarter start})` (F4):**
  - `run` (saída pequena, em memória) só para o `ffprobe`: dimensões (`-show_entries stream=width,height`) e tempos (`-select_streams v -show_entries frame=best_effort_timestamp_time -of csv=p=0`);
  - `start` para o `ffmpeg -i <v> -vf format=gray -fps_mode passthrough -f rawvideo -`: os bytes chegam pelo `stdout` (`Stream<List<int>>`) e são cortados em quadros de `w × h` à medida que chegam, com um buffer que guarda no máximo um quadro incompleto; cada quadro é emitido (gerador `async*`) e só então o próximo é lido, então a memória fica limitada a poucos quadros, nunca o vídeo inteiro (45 s esparsos podem passar de 1 GB em cinza cru). O `stderr` é drenado em paralelo;
  - nº de quadros ≠ nº de tempos, sobra de bytes que não fecha um quadro, ou saída ≠ 0 do `ffmpeg` → `StateError`. **Quadros esparsos:** o `screenrecord` só emite quadro quando a tela muda; o analisador nunca supõe cadência fixa, e um intervalo sem quadro significa "tela igual ao último quadro".
- `InkMask inkMask(GrayFrame f, Rect roi, {required int luminanceThreshold, List<Rect> exclude = const []})` (bitset); `double inkFraction(InkMask m)`; `double iou(InkMask a, InkMask b)` — as duas vazias → 1,0; uma vazia → 0,0. `Uint16List rowProfile(InkMask m)` (tinta por linha, para a Task 10).
- `double meanAbsDiff(GrayFrame a, GrayFrame b, Rect region, {List<Rect> exclude})`.
- **[substituído pelo método de 2026-12-07]** ~~**Toque (I7):** `final class TouchSignature { int lumMin, lumMax; int minPixels; }` e `bool touchPresent(GrayFrame f, Rect box, TouchSignature s)` — pixels da **caixa** com luminância em `[lumMin, lumMax]` ≥ `minPixels`. A caixa é pequena, `±touchBoxHalfPx` em volta de um ponto conhecido do script (ponto de sincronia, botão "Abrir", início e fim do swipe), nunca a faixa inteira (texto antisserrilhado deslizando dentro da faixa não pode disparar). A assinatura é aprendida na Task 18 sobre fundo liso (tela `blank` do `baseline`) e vale sempre sobre fundo liso; `touchOverText` (Task 18) diz se ela também separa o círculo do texto.~~ **Relógio do vídeo (Winscope):** `final class VideoClock { int? realToElapsedNs; List<int> boottimeNs; }` e `VideoClock parseWinscope(Uint8List mp4, {required int frameCount})` — procura a assinatura `#VV1NSC0PET1ME2#` (v2: `u32` versão = 2, `i64` offset REALTIME − BOOTTIME, `u32 n`, `n × u64` BOOTTIME em ns) e, se só houver `#VV1NSC0PET1ME!#` (v1: `u32 n` + `n × u64` BOOTTIME em µs), converte para ns com `realToElapsedNs` nulo; ausente → `StateError('sem-winscope')`; `n != frameCount` → `StateError('winscope-quadros')`. `double videoMs(int boottimeNs)` = `(boottimeNs − boottimeNs[0]) / 1e6`; `int realToBoottimeNs(int realNs)` = `realNs − realToElapsedNs`. Confere `tMs[i] ≈ videoMs(boottimeNs[i])` (±1 ms), senão `StateError`. O instante dos toques não sai do vídeo: vem do Perfetto `input` (Task 11, `InjectedTouch`).
- **[substituído pelo método de 2026-12-07]** ~~`AnalysisGeometry` (`roi`, `bars: List<Rect>`, `band: Rect?`, `touchBoxes: Map<String, Rect>` com as chaves `sync`, `button`, `gestureStart`, `gestureEnd`) vem do `calibration.json` (Task 18).~~ `AnalysisGeometry` (`roi`, `bars: List<Rect>`, `band: Rect?`) vem do `calibration.json` (Task 18); sem `touchBoxes`.
- **[substituído pelo método de 2026-12-07]** ~~**`FrameSummary`** (`tMs`, `changed` em relação ao anterior, `changedOutsideBars`, **`changedOutsideBand`** = mudou na ROI fora de `geometry.band` (com `band == null`, igual a "mudou na ROI"; usado pelo `responseMs` da Task 10, F7), `InkMask ink`, `Set<String> touchIn` = chaves de `touchBoxes` com toque) e **`Future<List<FrameSummary>> summarizeFrames(Stream<GrayFrame>, AnalysisGeometry g, Thresholds t, {TouchSignature? touch})`** — passada única sobre o fluxo, guarda só o quadro anterior e as máscaras; sem assinatura, `touchIn` fica vazio.~~ **`FrameSummary`** (`tMs`, `changed` em relação ao anterior, `changedOutsideBars`, **`changedOutsideBand`** = mudou na ROI fora de `geometry.band` (com `band == null`, igual a "mudou na ROI"; usado pelo `responseMs` da Task 10, F7), `InkMask ink`) e **`Future<List<FrameSummary>> summarizeFrames(Stream<GrayFrame>, AnalysisGeometry g, Thresholds t)`** — passada única sobre o fluxo, guarda só o quadro anterior e as máscaras; sem `touchIn` nem assinatura.
- **Linha do tempo (C2), `timeline.dart`:**
  - `final class TimelineEvent { String name; int deviceNs; }` — instante do relógio do aparelho gravado pelo driver antes de cada ação (`amStart`, `meminfo`, `back`, `warmPress`, `gesture-<i>`, `stop`; Tasks 16 e 17);
  - **[substituído pelo método de 2026-12-07]** ~~`final class VideoTimeline { List<TimelineEvent> events; double offsetMs; double toVideoMs(String name); }` — `offsetMs` converte o relógio do aparelho no tempo do vídeo;~~ `final class VideoTimeline { List<TimelineEvent> events; VideoClock clock; double toVideoMs(String name); }` — `toVideoMs` = `clock.videoMs(clock.realToBoottimeNs(evento.deviceNs))`; sem `offsetMs`.
  - **[substituído pelo método de 2026-12-07]** ~~`VideoTimeline alignTimeline(List<TimelineEvent> events, List<FrameSummary> fs)`: o primeiro quadro com `'sync'` em `touchIn` corresponde ao evento `sync`; `offsetMs = quadro.tMs − sync.deviceNs / 1e6`; sem esse quadro → `StateError('sem-sincronia')` (execução inválida na Task 17). A incerteza do alinhamento é de ±1 quadro mais a latência de injeção do `input`, igual para todos; ela só posiciona os limites dos segmentos, nunca entra numa medida (as medidas são de quadro a quadro).~~ `VideoTimeline buildTimeline(List<TimelineEvent> events, VideoClock clock)` — sem toque de sincronia, sem `syncAfter`, sem alinhamento por intervalo de offset, e sem o `StateError('sem-sincronia')`; a falha agora é a do `parseWinscope` (`'sem-winscope'`). A conversão é exata (µs); a incerteza que sobra é a latência do `date` anterior ao `input` (62–82 ms), que só posiciona os limites dos segmentos e nunca entra numa medida (as medidas partem do `down` do Perfetto `input`).
  - `final class Segment { double startMs, endMs; }` e `Segment segmentBetween(VideoTimeline tl, String startEvent, String endEvent)` (`startMs` = evento de início − 1 quadro; `endMs` = evento seguinte).
- **`OpenTiming measureOpen(List<FrameSummary> fs, {required OpenKind kind, required Segment segment, required Thresholds t, InkMask? reference})`** → `(startMs, firstInkMs?, textStableMs?, valid, invalidReason?)`. Só olha quadros com `tMs` em `[segment.startMs, segment.endMs)`:
  - **[substituído pelo método de 2026-12-07]** ~~início: `cold` → primeiro quadro do segmento com `changedOutsideBars` (o segmento começa no `amStart`, então um widget do launcher que mude antes não conta; a Task 16 exige tela inicial estática); `warm` → primeiro quadro com `'button'` em `touchIn`;~~ início: `cold` → primeiro quadro do segmento com `changedOutsideBars` (o segmento começa no `amStart`, então um widget do launcher que mude antes não conta; a Task 16 exige tela inicial estática); `warm` → o **`down` do toque em "Abrir"** (`warmDownMs`, do Perfetto `input` convertido ao tempo do vídeo; parâmetro de `measureOpen`, no lugar da caixa `'button'`).
  - quadro final estável = o último quadro do segmento, **válido só se `segment.endMs − t(última mudança na ROI) ≥ stableHoldMs`** (sem quadros nesse intervalo = sem mudança); senão inválida `'sem-quadro-estavel'`;
  - `text-stable` = primeiro quadro depois do início com `iou(quadro, final) ≥ iouStable`; `first-ink` = primeiro com `inkFraction > inkFraction`; resultados em ms relativos ao início;
  - `reference` dada e `iou(final, reference) < iouReference` → inválida `'pagina-errada'`.
  - Assinatura (emenda 2026-12-07): `OpenTiming measureOpen(List<FrameSummary> fs, {required OpenKind kind, required Segment segment, required Thresholds t, double? warmDownMs, InkMask? reference})`; `kind == warm` sem `warmDownMs` → `StateError('sem-toque')`.
- `KnownDelayCheck evaluateKnownDelay(List<double> measuredMs, {double expectedMs = 500, double frameMs = 16.67})` → `(constantMs = mediana − 500, spreadMs = max − min, spreadFrames = round(spreadMs / frameMs), ok = spreadFrames ≤ 1)` — regra em quadros, porque o espalhamento de um quadro mede 16,6–16,8 ms conforme o arredondamento dos `pts` (I8).
- `String framesCsv(List<FrameSummary> fs, InkMask finalMask)` → `t_ms,changed,ink_fraction,iou_final,touch` (o `frames/<run_id>.csv` da §13).

- [ ] **Step 1: Testes que falham** (quadros sintéticos 54 × 120 com ROI no meio, **esparsos**: um quadro só quando a tela muda, como o `screenrecord`):
  - `parseFramePts('0.000000\n0.016667\n')` → `[0.0, 16.667]`;
  - `iou` de máscaras iguais 1,0; disjuntas 0,0; vazia × vazia 1,0;
  - **[substituído pelo método de 2026-12-07]** ~~`alignTimeline`: quadro com o círculo na caixa `sync` em 200 ms e evento `sync` em `deviceNs = 5.000.000.000` → `offsetMs == 200 − 5000`, `toVideoMs('amStart')` com `amStart` 0,8 s depois → 1000; sem quadro de toque → `StateError` com `sem-sincronia`;~~ `parseWinscope` com um MP4 sintético montado no teste (trilha `mett` com `#VV1NSC0PET1ME2#`, offset 1.000, 3 BOOTTIME 5.000.000.000 / 5.016.667.000 / 5.050.000.000 ns) → `videoMs` `[0, 16.667, 50]`; `n` diferente do nº de quadros → `StateError` com `winscope-quadros`; sem trilha → `sem-winscope`; v1 em µs → mesmos `videoMs`; `buildTimeline`: evento `amStart` com `deviceNs` = `1.000.000.000 + 5.000.000.000` e offset 1.000.000.000 → `toVideoMs('amStart') == 1000`.
  - **abertura fria esparsa:** quadros em 0 (tela inicial), 200 e 300 (movimento da tela inicial antes do `amStart`), 1.100 (janela), 1.200 (spinner pequeno), 1.400 (texto provisório com outra máscara), 1.600 (texto final) e **nenhum depois**; segmento `[amStart = 1000, back = 9000)` → `startMs 1100`, `firstInkMs 100` (spinner > 0,5%), `textStableMs 500`, `valid true`;
  - a mesma com `back` em 4.000 (2.400 ms parados < 3.000) → `valid false`, `'sem-quadro-estavel'`;
  - a mesma sem `back`, segmento até `stop = 5600` e nenhum quadro entre 1.600 e 5.600 → `valid true` (a ausência de quadros conta como parada);
  - **dois segmentos no mesmo vídeo:** depois do `back` em 9.000, quadro em 9.100 (casca), `warmDownMs = 10017`, quadro de reação em 10.100, texto final em 10.400, `stop` em 16.000 → quente `startMs 10017`, `textStableMs 383`; a fria continua com `textStableMs 500` (o final da fria é o quadro de 1.600, não o da quente);
  - mudança fora das barras em 600 ms (antes do `amStart`) não é o início frio; mudança só dentro das barras também não;
  - `summarizeFrames` com `band` definida: quadro que muda só dentro da faixa → `changed true`, `changedOutsideBand false`; que muda na ROI fora da faixa → `changedOutsideBand true`;
  - `extractFrames` com `ProcessStarter` falso cujo `stdout` entrega 3 quadros de 54 × 120 em pedaços desalinhados (2,5 quadros, depois 0,5) → 3 `GrayFrame` com os bytes e os `tMs` certos; 3 tempos e 2,5 quadros de bytes → `StateError`;
  - `reference` com outro texto → `'pagina-errada'`;
  - **[substituído pelo método de 2026-12-07]** ~~`touchPresent`: caixa com 200 pixels cinza-médios e `minPixels: 150` → `true`; caixa com texto preto → `false`; texto cinza antisserrilhado fora da caixa (dentro da faixa) → `false`;~~ (`touchPresent` e a assinatura do toque foram removidos.) `measureOpen` quente com `warmDownMs 10017` e `kind: warm` sem `warmDownMs` → `StateError` com `sem-toque`.
  - `evaluateKnownDelay([530, 531, 530, 547, 530, 530, 531, 530, 530, 530])` → `constantMs 30`, `spreadMs 17`, `spreadFrames 1`, `ok true`; trocando o 547 por 546 → `ok true`; trocando por 564 (34 ms, 2 quadros) → `ok false`.
  - `video_frames_test` (tag `tools`): `ffmpeg -f lavfi -i color=white:s=540x1204:r=60:d=2,drawbox=…:enable='gte(t,0.5)'` com `mpdecimate` e `-fps_mode vfr` gera um vídeo **esparso**; o pipeline acha a primeira mudança a 500 ms ± 16,7 ms e lê menos quadros que 2 s × 60.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS + format/analyze.
- [ ] **Step 5: Commit** `feat(bench): analisador de vídeo do tempo até o texto`

---

### Task 10: Viradas e rolagem por vídeo

**Modelo sugerido:** opus · **Aparelho:** não

**Files:**
- Create: `driver/lib/src/analysis/gestures_video.dart`
- Test: `driver/test/analysis/gestures_video_test.dart`

**Interfaces:**
- Consumes: `FrameSummary`, `InkMask`, `iou`, `rowProfile`, `VideoTimeline`, `Thresholds` (Task 8).
- **[substituído pelo método de 2026-12-07]** ~~**`List<GestureTiming> measureGestures(List<FrameSummary> fs, {required List<double> gestureEventsMs, required int expectedGestures, required Thresholds t, required bool vertical, required double scriptedDurationMs, required bool touchOverText})`** (`expectedGestures`: a Task 17 passa `gesturesPerSequence`, F7) — os gestos vêm da linha do tempo (`gesture-<i>` gravados pelo `gestures.sh`, convertidos por `VideoTimeline`); a janela do gesto *i* vai do seu evento ao evento seguinte (ou ao `stop`). Por gesto:~~ **`GestureSet measureGestures(List<FrameSummary> fs, {required List<InjectedTouch> touches, required VideoClock clock, required int expectedGestures, required Thresholds t, required bool vertical})`** — `GestureSet` = `gestures: List<GestureTiming>` e `lostFraction`. Os gestos vêm do Perfetto `input` (`InjectedTouch(downNs, upNs)` em BOOTTIME, Task 11), convertidos ao tempo do vídeo por `clock.videoMs`; a janela do gesto *i* vai do seu `down` ao `down` seguinte (ou ao fim da gravação). Gesto sem toque achado no trace, ou com outro evento na janela, vira `lost: true` com `lostReason` e fica fora das medianas; a execução só é inválida (`'gestos-perdidos'`, Task 17) se `lostFraction > maxLostGestureFraction` (0,1). Sem `touchOverText`, sem `StateError('toque-nao-visto')` e sem `StateError('gestos: n de N')`.
  - **[substituído pelo método de 2026-12-07]** ~~`downMs`: primeiro quadro com `'gestureStart'` em `touchIn` em `[evento − 1 quadro, evento + 100 ms]`; com `touchOverText: false`, `downMs = evento` e `downFromTimeline = true`;~~ `downMs` = `clock.videoMs(touch.downNs)`; `upMs` = `clock.videoMs(touch.upNs)` (sempre do trace, sem `downFromTimeline`/`upFromScript`).
  - **[substituído pelo método de 2026-12-07]** ~~`responseMs`: primeiro quadro com `changedOutsideBand` (Task 8) depois do `down`, menos `down`; **com `touchOverText: false` fica `null`** e `responseSource = 'perfetto'` (o `turn-response` sai do `analyzeGesture` da Task 11, do `deliverInputEvent` à primeira apresentação da camada de conteúdo; desvio registrado no relatório);~~ `responseMs`: primeiro quadro com `changedOutsideBand` (Task 8) depois do `down`, menos `down`; sempre pelo vídeo (sem `responseSource` e sem reserva pelo Perfetto).
  - **[substituído pelo método de 2026-12-07]** ~~`upMs`: primeiro quadro sem `'gestureEnd'` em `touchIn` depois de um quadro com ele; sem esse par, `up = down + scriptedDurationMs` e `upFromScript = true`;~~ (ver `downMs` acima.)
  - **[substituído pelo método de 2026-12-07]** ~~`settleMs` (último `changed` antes de `settleQuietMs` parados, menos `up`; quadros ausentes contam como parados), `videoDropped` (na janela resposta → assentamento, `Σ round(Δ/vsync) − 1` para `Δ > dropFactor × vsync`), `scrollPx?` (vertical: soma dos deslocamentos entre quadros consecutivos, cada um pelo melhor deslocamento do `rowProfile` em ±200 px);~~ `settleMs` (último `changed` antes de `settleQuietMs` parados, menos `up`; quadros ausentes contam como parados), **censurado à direita** (`settleCensored: true`, valor = o medido até o fim da janela) quando não há 300 ms parados antes do `down` seguinte ou do fim da gravação, em vez de invalidar a execução; `videoDropped` (do `down` ao fim do assentamento, `Σ round(Δ/vsync) − 1` para `Δ > dropFactor × vsync`; paradas dentro da janela contam como perdidas), `scrollPx?` (vertical: soma dos deslocamentos entre quadros consecutivos, cada um pelo melhor deslocamento do `rowProfile` em ±200 px);
  - **[substituído pelo método de 2026-12-07]** ~~com `touchOverText: true` e toque não visto num gesto → `StateError('toque-nao-visto: i')`; `gestureEventsMs.length != expectedGestures` → `StateError('gestos: <n> de <expectedGestures>')` (a execução fica inválida na Task 17).~~ (removido: ver `GestureSet`/`lostFraction` acima.)
- `bool finalPageMatches(InkMask last, InkMask reference, Thresholds t)` (`iou ≥ iouReference`; virada perdida ou dupla).

- [ ] **Step 1: Testes que falham** (sintéticos, esparsos; `expectedGestures: 3` salvo onde dito):
  - **[substituído pelo método de 2026-12-07]** ~~3 viradas com eventos em 0/1.500/3.000 ms, círculo na caixa `gestureStart` a +17 ms, conteúdo deslizando 10 quadros a partir de +50 ms, círculo na caixa `gestureEnd` até +167 ms → `responseMs ≈ 33`, `settleMs` = fim do deslize − `up`, `videoDropped 0`;~~ 3 viradas com `InjectedTouch` `down` em 0/1.500/3.000 ms (`up` +150), conteúdo deslizando 10 quadros a partir de +50 ms → `responseMs ≈ 50 − 0`, `settleMs` = fim do deslize − `up`, `videoDropped 0`, `lostFraction 0`;
  - a mesma com um buraco de 50 ms no meio da animação → `videoDropped 2` naquele gesto (a parada dentro da janela conta);
  - **[substituído pelo método de 2026-12-07]** ~~`touchOverText: false` e nenhum `touchIn` → não lança; `downMs == evento`, `responseMs == null`, `responseSource == 'perfetto'`, `upMs == downMs + 150`, `upFromScript`;~~ 2º gesto sem `InjectedTouch` → `lost: true`, `lostFraction 1/3` (> 0,1: a Task 17 marca a execução inválida), as medianas só com os gestos 1 e 3; com 1 gesto perdido em 30 (≈ 0,033) a execução segue válida.
  - **[substituído pelo método de 2026-12-07]** ~~`touchOverText: true` e o círculo ausente no 2º gesto → `StateError` com `toque-nao-visto: 2`;~~ animação ainda em curso quando o gesto seguinte começa → `settleCensored true`, execução válida.
  - rolagem: perfil deslocado 40 px por quadro em 5 quadros → `scrollPx == 200`;
  - mudança só dentro da faixa a +20 ms e fora dela a +50 ms → `responseMs` conta a de +50;
  - **[substituído pelo método de 2026-12-07]** ~~2 eventos com `expectedGestures: 3` → `StateError` com `gestos: 2 de 3`.~~ 2 toques para `expectedGestures: 3` → 1 gesto `lost`, sem exceção.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(bench): latência de virada e rolagem medida no vídeo`

---

### Task 11: Perfetto — configurações, consultas e quadros perdidos por apresentação

**Modelo sugerido:** opus · **Aparelho:** não (a validação com trace real é na Task 18)

**Files:**
- Create: `perfetto/{reading,open}.pbtxt`, `perfetto/{layers,buffer_tx,input,markers,cpu,clock}.sql`, `driver/lib/src/analysis/{presentations,cpu,trace_processor}.dart`
- Modify: `campaign.yaml` (`tools.traceProcessorVersion`/`Sha256`)
- Test: `driver/test/analysis/{presentations,cpu,trace_processor}_test.dart`, fixtures `test/fixtures/perfetto/*.csv`

**Interfaces:**
- `reading.pbtxt`: `android.surfaceflinger.frametimeline`; `linux.ftrace` com `sched/sched_switch`, `sched/sched_wakeup`, `power/cpu_frequency`, `power/cpu_idle`, `ftrace/print`; atrace `gfx view input webview am`; `linux.process_stats` com `scan_all_processes_on_start`; buffer e duração a critério (cabem 30 gestos × 1,5 s + 10 s). `open.pbtxt`: o mesmo sem frametimeline obrigatória, para a CPU da abertura.
- SQL (saída CSV do `trace_processor_shell -q`):
  - `layers.sql` → `ts + dur AS present_ts, layer_name, present_type, jank_type` de `actual_frame_timeline_slice` com `layer_name LIKE '%' || $pkg || '%'` e `present_type != 'Dropped Frame'` (o `ts` da fatia é o início do trabalho; a apresentação é `ts + dur`; quadro descartado não chegou à tela) (I6);
  - **`buffer_tx.sql` (plano B, I6)** → `present_ts, layer_name` a partir do contador `BufferTX - <camada>` do SurfaceFlinger (cada incremento = um buffer entregue à camada) ou, se ele faltar, das fatias `latchBuffer` da thread principal do SurfaceFlinger com o nome da camada; mesma saída que o `layers.sql`, para a mesma regra de intervalos. Necessário porque a `SurfaceView` do Flutter não manda `FrameTimelineInfo` e pode não aparecer (ou aparecer mal) no FrameTimeline;
  - `input.sql` → `ts` das fatias `deliverInputEvent` das threads dos processos do pacote;
  - `markers.sql` → `ts, dur, name` das fatias `gesture-%`; `clock.sql` → `clock_snapshot` (plano B quando o `trace_marker` é negado);
  - **Toque injetado (emenda 2026-12-07):** `perfetto/input.pbtxt` (só atrace `input`, buffer pequeno, ~180 KB por 30 s; gravado com toda execução de vídeo) e `perfetto/touches.sql` → `ts, action` das fatias `interceptMotionBeforeQueueing` (ou da subida do contador `iq` do InputDispatcher, system_server) para DOWN e UP, em BOOTTIME. `final class InjectedTouch { int downNs, upNs; }` e `List<InjectedTouch> parseInjectedTouches(String csv)` (pareia cada DOWN com o UP seguinte; DOWN sem UP → ignorado e contado); `clock.sql` passa a ser só conferência do `clock_snapshot` contra o `realToElapsedTimeOffsetNanos` da trilha Winscope (< 1 µs na sonda).
  - `cpu.sql` → por `upid`: soma de `dur` das fatias de `sched` com `utid` do processo, e residência por frequência; também o fim da abertura tirado do próprio trace (última apresentação da camada de conteúdo antes de 1 s sem apresentação), para a CPU do cenário B.
  - O nome do pacote entra por substituição de texto antes de rodar (`$pkg`), escapado.
- `enum JankSource { frameTimeline, bufferTx }` (escolhido por leitor na Task 18 e gravado em `calibration.json` como `jankSource`).
- `final class Presentation { int presentTsNs; String layer; String? jankType; }`; `List<Presentation> parsePresentations(String csv, {required JankSource source})`.
- **`GestureJank analyzeGesture(List<Presentation> ps, {required int inputTsNs, int? nextInputTsNs, required Thresholds t})`**: camada de conteúdo = a de mais apresentações entre `inputTs` e `nextInputTs`; janela = **(emenda 2026-12-07, substituído por decisão: antes, até a última antes de um intervalo ≥ `animationGapMs`)** do `down` do toque até o fim do assentamento medido pelo vídeo (`settleEndNs`; em D/E-perfetto, `animationMs` do leitor medido no vídeo, Task 17), paradas de apresentação dentro da janela contam como quadros perdidos; `dropped = Σ round(Δ/vsync) − 1` para `Δ > dropFactor × vsync`; `intervalsMs`; `jankTypes` (contagem por tipo, `null` excluído); `contentLayer`; **`presented`** (apresentações na janela), **`expected`** (`round(duração da janela / vsync) + 1`), **`animationMs`** (duração da janela) (I5); **`responseMs`** (primeira apresentação da camada de conteúdo − `inputTs`, o `turn-response` de reserva da Task 10).
- **`SequenceJank summarizeJank(List<GestureJank> gs)`** → `droppedMedian`, `droppedSum`, `fractionWithDrop`, `p50`, `p90`, `p99`, `max` dos intervalos, `presentedMedian`, `expectedMedian`, `animationMsMedian`, `responseMsMedian`, `contentLayers` (camada → nº de gestos).
- **`bool jankComparable(SequenceJank s, Thresholds t)`** → `s.expectedMedian ≥ t.minAnimationFrames` (I5: quem troca a página sem animação apresenta 1–2 quadros por gesto e, por definição, não "perde" quadro; a comparação de quadros perdidos só vale entre leitores com janela de animação comparável).
- **Cola entre gestos e entradas (F17):** `List<Marker> parseMarkers(String csv)` (`tsNs`, `durNs`, `name` do `markers.sql`) e `List<int> parseInputs(String csv)` (`input.sql`, um `deliverInputEvent` por evento, vários MOVE por gesto); **`List<GestureInput> firstInputPerGesture(List<int> gestureStartNs, List<int> inputTsNs)`** → por gesto *i*, `(inputTsNs, nextInputTsNs?)` = primeira entrada em `[início_i, início_{i+1})` e a primeira do gesto seguinte (`null` no último). `gestureStartNs` vem dos marcadores `gesture-<i>` ou, com o `trace_marker` negado, dos `TimelineEvent` convertidos pelo `clock.sql`; gesto sem entrada na janela → `StateError('sem-entrada: <i>')`. É o que a Task 17 passa a `analyzeGesture`.
- `bool crossCheckDiverges(List<int> video, List<int> perfetto)` → `|mediana(video) − mediana(perfetto)| > 1`.
- `cpu.dart`: `Map<int, double> parseCpuMs(String csv)` e `ProcTimes parseProcStat(String stat)` (`utime + stime` em ticks, campos 14 e 15 depois do `)` do nome, que pode ter espaços).
- **`trace_processor.dart` (F16):** `Future<File> ensureTraceProcessor(ToolsSpec s, Directory cache)` e `Future<String> query(File tp, File trace, String sql, {required ProcessRunner run})`.
  - Origem fixada: o zip da release do Perfetto no GitHub, `https://github.com/google/perfetto/releases/download/<versão>/linux-amd64.zip`, que traz `trace_processor_shell` já compilado (o `get.perfetto.dev/trace_processor` é um script lançador, não o binário). Valor inicial: **`v59.1`** (release estável mais recente em 2026-12-04), zip com `sha256` `7deb8c2572c6ae7ec80cd719d388041079827b0c44a1659694d5d88faa4f501e` (o `digest` publicado pelo GitHub para o asset).
  - `ensureTraceProcessor`: se `cache/trace_processor_shell-<versão>` existe e o `sha256` bate com `traceProcessorSha256`, usa; senão baixa o zip de `traceProcessorUrl`, confere `traceProcessorZipSha256`, extrai `trace_processor_shell` (caminho dentro do zip conferido na hora), confere `traceProcessorSha256`, marca executável. Qualquer `sha256` divergente → `StateError`, nada fica no cache.
  - O `cache` é `.tools/` do harness (no `.gitignore` da Task 1).

- [ ] **Step 1: Testes que falham** (fixtures CSV sintéticas):
  - apresentações a cada 16,67 ms por 300 ms numa camada `SurfaceView[online.eduardoalves.galleybench.galley…]` e 2 numa outra → conteúdo = a primeira, `dropped 0`, `presented 19`, `expected 19`, `animationMs ≈ 300`;
  - com um intervalo de 50 ms → `dropped 2`; com 25 ms (1,5×) → `0`; 26 ms → `1`;
  - apresentação 250 ms depois da última → fora da janela;
  - fixture do `layers.sql` com `ts`/`dur` → `presentTsNs == ts + dur`; linha `Dropped Frame` fica de fora;
  - fixture do `buffer_tx.sql` com os mesmos instantes → `analyzeGesture` dá o mesmo `dropped`, `presented` e `contentLayer` que a do FrameTimeline;
  - leitor sem animação: 2 apresentações por gesto, 33 ms entre elas → `presented 2`, `expected 3`, `jankComparable false`;
  - **janela até o assentamento (emenda 2026-12-07):** 8 apresentações a cada 16,67 ms, um intervalo de 100 ms e mais 5 apresentações, `settleEndNs` no fim → `dropped 5` (a parada dentro da janela conta, em vez de fechar a janela); `parseInjectedTouches` de fixture com 3 DOWN/UP → 3 `InjectedTouch`, e DOWN sem UP ignorado.
  - `responseMs` = primeira apresentação − `inputTs`;
  - `summarizeJank` de `dropped [0, 2, 0, 1]` → mediana `0.5`, soma 3, fração 0,5;
  - `crossCheckDiverges([0,0,1], [2,2,3])` → `true`;
  - `parseProcStat` com nome `(Thread (x) y)` → `utime + stime` certos;
  - `firstInputPerGesture` com 3 gestos × 9 MOVE → 3 pares, cada um com o 1º MOVE do gesto e o 1º do seguinte, `nextInputTsNs == null` no último; gesto sem entrada → `StateError` com `sem-entrada: 1`;
  - `ensureTraceProcessor` com zip local (servido por arquivo no teste) e `sha256` do zip errado → `StateError` e cache vazio; zip certo e `sha256` do binário errado → `StateError`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Com rede**, conferir a origem antes de fixar: `gh api repos/google/perfetto/releases/latest` (ou a página da release) confirma a versão e o `digest` do `linux-amd64.zip`; baixar, conferir o `sha256` do zip contra o publicado, extrair, calcular o `sha256` do `trace_processor_shell` e rodar `trace_processor_shell --version`. Gravar em `campaign.yaml` (`tools`) a versão, a URL, os dois `sha256`; se houver release estável mais nova que a `v59.1`, usar a mais nova e registrar a troca no relatório da task.
- [ ] **Step 4:** PASS; teste `tools`: `trace_processor_shell` roda `layers.sql` sobre um trace mínimo gerado no teste (ou pula sem o binário).
- [ ] **Step 5: Commit** `feat(bench): Perfetto e quadros perdidos pelo SurfaceFlinger`

---

### Task 12: Consolidação dos builds e decisão de toolchain

**Modelo sugerido:** opus (o coordenador participa) · **Aparelho:** não

**Files:**
- Create: `builds/toolchain.json`
- Modify: `campaign.yaml` (`enabled: false` + `disabledReason` nos leitores que não compilaram; `config: template` por host), `builds/*.json`

**Interfaces:**
- Consumes: `builds/<id>.json` das Tasks 2, 4–7 e 9.
- Produces: `builds/toolchain.json` = `{flutter, dart, decision: '3.50.1' | '3.47.5', reason, hosts: {id: unified|template|failed}}`, lido pelo `campaign.json` (Task 19) e pelo relatório (Task 15).

- [ ] **Step 1:** `build --all` do zero (`flutter clean` em cada host) no toolchain atual; os 6 `builds/*.json` são reescritos pelo mesmo comando, na mesma máquina.
- [ ] **Step 2: Regra da §17, aplicada sem escolha.**
  - Nenhum `dart-aot-64917` dentro de concorrente → `decision: '3.50.1'`.
  - Gatilho dentro de concorrente → **a campanha inteira** vai para o Flutter 3.47.5 do CI: instalar ao lado (`git clone --branch 3.47.5 https://github.com/flutter/flutter ~/develop/flutter-3.47.5`), refazer **todos** os hosts com ele (`PATH` apontando para esse SDK), `flutter_readium` e quem mais não compilar ali registrados como falha de build. O coordenador avisa o usuário antes de reconstruir (custo de tempo), mas a regra decide.
- [ ] **Step 3:** Hosts que só montaram com o template ficam `config: template` e entram na tabela "diferenças de condição"; hosts que falharam **ficam** em `campaign.yaml` com `enabled: false` e `disabledReason` (ex.: "não compilou com Flutter 3.50.1 (isar_community)") — nunca removidos, para o teste da Task 1 (5 leitores) continuar valendo e o relatório mostrar a linha "falhou"/"não se aplica" (F9). O agendador da Task 17 os pula. Rodar o `dart test` do driver depois da edição.
- [ ] **Step 4:** Se sobrar menos de dois leitores além do Galley, **parar** e levar ao usuário (o comparativo perde o sentido como está).
- [ ] **Step 5: Commit** `docs(bench): builds consolidados e toolchain da campanha`

---

### Task 13: Memória (PSS) e tamanho do APK

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** não (fixtures reais entram na Task 18)

**Files:**
- Create: `driver/lib/src/analysis/{meminfo,app_processes,apk_size}.dart`
- Test: `driver/test/analysis/{meminfo,app_processes,apk_size}_test.dart`, fixtures `test/fixtures/dumpsys/*.txt`

**Interfaces:**
- `MemInfo parseMeminfo(String dumpsys)` → `(totalPssKb, totalSwapPssKb, graphicsKb, glMtrackKb, nativeHeapKb)`; aceita a linha `TOTAL PSS: … TOTAL SWAP PSS: …` do Android 14 e o `App Summary`; campo ausente → `FormatException` com o nome.
- **[substituído por decisão de 2026-12-07]** ~~`int pssPlusSwapKb(MemInfo m)` (= `totalPss + totalSwapPss`, o valor principal).~~ `int totalPssKb(MemInfo m)` (= `totalPss`, o valor principal: o `TOTAL PSS` do Android já inclui o Swap PSS; `totalSwapPssKb` fica nos dados, nunca somado). Emenda 2026-12-07.
- `Set<int> appPids({required String package, required String ps, required String activityProcesses, required String services})`: os processos do pacote (`<pkg>` e `<pkg>:*`) **mais** os isolados (`u0_i*`, ex.: `com.google.android.webview:sandboxed_process*`) cujo serviço tem como cliente um pid do app (ligação lida de `dumpsys activity services`/`processes`; a forma exata sai da fixture real da Task 18, mantida a regra de somar).
- **Renderer da WebView (emenda 2026-12-07):** `appPids` recebe `requireRenderer` (`true` para os leitores com `webviewRenderer`); se nenhum isolado estiver ligado ao app → `StateError('sem-renderer')` (execução inválida na Task 17).
- `AppMemory sumApp(Map<int, MemInfo> byPid, {required Set<int> expectedPids})` → total e por processo (para `runs/<run_id>.json`); as chaves de `byPid` diferentes de `expectedPids` (os `appPids` lidos no começo da execução) → `StateError('pid-mudou')`: o PSS nunca soma processos de execuções diferentes (Review Focus 2).
- `ApkSize measureApk(File apk)` → `(fileBytes, libBytes /* lib/armeabi-v7a/ */, dexBytes /* classes*.dex */, assetsBytes)` pelo diretório central (tamanho comprimido de cada entrada), e `int? parseDownloadSize(String apkanalyzerOut)` (`apkanalyzer apk download-size`).
- `Map<String, int> apkDeltas(Map<String, ApkSize> byHost)` contra `baseline`.

- [ ] **Step 1: Testes que falham:**
  - **[substituído por decisão de 2026-12-07]** ~~fixture escrita à mão no formato do Android 14: `totalPssKb 123456`, `totalSwapPssKb 2048` → `pssPlusSwapKb 125504`; `Graphics`, `GL mtrack`, `Native Heap` lidos;~~ fixture escrita à mão no formato do Android 14: `totalPssKb 123456`, `totalSwapPssKb 2048` → `totalPssKb 123456` (o swap não entra na soma); `Graphics`, `GL mtrack`, `Native Heap` lidos;
  - `appPids`: o app 1234, `:sandboxed` próprio 1240, renderer isolado 2001 ligado a 1234 e outro isolado 2002 ligado a outro app → `{1234, 1240, 2001}`;
  - `sumApp` com `byPid {1234, 2001}` e `expectedPids {1234, 2001}` → soma certa; com `byPid {1234, 2077}` (renderer reiniciado) → `StateError` com `pid-mudou`;
  - `appPids` com `requireRenderer: true` e nenhum renderer ligado ao app → `StateError` com `sem-renderer`;
  - `measureApk` de um zip montado no teste com `lib/armeabi-v7a/libapp.so`, `classes.dex`, `classes2.dex`, `assets/x` → somas certas;
  - `apkDeltas` sem `baseline` → `StateError`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(bench): PSS somado por app e tamanho do APK`

---

### Task 14: Estatística, margem clara e afirmações permitidas

**Modelo sugerido:** opus · **Aparelho:** não

**Files:**
- Create: `driver/lib/src/stats/{comparison,claims}.dart`
- Test: `driver/test/stats/{comparison,claims}_test.dart`

**Interfaces:**
- Consumes: `bootstrapMedianRatio(base, head, {resamples, seed})` de `package:galley_benchmark/src/modes/stats.dart` (`// ignore_for_file: implementation_imports`), com `base = galley`, `head = concorrente` → razão concorrente ÷ Galley; `median` do mesmo arquivo. `StatsSpec`, `Thresholds`, `Scenario` (Task 1), com as margens congeladas no `campaign.yaml`; a regra de `jankComparable` (Task 11), que a 14 aplica à célula (F6).
- `CellStats cellStats(List<double> xs)` → `median`, `orderLo = sorted[1]`, `orderHi = sorted[8]`, `min`, `max`; `xs.length != 10` → `ArgumentError` (as células de métricas repetidas têm sempre 10 válidas; o APK não passa por aqui).
- `enum Verdict { galleyBetter, noClearDifference, galleyWorse, notApplicable, notComparable, failed }` — `notApplicable` = o leitor não tem o cenário (ex.: `epub_view` nas viradas) ou não compilou; `notComparable` = quadros perdidos entre leitores cuja janela de animação não é comparável (I5); `failed` = compilou, mas a célula não chegou a 10 válidas (não abre o livro).
- `final class MarginSpec { double hi, lo; }` — a partir de `StatsSpec.marginHi/marginLo` (1,10 / 0,91).
- **`CellComparison compareCell(List<double> galley, List<double> other, StatsSpec s, {required MarginSpec margin})`** → `ratio?`, `ci?`, `verdict`, `factor?`. Todas as métricas do plano são "menor é melhor".
  - **Mediana zero (decisão do plano):** se alguma mediana é 0 ou alguma reamostragem dá divisão por zero, `ratio`/`ci` ficam `null` e o veredito é `noClearDifference` (sem fator); o relatório mostra os valores absolutos. Mais conservador que inventar suavização (consequência para quadros perdidos anotada em PENDENCIAS, Task 22).
  - `galleyBetter` ⇔ `ci.lower ≥ margin.hi` **e** `galley.orderHi < other.orderLo`; `galleyWorse` ⇔ `ci.upper ≤ margin.lo` **e** `other.orderHi < galley.orderLo`.
  - `factor = (ci.lower * 10).floorToDouble() / 10` só com `galleyBetter`.
  - **Quadros perdidos pela diferença (emenda 2026-12-07 [U]):** `CellComparison compareDroppedRate(List<double> galleyPct, List<double> otherPct, StatsSpec s)` — taxa de quadros perdidos por execução (perdidos sobre esperados, em %); estatística = mediana(other) − mediana(galley) em **pontos percentuais**, IC de 95% por bootstrap da diferença (mesma semente); `galleyBetter` ⇔ `ci.lower ≥ droppedMarginPp` (1,0) **e** intervalos de ordem separados; `galleyWorse` simétrico (`ci.upper ≤ −droppedMarginPp`); **sem `factor`** e sem o caso "mediana zero" (a diferença existe com medianas 0). A frase de `dropped-per-gesture` diz a diferença em pontos percentuais. Teste: Galley `[0,5 pp ±0,2]`, concorrente `[3,0 ±0,3]` → `galleyBetter` (diferença ≈ 2,5 pp); diferença de 0,6 pp → `noClearDifference`; medianas 0 e 0 → `noClearDifference` sem `NaN`.
- **Células sem comparação (F6):** `CellComparison.unavailable(Verdict v)` (só `notApplicable`, `notComparable` ou `failed`; `ratio`/`ci`/`factor` nulos; outro veredito → `ArgumentError`) e **`CellComparison classifyCell(CellState s, {required List<double> galley, required List<double> other, required StatsSpec stats, required MarginSpec margin})`**, com `CellState(applicable, built, validRuns, comparable)`, nesta ordem: não compilou (`built: false`, inclui `enabled: false`) ou sem o cenário (`applicable: false`) → `notApplicable`; `validRuns < 10` → `failed`; `comparable == false` → `notComparable`; senão `compareCell`. O mesmo vale para o lado do Galley (Galley `failed` numa célula → `failed`).
  - `bool cellJankComparable(List<double> expectedMedianPerRun, Thresholds t)` → mediana dos `expectedMedian` das 10 execuções (métrica `expected` do `runs.csv`, Task 17) ≥ `t.minAnimationFrames` — a regra do `jankComparable` (Task 11) aplicada à célula; `comparable` de uma célula de quadros perdidos = esse valor **nos dois leitores**; nas demais métricas, `null`.
- **Chave da célula (F3):** `CellKey(scenario, metric, book, competitor)` — a mesma métrica existe em mais de um cenário (`dropped-per-gesture`, `cpu-ms-*`, `pss-after-turns` em D e E-perfetto; viradas × rolagem) e as células nunca se misturam.
- **APK, regra própria (I3, decisão do coordenador):** `DeterministicComparison compareDeterministic(int galleyBytes, int otherBytes, {required MarginSpec margin})` → `deltaBytes = other − galley`, `relative = other / galley`, `verdict` (`galleyBetter` se `galley < other`, `galleyWorse` se `>`, `noClearDifference` se iguais), `clearForLightweight = relative ≥ margin.hi`. Um valor determinístico por host, comparação direta, sem IC nem intervalo de ordem (é medida exata); a frase diz "menor"/"maior" sempre com o delta absoluto e relativo. A margem de 10% só entra no "leve" (o spec exige margem clara em APK para essa palavra).
- **Margem depois do segundo dia (I14; regra congelada com os limiares na Task 18 Step 10 como `stats.day2Rule: scale-by-deviation`, decisão do coordenador, F11 — nada é perguntado depois de ver os dados):** `double dayDeviation(Map<String, (double day1Median, double day2Median)> m)` → maior `max(d2/d1, d1/d2)` entre os leitores repetidos; `MarginSpec marginAfterDay2(MarginSpec base, {required String rule, required bool reproduced, required double d})` (`rule` = `StatsSpec.day2Rule`; valor diferente de `scale-by-deviation` → `ArgumentError`) → `base` se reproduziu; senão `hi = base.hi × d`, `lo = base.lo / d`, aplicada a **todas** as células e afirmações da campanha (é a leitura da §11 "a margem exigida passa a ser a do pior dos dois dias" para as células não repetidas). `CellComparison worstOfDays(CellComparison d1, CellComparison d2)` (o menos favorável ao Galley) continua para a célula repetida, e `bool reproduces(CellStats day1, double day2Median)` (dentro de `[orderLo, orderHi]`).
- **`claims.dart`:**
  - **`const claimMetrics`** (I4) — as únicas métricas que geram frase: `open-cold-text-stable`, `open-warm-text-stable`, `open-cpu-ms`, `turn-response`, `scroll-response` (produzida pela Task 17 nos cenários E, F3), `dropped-per-gesture` (só com `jankComparable` nos dois leitores), `cpu-ms-sequence`, `cpu-ms-per-gesture`, `pss-after-open`, `pss-after-turns`, `apk-download-bytes` (pela regra determinística). Ficam só no relatório, sem frase: `open-cold-first-ink`, `open-warm-first-ink`, `am-start-total`, `turn-settle`, `scroll-settle`, `video-dropped-per-gesture`, `scroll-px`, `frame-interval-p50/p90/p99/max`, `jank-type-*`, `apk-file-bytes`, `apk-lib-bytes`, `apk-dex-bytes`, `apk-delta-bytes`, e tudo do `baseline`.
  - `List<Claim> allowedClaims(Map<CellKey, CellComparison> cells, Map<String, DeterministicComparison> apk, {required List<String> competitors})`; `Claim(id, pt, en, scenario, metric, cells, ratio, ci, conditions)`; as regras de generalização abaixo valem dentro do mesmo cenário (frase de quadros perdidos nas viradas não usa células da rolagem):
    - célula de métrica fora de `claimMetrics` → nenhuma frase, qualquer que seja o veredito;
    - por concorrente e livro, uma frase com fator (`"Abre o livro large pelo menos 2,3× mais rápido que o flutter_epub_viewer"` / `"Opens the large book at least 2.3× faster than flutter_epub_viewer"`); "várias vezes"/"several times" só com `factor ≥ 2`;
    - "abrir livros" (sem citar o livro) só com `galleyBetter` em `small` **e** `large`;
    - "que os leitores existentes" só com `galleyBetter` contra **cada** concorrente com célula naquela métrica; célula `notApplicable` conta como ausente e a frase cita os nomes medidos; célula `failed` ou `notComparable` bloqueia a frase geral;
    - APK: `"APK X MB menor (−Y%) que o <concorrente>"` com os números do `DeterministicComparison`, sem fator nem IC;
    - "leve"/"lightweight" só com `galleyBetter` em `pss-after-open` **e** `clearForLightweight` no APK contra o mesmo concorrente; senão a frase diz o eixo ("usa menos memória que…").
  - `String claimsJson(List<Claim>)`.

- [ ] **Step 1: Testes que falham:**
  - `cellStats([10..1])` → `orderLo 2`, `orderHi 9`;
  - Galley `[100 × 10 com ruído ±2]`, concorrente `[300 ± 5]` → `galleyBetter`, `factor` = limite inferior truncado (ex.: `2.9`);
  - concorrente 5% mais lento → `noClearDifference`;
  - IC além de 10% mas intervalos de ordem sobrepostos (um valor extremo) → `noClearDifference`;
  - Galley pior → `galleyWorse`, sem fator;
  - medianas 0 e 0, e 0 e 3 → `noClearDifference`, `ratio == null`, nenhum `NaN`/`∞` no JSON;
  - mesma semente → mesmo IC (duas chamadas, valores idênticos);
  - `compareDeterministic(10 MB, 12 MB)` → `galleyBetter`, `deltaBytes 2 MB`, `relative 1.2`, `clearForLightweight true`; `(10 MB, 10,5 MB)` → `galleyBetter`, `clearForLightweight false`; iguais → `noClearDifference`;
  - `dayDeviation({galley: (100, 120), outro: (300, 310)})` → `1.2`; `marginAfterDay2(1.10/0.91, rule: 'scale-by-deviation', reproduced: false, d: 1.2)` → `hi 1.32`, `lo ≈ 0.758`; célula com `ci.lower 1.25` e intervalos separados → `galleyBetter` com a margem base, `noClearDifference` com a nova; `reproduced: true` → margem base;
  - `worstOfDays` escolhe o dia de menor `ci.lower`;
  - `classifyCell`: `built: false` → `notApplicable`; `validRuns 3` → `failed`; `comparable: false` → `notComparable`; tudo certo → o mesmo resultado de `compareCell`; `CellComparison.unavailable(Verdict.galleyBetter)` → `ArgumentError`;
  - `cellJankComparable([2, 3, 2, …])` com `minAnimationFrames 6` → `false`; `[19 × 10]` → `true`;
  - `CellKey(d, dropped-per-gesture, large, x)` e `CellKey(ePerfetto, dropped-per-gesture, large, x)` são células distintas: `galleyBetter` só na `d` → a frase cita viradas, nenhuma de rolagem;
  - claims: `turn-settle` com `galleyBetter` → nenhuma frase; `am-start-total` com `galleyBetter` → nenhuma; `dropped-per-gesture` com um leitor `notComparable` → nenhuma frase e nenhuma frase geral; `galleyBetter` só em `large` → nenhuma frase sem livro; contra 2 de 3 concorrentes → frase cita os 2 nomes, sem "os leitores existentes"; `factor 1.8` → sem "várias vezes"; PSS melhor e APK maior → frase só de memória; PSS melhor e APK 4% menor → "usa menos memória" + frase de APK com o delta, sem "leve"; PSS melhor e APK 20% menor → "leve"; um concorrente `failed` no `ar` → nenhuma frase geral sobre `ar`, as frases por concorrente continuam.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(bench): margem clara e afirmações permitidas do comparativo`

---

### Task 15: Relatório (`report`)

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** não

**Files:**
- Create: `driver/lib/src/report/report.dart`
- Modify: `driver/lib/src/commands/report_command.dart`
- Test: `driver/test/report/report_test.dart`, fixtures `test/fixtures/campaign/{campaign.json,runs.csv,runs/}`

**Interfaces:**
- Consumes: `readRuns`, `CampaignInfo` (Task 1); `cellStats`, `compareCell`, `classifyCell`, `CellState`, `cellJankComparable`, `CellKey`, `compareDeterministic`, `marginAfterDay2`, `dayDeviation`, `worstOfDays`, `allowedClaims`, `claimsJson`, `claimMetrics` (Task 14); `crossCheckDiverges`, `jankComparable`, `SequenceJank` (Task 11); **`RunDetail` (Task 17, `run/run_detail.dart`)**; `builds/toolchain.json` (Task 12). Por isso a Task 15 vem depois da 17 (tabela de ondas).
- `String renderReport({required CampaignInfo info, required List<RunRecord> runs, required Map<String, RunDetail> details, CampaignInfo? day2Info, List<RunRecord>? day2Runs})`, seções na ordem da §13:
  1. cabeçalho (aparelho, toolchain, versões, condições, sha e tag do Galley, `sha256` dos limiares congelados e as trocas de limiar com o motivo, se houver) + aviso "um aparelho (Samsung Galaxy A13), estes quatro livros; fria = processo novo, cache de páginas do sistema não limpo";
  2. uma tabela por cenário, métrica e livro (a chave `CellKey` da Task 14, F3; cada célula classificada por `classifyCell` a partir de `ReaderSpec.enabled`, do cenário do leitor, das válidas e de `cellJankComparable`, F6): `leitor | mediana [2º–9º] | razão [IC 95%] | veredito`, com `±16,7 ms` ao lado das métricas de vídeo e a duração da animação de cada leitor ao lado de `turn-settle`; em quadros perdidos, `presented/expected` e `animationMs` medianos ao lado, e "sem animação comparável" na célula `notComparable`; métricas fora de `claimMetrics` marcadas "referência, sem afirmação"; células `notApplicable` como "não se aplica" e falhas como "falhou"; na tabela de PSS, a linha do `baseline` e a coluna "acrescentado pelo leitor" (mediana do app − mediana do `baseline`, I1);
  3. diferenças de condição (inclui o `pm clear` dos hosts com `persistsPosition`, I2, e a fonte do `turn-response`/dos quadros perdidos quando não é a principal); 4. falhas de build (com o motivo); 5. execuções inválidas por motivo, por célula **e a taxa por motivo por leitor**, com aviso de assimetria quando a taxa de um motivo difere em ≥ 20 pontos percentuais entre dois leitores (I11); 6. camada de conteúdo e `jankSource` por leitor; 7. conferência vídeo × Perfetto (aponta os leitores que divergem); 8. reprodutibilidade do segundo dia: a regra congelada (`stats.day2Rule`, com a fórmula `1,10 × d` / `0,91 / d` escrita por extenso, F11), `d`, se reproduziu e a margem que passou a valer para todas as afirmações; 9. distância rolada por swipe; 10. APK: bytes, delta absoluto e relativo contra o Galley e contra o `baseline`, sem IC, com a nota "os leitores de WebView usam a WebView do sistema"; 11. afirmações permitidas.
- Comando `report --campaign <data>-a13 [--day2 <dir>]` grava `report.md` e `claims.json`.
- **Emenda 2026-12-07:** quadros perdidos aparecem como diferença em pontos percentuais; a seção 5 lista também os gestos perdidos ou contaminados por leitor e os `settle` censurados à direita; PSS = `TOTAL PSS`; hosts `outOfTheBox` com a restrição transitiva em "diferenças de condição".

- [ ] **Step 1: Testes que falham** (fixture de 2 leitores + `baseline` × 1 livro × cenário A, 10 válidas + 2 inválidas, um cosmos falho no `campaign.json`, um `epub_view` sem cenário C e um leitor com 3 de 10 válidas no `ar`):
  - `report.md` contém o aviso, a tabela `open-cold-text-stable` do `small` com o veredito certo, "Execuções inválidas" com `sem-quadro-estavel: 2`, a linha do `cosmos_epub` em "falhas de build" e "não compilou com Flutter 3.50.1";
  - a célula do `epub_view` nas viradas diz "não se aplica" e a do leitor com 3 válidas no `ar` diz "falhou" (Review Focus 5);
  - a tabela de PSS tem a linha `baseline` e a coluna "acrescentado pelo leitor";
  - `dropped-per-gesture` em `d` e em `e-perfetto` sai em duas tabelas separadas; um leitor com `enabled: false` aparece como "não se aplica" com o `disabledReason`;
  - com `day2Info` de fixture que não reproduziu (`d = 1.2`), a seção 8 traz a regra, `d`, e a margem `1,32 / 0,758`;
  - taxa de `temperatura` 30% num leitor e 0% no outro → aviso de assimetria;
  - duas chamadas → mesmo texto (determinístico);
  - célula com mediana 0 → "sem diferença clara" e nenhum `NaN`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(bench): relatório do comparativo de leitores`

---

### Task 16: Camada de aparelho e `doctor`

**Modelo sugerido:** opus · **Aparelho:** Wi-Fi

**Files:**
- Create: `driver/lib/src/device/{adb,device,conditions,thermal_gate,stable_wait}.dart`, `device/gestures.sh`, `device/open_warm.sh`
- Modify: `driver/lib/src/commands/{doctor,install}_command.dart`
- Create (dublês de teste, F2): `driver/test/support/{fake_device,fake_clock}.dart`
- Test: `driver/test/device/{conditions,thermal_gate,stable_wait,adb,install}_test.dart`, `driver/test/hosts_consistency_test.dart`

**Interfaces:**
- Consumes: `Rect` (Task 8); `books/manifest.json` e `.books/<id>.epub` (Task 3); `CampaignInfo`, `SessionInfo` (Task 1).
- **`Clock` (F14), em `device/device.dart`:** `abstract interface class Clock { int nowMs(); Future<void> delay(Duration d); }` e `final class SystemClock implements Clock`. Toda espera do driver (`waitStable`, `waitForGate`, repouso mínimo, cadência do orquestrador) recebe um `Clock`.
- **Dublês (F2), criados aqui porque os testes desta task já os usam:** `FakeDevice implements Device` — grava cada chamada (comando `adb shell` equivalente, em ordem, em `List<String> log`), devolve saídas roteirizadas por fila (`roiHash`, `pid`, `thermals`, `meminfo`, `deviceNs` crescente) e lança quando a fila acaba; `FakeClock implements Clock` — `nowMs` manual, `delay` avança o relógio sem esperar. A Task 17 só acrescenta filas (eventos de gesto, arquivos puxados), sem mudar o que existe.
- `final class Adb` (`serial`, `ProcessRunner`): `shell`, `push`, `pull`, `install`, `uninstall`.
- **`abstract interface class Device`** (o que o orquestrador usa). **Toda ação devolve o instante do relógio do aparelho** (`int deviceNs`, de `date +%s%N` na mesma chamada de `adb shell`, logo antes da ação), que a Task 17 grava como `TimelineEvent` (C2):
  - `Future<void> forceStop(pkg)`, `Future<void> pmClear(pkg)`;
  - `start(pkg, {book, mode, autoOpen})` → `(deviceNs, amStartTotalMs)` (`am start -W -n <pkg>/.MainActivity --es book … --es mode … --ez autoOpen …`);
  - **[substituído pelo método de 2026-12-07]** ~~`press(x, y, {int ms = 80})` → `deviceNs` (`input swipe x y x y 80`: pressão parada, para o círculo do `show_touches` durar vários quadros; usado no "Abrir" e na sincronia) (I7);~~ `press(x, y, {int ms = 80})` → `deviceNs` (`input swipe x y x y 80`: pressão parada igual para todos; usado no "Abrir"). O círculo do `show_touches` e o toque de sincronia saíram: o instante do toque vem do Perfetto `input`. **Novo:** `startPerfettoInput(name)`/`stopPerfettoInput` (empurra `perfetto/input.pbtxt`, grava e puxa `raw/<run_id>.input.pftrace`), chamados em volta de **toda** gravação de vídeo, e `startScreenrecord` devolve também o arquivo com a trilha Winscope (já embutida no MP4).
  - `back()` → `deviceNs`; `Future<int?> pid(pkg)`;
  - `startScreenrecord(name, {size, bitRate})`/`stopScreenrecord` → `(deviceNs, arquivo puxado)`; `startPerfetto(config, name)`/`stopPerfetto`;
  - `runGestureScript(GestureScriptArgs)` → `List<TimelineEvent>` (o log `gesture-<i> <ns>` que o script grava no aparelho, puxado no fim);
  - `meminfo(pid)`, `appProcesses(pkg)` (as três saídas da Task 13), `procStat(pid)`, `ThermalReading thermals()` (`cpuC`, `battC`, `thermalStatus`, `scalingMaxFreqKhz`, `cpuinfoMaxFreqKhz`), `Battery battery()`, `screencap(name)`;
  - `Future<String> roiHash(Rect roiPx)` — `screencap` cru no aparelho, só as linhas da ROI (`screencap | tail -c +<início> | head -c <bytes> | md5sum`), sem trazer a imagem ao PC.
  - `AdbDevice implements Device`.
- **`stable_wait.dart` (C2):** `Future<StableWait> waitStable(Device d, Rect roiPx, {required int firstPollMs, required int pollMs, required int timeoutMs, required Clock clock})` → `(stable, polls, elapsedMs)`: espera `firstPollMs`, depois chama `roiHash` a cada `pollMs`; estável quando **duas capturas consecutivas, com `pollMs` de intervalo, têm o mesmo hash**; passou de `timeoutMs` → `stable: false` (execução inválida `'sem-pagina-estavel'`). `firstPollMs = max(stableMinFirstPollMs, stableFirstPollFactor × mediana do text-stable da calibração para aquele leitor e livro)`, para que a maioria das execuções já esteja estável na primeira sondagem e a sondagem não dispute CPU com a abertura; `polls` vai para o `RunDetail`. Essa espera só decide quando o driver segue; a medida e o critério de estabilidade continuam sendo os do vídeo (Task 8).
- `device/gestures.sh <tipo> <n> <cadência_ms> <x1> <y1> <x2> <y2> <dur_ms> <log>`: para cada gesto grava `gesture-<i> $(date +%s%N)` no `<log>`, escreve `B|$$|gesture-<i>` no `trace_marker` (falha ignorada; o driver anota se o SELinux negou), `input swipe`, `E|$$`, `sleep` fracionário até a cadência. Empurrado para `/data/local/tmp/bench/`.
- **Condições:** `ConditionsSnapshot captureConditions(Device d)` (os itens da §9.1: `getprop`, `settings list global|system|secure` filtrado, `dumpsys webviewupdate|battery|thermalservice`, `/sys/class/thermal/*`, `/proc/meminfo`, `ps -A`) → JSON da sessão.
- **Ajustes reversíveis:** `SettingsPlan` com os pares `(namespace, chave, valor)` da §9.1 que o adb alcança (`window_animation_scale 0`, `transition_animation_scale 0`, `animator_duration_scale 1`, brilho manual e fixo, `screen_off_timeout` longo, "Não perturbe", tema claro; `svc power stayon usb`); `Map<String, String?> snapshotSettings(...)` antes e `restoreSettings(...)` depois (chave que não existia é apagada com `settings delete`). O original fica em `results/<campanha>/sessions/<n>/settings-before.json` (não no aparelho).
- **`thermal_gate.dart`:**
  - `GateDecision decide(ThermalReading now, ThermalBaseline base, ThermalSpec s)` → `open`/`wait(reason)`; `Future<bool> waitForGate(...)` (consulta a cada `pollS`, desiste depois de `maxWaitS` → sessão pausada). `ThermalBaseline measureBaseline(...)`: 10 min de tela ligada sem nada rodando, mediana das leituras. A zona de CPU é escolhida pelo `type` em `/sys/class/thermal/thermal_zone*/type` (gravada no `campaign.json`). Cada sessão mede e grava a sua temperatura de repouso; o portão de todas usa a da primeira sessão (a da campanha, como no spec), e o relatório mostra as de cada sessão.
  - **`MidRunDecision decideMidRun(ThermalReading start, ThermalReading end, {required int restScalingMaxFreqKhz})` (I11, F18f)** → inválida `'temperatura'` só se `end.thermalStatus > 0` ou se `end.scalingMaxFreqKhz < restScalingMaxFreqKhz` (teto de frequência abaixo do teto **em repouso** = estrangulamento; o teto em repouso é o que o `doctor` grava na sessão, porque a Samsung pode já manter `scaling_max_freq < cpuinfo_max_freq` sem carga); temperatura de fim acima do portão **não** invalida (vai para os dados), para não descartar mais as execuções longas dos leitores pesados (viés de sobrevivência).
- `doctor --campaign <c> [--restore] [--session-kind usb|wifi]` (F5): abre a sessão *n* = `sessions.length + 1` no `campaign.json` (`addSession`, com `kind`) e grava tudo em `results/<c>/sessions/<n>/`; `--restore` usa a última sessão aberta. Confere `adb`, `ffmpeg`, `ffprobe`, `apkanalyzer`, `trace_processor_shell`; aparelho certo (`ro.product.model == SM-A135M`); grava o instantâneo de condições e o das configurações; aplica o `SettingsPlan`; confere bateria ≥ 80%, modo avião e transporte (USB ou Wi-Fi, anotado); grava por política de CPU `scaling_max_freq` e `cpuinfo_max_freq` em repouso na sessão e avisa se o primeiro já está abaixo do segundo (F18f); **confere a tela inicial estática** (duas `roiHash` com 2 s de intervalo iguais, sobre a região **fora das barras de sistema** — alturas da barra de status e de navegação lidas dos insets de `dumpsys window` —, para o relógio da barra de status não derrubar a conferência, F18e; senão pede ao usuário uma página vazia do launcher e papel de parede liso — o início frio depende disso (a sincronia saiu em 2026-12-07)); devolve a lista do que só a interface do One UI faz e não deu para conferir (RAM Plus, "Proteger bateria", "Apps que nunca hibernam", atualização automática das lojas).
- `install --campaign <c> [--builds <dir>]`: instala os APKs indicados em `<dir>/*.json` (padrão `builds/`; na campanha, `results/<c>/builds`) de todos os `hosts` habilitados (inclui o `baseline`); **se o `campaign.json` tem `apkSha256` preenchido, recusa (sai 1) APK cujo `sha256` difere do gravado** (F5); **abre cada app uma vez** (`mode: blank`) e o fecha, para o próprio app criar `Android/data/<pkg>/files` com o dono certo; depois cria `files/books/`, empurra os livros de `.books/` e confere `sha256sum` no aparelho contra o `books/manifest.json`; `install --uninstall-all` remove os hosts (fim da campanha). `void pushBook(Device d, String pkg, BookSpec b)` (abrir em `blank` + `mkdir` + `push` + `sha256sum`) é exportado para o `pm clear` da Task 17.

- [ ] **Step 1: Testes que falham** (`ProcessRunner` falso):
  - `snapshotSettings` → `restoreSettings` com uma chave ausente no começo → emite `settings delete` só para ela e `put` com o valor original para as outras;
  - `decide`: CPU repouso 35 °C e agora 38,1 → `wait`; 37,9 com bateria +2,5 → `wait`; `Thermal Status: 1` → `wait`; tudo dentro → `open`;
  - `decideMidRun`: fim 4 °C acima do portão com status 0 e teto intacto → válida; status 1 no fim → `'temperatura'`; teto 1.690 MHz no fim com repouso 2.002 MHz → `'temperatura'`; teto 1.690 MHz no fim com repouso também 1.690 MHz (e `cpuinfo` 2.002) → válida;
  - `waitForGate` com `FakeClock`: 41 consultas fechadas → `false` (pausa);
  - `waitStable` com `roiHash` falso `[a, b, b]` → `stable`, `polls 3`, primeira sondagem em `firstPollMs`; hashes sempre diferentes até `timeoutMs` → `stable: false`;
  - `start` monta exatamente `am start -W -n online.eduardoalves.galleybench.galley/.MainActivity --es book small --es mode paginated --ez autoOpen true`, devolve o `deviceNs` impresso pelo `date` e lê `TotalTime`;
  - **Emenda 2026-12-07:** `startPerfettoInput` empurra `input.pbtxt` e roda `perfetto`; com `startScreenrecord` o log do `FakeDevice` mostra o Perfetto de `input` iniciado **antes** do vídeo e parado depois; `SettingsPlan` não contém `show_touches`.
  - `press(540, 2200)` monta `input swipe 540 2200 540 2200 80`;
  - `install` com `FakeDevice`: para cada pacote, `start … mode blank` vem antes do `mkdir` e do `push` de `.books/<id>.epub`; com `apkSha256` gravado e um APK diferente → recusa antes de qualquer `install`; leitor `enabled: false` não é instalado;
  - `doctor` com `FakeDevice` numa campanha com 1 sessão → abre a sessão 2, grava em `sessions/2/` e o teto de frequência em repouso; `roiHash` da conferência de tela estática pedido com o `Rect` fora das barras;
  - `hosts_consistency_test`: em todo `hosts/*/` existente, `lib/bench_shell.dart` igual ao do `baseline` e o `MainActivity.kt` igual tirando a linha `package`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: No aparelho (Wi-Fi).** `campaign init --campaign smoke`, `doctor --campaign smoke --session-kind wifi`, depois `doctor --campaign smoke --restore` (`results/smoke/` é descartável e apagado no fim da Task 17); conferir que `settings list` depois da restauração é igual ao de antes (diff vazio, salvo chaves voláteis anotadas). Navegar pelos Ajustes do One UI com `input` + `screencap` e tentar: RAM Plus desligada (pede reinício), "Proteger bateria", hosts em "Apps que nunca hibernam" (depois do `install`), lojas sem atualização automática, economia de energia, bateria adaptativa e "Otimização automática" desligadas. Anotar o que exigiu o usuário: essa lista é anunciada antes da primeira sessão de medição. Medir o custo de uma `roiHash` no aparelho (tempo e CPU) e anotar.
- [ ] **Step 6: Commit** `feat(bench): camada de aparelho, doctor e scripts de gesto`

---

### Task 17: Orquestrador de execuções (`run`, `analyze`)

**Modelo sugerido:** opus · **Aparelho:** Wi-Fi (fumaça; dados descartados)

**Files:**
- Create: `driver/lib/src/run/{schedule,runner,scenarios,run_detail,calibration_file}.dart`
- Modify: `driver/lib/src/commands/{run,analyze}_command.dart`, `driver/test/support/fake_device.dart` (só acrescenta filas; criado na Task 16, F2)
- Test: `driver/test/run/{schedule,runner,run_detail,calibration_file}_test.dart`

**Interfaces:**
- **Ordem das rodadas (C1, decisão do coordenador):** quadrado latino equilibrado (desenho de Williams), que cumpre a regra da §9.2 (sem ordem fixa, sem vizinho fixo) melhor que a frase antiga "gira e inverte nas rodadas pares", que com 2 leitores dava ordem fixa e com 4 deixava cada leitor só em duas posições; a §9.2 do spec foi revisada para dizer isto.
  - `List<List<String>> williamsCycle(List<String> readers)`: primeira linha pelos índices `0, 1, k−1, 2, k−2, …`; linha *i* = primeira linha + *i* (mod *k*), para *i* = 0..k−1. Com *k* par, o ciclo são essas *k* linhas (cada leitor uma vez em cada posição; cada par ordenado de vizinhos uma vez). Com *k* ímpar, o ciclo são as *k* linhas seguidas das *k* linhas espelhadas, na mesma ordem (2*k* linhas; cada posição e cada par ordenado duas vezes).
  - **`List<String> roundOrder(List<String> readers, int round)`** (rodadas a partir de 1) = `williamsCycle(readers)[(round − 1) % L]`, `L = k` (par) ou `2k` (ímpar). A lista de entrada é a do cenário em ordem fixa (a do `campaign.yaml`, com o `baseline` no fim no cenário A).
- **`RunDetail` (`run/run_detail.dart`, definido aqui, onde é produzido; consumido pela Task 15):** `final class RunDetail` com `runId`, `scenario`, `reader`, `book`, `events: List<TimelineEvent>`, `clockOffsetNs?` (era `offsetMs?`), `touches: List<InjectedTouch>?`, `lostGestures`, `stableWaits: List<StableWait>`, `gestures: List<GestureTiming>?`, `jank: List<GestureJank>?`, `jankSource?`, `contentLayer?`, `pssByPid: Map<int, MemInfo>?`, `pidsStart`, `pidsEnd`, `scrollPx?`, `thermalStart`, `thermalEnd`, `pmCleared: bool`, `cpuOpenEndOffsetMs?` (M5), `toJson`/`fromJson`.
  - **Serialização dos tipos aninhados (F13):** funções no próprio `run_detail.dart`, sem editar as tasks que definem os tipos — `xToJson`/`xFromJson` para `TimelineEvent` (8), `GestureTiming` (10), `GestureJank` (11), `MemInfo` (13), `StableWait` e `ThermalReading` (16). `double` não finito nunca é gravado (lança).
- **`calibration_file.dart` (F18):** `final class CalibrationFile` com `static load(String path)`/`save`, o formato da Task 18, e `AnalysisGeometry geometryFor(String reader, String book)`, `TouchSignature touchSignature`, `bool touchOverText`, `JankSource jankSource(String reader)`, `Rect stableRoi(String host, String book)` (ROI usada por `roiHash`/`waitStable`; para o `baseline`, a região fora das barras, a mesma em todos os livros). Definido aqui, onde o `analyze` e o `run` o consomem; a Task 18 só o preenche. A fumaça do Step 5 usa um `calibration.json` provisório em `results/smoke/`, descartado.
- `scenarios.dart`: uma função por cenário, todas com a forma `Future<RunOutcome> runX(Device d, RunContext c)`. Antes de qualquer cenário, nos leitores com `persistsPosition` (hoje só o `cosmos_epub`, I2): `pmClear` → `pushBook` (Task 16: abrir em `blank`, `mkdir`, `push`, `sha256sum`) → `forceStop`, e `pmCleared: true` no detalhe; o custo de banco novo entra na abertura dele e vai para "diferenças de condição". **Não** se aplica aos hosts de WebView (puniria o cache de código do V8).
  - **[substituído pelo método de 2026-12-07]** ~~**A (linha do tempo, C2):** `forceStop` → `startScreenrecord` (540×1204, 8 Mbit/s) → 500 ms → `press` no ponto de sincronia da tela inicial (evento `sync`) → `start(autoOpen: true)` (evento `amStart`) → `waitStable` → +5 s → `meminfo` dos `appPids` (evento `meminfo`) → `back` (evento `back`) → `waitStable` (casca) → `press` no "Abrir" (evento `warmPress`) → `waitStable` → + `stableHoldMs` + 500 ms → `stopScreenrecord` (evento `stop`); `pid` antes e depois iguais. O `analyze` alinha a linha do tempo (`alignTimeline`), mede a fria em `segmentBetween('amStart', 'back')` e a quente em `segmentBetween('warmPress', 'stop')`, e grava `open-cold-*`, `open-warm-*`, `am-start-total`, `pss-after-open`.~~ **A (linha do tempo, C2):** `forceStop` → `startPerfettoInput` → `startScreenrecord` (540×1204, 8 Mbit/s) → `start(autoOpen: true)` (evento `amStart`) → `waitStable` → +5 s → `meminfo` dos `appPids` (evento `meminfo`) → `back` (evento `back`) → `waitStable` (casca) → `press` no "Abrir" (evento `warmPress`; o instante exato é o `down` do Perfetto `input`) → `waitStable` → + `stableHoldMs` + 500 ms → `stopScreenrecord` (evento `stop`) → `stopPerfettoInput`; `pid` antes e depois iguais. O `analyze` lê a trilha Winscope (`parseWinscope`), monta a linha do tempo (`buildTimeline`), mede a fria em `segmentBetween('amStart', 'back')` e a quente em `segmentBetween('warmPress', 'stop')` com `warmDownMs` do `parseInjectedTouches`, e grava `open-cold-*`, `open-warm-*`, `am-start-total`, `pss-after-open`. Sem toque de sincronia.
  - **A, `baseline` (I1):** a mesma sequência com `mode: blank`; só `pss-after-open` (e os tempos como referência); fora das comparações e das afirmações, dentro da ordem de Williams do cenário (não pega posição fixa).
  - **B:** a mesma abertura fria com `open.pbtxt` e sem vídeo → `open-cpu-ms` do `amStart` ao fim tirado do próprio trace (última apresentação da camada de conteúdo antes de 1 s parado, `cpu.sql`), com o deslocamento até o `text-stable` mediano da célula A gravado em `cpuOpenEndOffsetMs` (M5); conferência por `/proc/<pid>/stat`.
  - **[substituído pelo método de 2026-12-07]** ~~**C/E-video:** abre (`start`, `waitStable`), vai ao começo do primeiro capítulo de texto (`turnsToFirstChapter` da calibração; no `large` podem ser dezenas de viradas) **antes** do repouso mínimo e do portão, que só então liberam a sequência medida (M12); `startScreenrecord` → `sync` → `gestures.sh` 30× → `stop` → `measureGestures(…, expectedGestures: gesturesPerSequence)` → em C: `turn-response`, `turn-settle`, `video-dropped-per-gesture`; em E-video (F3, §10.3 "as mesmas duas medidas" na rolagem): **`scroll-response`**, **`scroll-settle`**, `video-dropped-per-gesture`, `scroll-px`. `responseSource = perfetto` quando a calibração disse `touchOverText: false`.~~ **C/E-video:** abre (`start`, `waitStable`), vai ao começo do primeiro capítulo de texto (`turnsToFirstChapter` da calibração; no `large` podem ser dezenas de viradas) **antes** do repouso mínimo e do portão, que só então liberam a sequência medida (M12); `startPerfettoInput` → `startScreenrecord` → `gestures.sh` 30× → `stop` → `measureGestures(…, touches, clock, expectedGestures: gesturesPerSequence)` → em C: `turn-response`, `turn-settle` (censurável à direita), `video-dropped-per-gesture`; em E-video (F3, §10.3 "as mesmas duas medidas" na rolagem): **`scroll-response`**, **`scroll-settle`**, `video-dropped-per-gesture`, `scroll-px`. Sem toque de sincronia e sem `responseSource`.
  - **D/E-perfetto:** o mesmo com Perfetto (`reading.pbtxt`, consultas pela `jankSource` do leitor; `parseMarkers` + `firstInputPerGesture` da Task 11 dão o `inputTsNs`/`nextInputTsNs` de cada gesto para `analyzeGesture`, F17) → `dropped-per-gesture`, `dropped-sum`, `fraction-with-drop`, `frame-interval-p50/p90/p99/max`, `presented`/`expected`/`animation-ms` medianos, a resposta de reserva (`responseMs`; `turn-response` em D, `scroll-response` em E-perfetto), `cpu-ms-sequence`, `cpu-ms-per-gesture` e `pss-after-turns` (5 s depois do último gesto). Os nomes repetidos entre D e E-perfetto são separados pela coluna `scenario` do `runs.csv` e pela `CellKey` (Task 14, F3).
  - **F:** sem aparelho: `measureApk` + `parseDownloadSize` + deltas, um valor por host.
- **`Future<void> runCampaign(Device d, CampaignConfig cfg, {required Scenario scenario, required String campaign, bool resume = false, Set<String>? readers, Set<String>? books, int? repetitions})`** (filtros para a fumaça e para o segundo dia, M8): para cada rodada, **para cada livro do cenário** (ordem fixa do `campaign.yaml`), para cada leitor de `roundOrder` (M4) cuja célula tem < `repetitions` válidas: portão (`waitForGate`; pausa → sai com código 3 e mensagem "sessão pausada"), repouso mínimo, `am kill-all`, execução, `appendRuns` + `runs/<run_id>.json` + `frames/<run_id>.csv`, temperatura e bateria no começo e no fim; inválida → linha de inválida e a célula continua pedindo; para quando todas as células têm `repetitions`. Nas rodadas extras (células com inválidas), a ordem é a linha de Williams daquela rodada, filtrada para os leitores que ainda precisam. Leitores com `enabled: false` nunca entram (F9). `decideMidRun` recebe o teto de frequência em repouso da sessão atual (Task 16). `run_id = <cenário.cliName>-<leitor>-<livro>-<sessão>-<rodada>`.
  - **Brutos (F18c):** `results/<c>/raw/<run_id>.mp4` (vídeo), `results/<c>/raw/<run_id>.pftrace` (Perfetto) `results/<c>/raw/<run_id>.input.pftrace` (Perfetto mínimo de `input`, junto com todo vídeo) e `results/<c>/raw/<run_id>.events.json` (a linha do tempo); é o que `analyze`, `pack` e a Task 21 procuram.
  - `--scenario` aceita os `cliName` (`a`, `b`, `c`, `d`, `e-video`, `e-perfetto`, `f`), lidos por `Scenario.parse` (Task 1).
  - **Retomada:** com `--resume`, conta as válidas de `runs.csv` e continua da rodada `lastRound(runs, scenario) + 1` (por cenário, M8); sem `--resume` e com `runs.csv` existente → recusa.
  - **[substituído pelo método de 2026-12-07]** ~~Inválida por: crash/`pid` mudou (`'pid-mudou'`, também quando `sumApp` acusa), `decideMidRun` (`'temperatura'`, I11), sem quadro de sincronia (`'sem-sincronia'`), `waitStable` estourou (`'sem-pagina-estavel'`), `measureOpen`/`measureGestures` inválidos (`'sem-quadro-estavel'`, `'toque-nao-visto'`, …), página final errada, bateria < 80% (pausa).~~ Inválida por: crash/`pid` mudou (`'pid-mudou'`, também quando `sumApp` acusa), `decideMidRun` (`'temperatura'`, I11), sem trilha Winscope (`'sem-winscope'`, no lugar de `'sem-sincronia'`), `'sem-renderer'` (leitores com `webviewRenderer`), `'gestos-perdidos'` (fração de gestos perdidos ou contaminados > `maxLostGestureFraction` 0,1), `waitStable` estourou (`'sem-pagina-estavel'`), `measureOpen` inválido (`'sem-quadro-estavel'`, `'sem-toque'`, …), página final errada, bateria < 80% (pausa). `settle` não assentado **não** invalida (censurado à direita).
- `analyze --campaign <c> [--reason "<texto>"]` refaz `runs.csv` a partir dos brutos (vídeos e traces) **de todos os leitores**, com `rewriteRuns` (Task 1; o `run` só usa `appendRuns`, F18d). Se a reanálise deixa alguma célula abaixo de `repetitions` válidas, o `analyze` lista essas células e sai 4; a célula é completada por `run --resume` (que conta as válidas do `runs.csv` reescrito), nunca por relaxar limiar. Se `cfg.thresholdsSha256()` ou o `sha256` do `calibration.json` diferir do congelado em `campaign.json` (`frozen`), recusa (sai 2) salvo com `--reason`, que vai para `thresholdOverrides` e para o cabeçalho do relatório (I12).

- [ ] **Step 1: Testes que falham** (`FakeDevice`):
  - `roundOrder(['a','b'], 1..4)` → `[a,b]`, `[b,a]`, `[a,b]`, `[b,a]` (alterna);
  - `roundOrder(['a','b','c'], 1..6)` → `[a,b,c]`, `[b,c,a]`, `[c,a,b]`, `[c,b,a]`, `[a,c,b]`, `[b,a,c]`;
  - **equilíbrio, para k = 2..5 e R = 1..20 rodadas** (as asserções exatas):
    - posição: cada leitor ocupa cada posição entre ⌊R/k⌋ e ⌈R/k⌉ vezes;
    - vizinhos: com R múltiplo de L, cada par ordenado de leitores consecutivos ocorre exatamente R/k vezes; com *k* par, para todo R, entre ⌊R/k⌋ e ⌈R/k⌉ vezes; com *k* ímpar, para todo R, |contagem − R/k| < 2;
    - no plano (R = 10): k = 2 e k = 5 exatos (posição 5 e 2; pares 5 e 2); k = 4 com posições e pares em {2, 3}; k = 3 com posições em {3, 4} e pares em {2, 3, 4};
  - campanha de 2 leitores × 1 livro, 10 repetições, com a 3ª execução do leitor `b` com `pid` diferente → 11 execuções de `b`, 10 válidas, 1 `'pid-mudou'`;
  - cenário A com `cosmos_epub`: a sequência de comandos contém `pm clear online.eduardoalves.galleybench.cosmos_epub`, seguido de `push` e `sha256sum`, antes do `am start` medido; a do `galley` não contém `pm clear`;
  - cenário A com o `baseline`: as linhas do `baseline` vão para `runs.csv` com `pss-after-open` e ele aparece em todas as posições ao longo de um ciclo;
  - cenário A: o `RunDetail` gravado tem os eventos `amStart`, `meminfo`, `back`, `warmPress`, `stop` em ordem crescente de `deviceNs`; `RunDetail` ida e volta por JSON preserva tudo, com um caso por tipo aninhado (`TimelineEvent`, `GestureTiming`, `GestureJank`, `MemInfo`, `StableWait`, `ThermalReading`) (F13);
  - cenário `e-video` com `FakeDevice`: as linhas do `runs.csv` têm `scenario == 'e-video'` e as métricas `scroll-response`/`scroll-settle` (nenhuma `turn-*`); leitor `enabled: false` não aparece em nenhuma rodada;
  - **Emenda 2026-12-07:** vídeo sem trilha Winscope → inválida `'sem-winscope'`; 4 gestos perdidos de 30 (> 0,1) → inválida `'gestos-perdidos'`, 1 de 30 → válida com a contagem em `lostGestures`; `settle` censurado → válida; leitor `webviewRenderer` sem renderer → `'sem-renderer'`; todo vídeo vem com um `.input.pftrace`.
  - `CalibrationFile` de fixture → `geometryFor('galley', 'small')` com a ROI gravada; `stableRoi('baseline', 'large') == stableRoi('baseline', 'small')`;
  - `analyze` cuja reanálise invalida 1 execução de uma célula com 10 → sai 4 e lista a célula; `runs.csv` reescrito com 9 válidas nela;
  - `waitStable` que estoura → execução inválida `'sem-pagina-estavel'` e a célula pede mais uma;
  - interromper depois de 5 rodadas e chamar com `resume: true` → total 10 válidas por célula, nenhum `run_id` repetido, rodadas continuam em 6; com o cenário `d` parado na rodada 2 e o `a` na 5, retomar o `d` continua em 3;
  - portão fechado por mais de 10 min → código 3, `runs.csv` intacto;
  - sem `resume` com `runs.csv` existente → `StateError`;
  - `analyze` com `iouStable` mudado depois do congelamento → sai 2; com `--reason "x"` → reanalisa os 2 leitores e grava o motivo.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Fumaça no aparelho (Wi-Fi).** `install --campaign smoke`, depois `run --scenario a --readers baseline,galley --books small --repetitions 1 --campaign smoke`, e um `run --scenario d` igual. Conferir que os arquivos saem, que a trilha Winscope e os toques do Perfetto `input` são achados e que `analyze` roda; apagar `results/smoke/` (sessão Wi-Fi não vale).
- [ ] **Step 6: Commit** `feat(bench): orquestrador das rodadas, retomada e análise`

---

### Task 18: Calibração no aparelho e congelamento dos limiares

**Modelo sugerido:** opus · **Aparelho:** Wi-Fi

**Files:**
- Create: `calibration.json`, `driver/lib/src/books/chars.dart`, `results/<data>-a13/campaign.json` (`campaign init`) e `sessions/` das sessões Wi-Fi, `results/<data>-a13/screens/*.jpg` (capturas da §10.10 e referências)
- Modify: `driver/lib/src/commands/{calibrate,chars}_command.dart`, `hosts/*/lib/reader_page.dart` (só `kFontScale`), `campaign.yaml` (`diffThreshold` e demais limiares), fixtures reais em `driver/test/fixtures/{dumpsys,perfetto}/` e testes das Tasks 11 e 13
- Test: `driver/test/books/chars_test.dart`

**Interfaces:**
- **[substituído pelo método de 2026-12-07]** ~~`calibration.json` (formato e leitura: `CalibrationFile`, Task 17): global: `syncPoint` (ponto vazio da tela inicial para o toque de sincronia), `touchSignature` (sobre fundo liso; obrigatória), `touchOverText` (se a assinatura também separa o círculo do texto; `false` → `turn-response` pelo Perfetto, Task 10), `diffThreshold`, `bars` do sistema. **`baseline` (F18b):** `stableRoi` = a tela fora das barras de sistema (a mesma para todos os livros), usada por `roiHash`/`waitStable` nas execuções do `baseline` (`blank`) e na calibração do `delay`; `touchBoxes.sync`/`button`. Por leitor: `jankSource` (`frameTimeline` ou `bufferTx`, I6), `fontScale`. Por leitor e livro: `roi`, `bars`, `band` (virada e rolagem), `touchBoxes` (`sync`, `button`, `gestureStart`, `gestureEnd`, px reais 1080 × 2408 e na escala 540), `luminanceThreshold` (Otsu no quadro de referência), `advanceSwipe` (`ltr` ou `rtl`, conferido no `ar`), `turnsToFirstChapter`, `charsPerScreen`, `animationMs` (duração da animação de virada medida no vídeo), `textStableMedianMs` (para o `firstPollMs` do `waitStable`), `referenceFrames` (arquivos em `screens/`), `manualCheck`.~~ `calibration.json` (formato e leitura: `CalibrationFile`, Task 17): global: `diffThreshold`, `bars` do sistema (sem `syncPoint`, `touchSignature`, `touchOverText` e `touchBoxes`, removidos em 2026-12-07). **`baseline` (F18b):** `stableRoi` = a tela fora das barras de sistema (a mesma para todos os livros), usada por `roiHash`/`waitStable` nas execuções do `baseline` (`blank`) e na calibração do `delay`. Por leitor: `jankSource` (`frameTimeline` ou `bufferTx`, I6), `fontScale`. Por leitor e livro: `roi`, `bars`, `band` (virada e rolagem), `luminanceThreshold` (Otsu no quadro de referência), `advanceSwipe` (`ltr` ou `rtl`, conferido no `ar`), `turnsToFirstChapter`, `charsPerScreen`, `animationMs` (duração da animação de virada medida no vídeo), `textStableMedianMs` (para o `firstPollMs` do `waitStable`), `referenceFrames` (arquivos em `screens/`), `manualCheck`.
- `int charsBetween(String chapterText, String firstWords, String lastWords)`: conta todo caractere que não é espaço em branco (pontuação inclusa) entre o começo de `firstWords` e o fim de `lastWords` no texto do capítulo do livro preparado; hífens suaves (U+00AD) e caracteres de largura zero não contam; ambíguo ou ausente → `ArgumentError`. Comando `chars --book small --from "…" --to "…"`.
- **Texto do capítulo sem Flutter (F8):** `package:galley/galley.dart` importa Flutter e não roda em `dart run`; o `chars.dart` usa as mesmas APIs internas que o `benchmark/lib/src/competitors/document_adapter.dart` (`package:galley/src/features/container/data/text/decode_text.dart`, `package:galley/src/features/document/data/parse_document.dart`, `.../document/domain/document_tree.dart`, `package:galley/src/engine.dart`), com `// ignore_for_file: implementation_imports`; a dependência `galley: {path: ../../../..}` já está no `pubspec.yaml` do driver desde a Task 1. `String chapterText(Uint8List epub, String href)` junta o texto dos nós do documento; o `chars` acha o capítulo pelo `href` da primeira página de texto.
- `calibrate --campaign <c> --reader <id> --book <id>`: instala se preciso, abre (`autoOpen`), espera estável, `screencap` da primeira página de texto (JPEG 540 px de largura em `results/<c>/screens/<leitor>-<livro>-p1.jpg`), 30 viradas e captura da página 31 (`-p31.jpg`), quadro final de rolagem para os leitores com `scroll`.

- [ ] **Step 1: `chars_test` que falha:** `charsBetween('Era uma vez um gato. Fim.', 'Era uma', 'um gato.')` → **16** (`Eraumavezumgato.`: 16 caracteres sem espaços, com o ponto); com um U+00AD dentro de `gato` → 16; trecho repetido → `ArgumentError`; `chapterText` de um EPUB montado no teste com `<p>Era uma <i>vez</i></p>` → contém `Era uma vez` (roda em `dart test`, sem Flutter). FAIL → implementar → PASS.
- [ ] **Step 2: Fumaça de cada host no aparelho.** `campaign init --campaign <data>-a13` (a campanha real nasce aqui; as sessões Wi-Fi da calibração ficam registradas com `kind: wifi` e não entram no `restBaseline`), `doctor --campaign <data>-a13 --session-kind wifi`, `install --campaign <data>-a13`; para cada leitor e livro: abrir, `screencap`, confirmar que mostra o livro (e não erro). Leitor que não abre um livro: registrar; a célula vai "falhou" no relatório (nunca trocar o livro por isso, §4).
- [ ] **[substituído pelo método de 2026-12-07]** ~~**Step 3: Geometria, sincronia e assinatura do toque.** Pelos `screencap`: ROI (área de texto sem barras), faixa de ±80 px das linhas de swipe, botão "Abrir", `syncPoint` numa área vazia da tela inicial, a `stableRoi` do `baseline` (tela fora das barras), e as `touchBoxes` (±`touchBoxHalfPx` em volta de cada ponto). Assinatura do toque: `show_touches` ligado, `press` de 80 ms sobre a tela `blank` do `baseline`, gravação → `lumMin/lumMax/minPixels`; conferir que acha o círculo na sincronia e no "Abrir" (fundo liso). **Sem assinatura sobre fundo liso, parar e levar ao coordenador** (a sincronia e a abertura quente dependem dela). Testar se separa o círculo do texto na caixa `gestureStart` num leitor com texto; se não, `touchOverText: false` e registrar.~~ **Step 3: Geometria e validação do método de toque.** Pelos `screencap`: ROI (área de texto sem barras), faixa de ±80 px das linhas de swipe, botão "Abrir" e a `stableRoi` do `baseline` (tela fora das barras). **Validação do método (2026-12-07):** uma gravação do `baseline` com `screenrecord` + Perfetto `input` e 10 toques: (a) o `parseWinscope` acha a trilha e `n` bate com os quadros; (b) o offset do Winscope bate com o `clock_snapshot` do Perfetto (< 1 µs; limite de registro 10 µs); (c) para cada toque, o primeiro quadro que muda cai de 0 a 3 quadros depois do `down` do trace; (d) o `interceptMotionBeforeQueueing` aparece para DOWN e UP de todos os toques (senão, usar o `iq`). Falha em (a) ou (d) → parar e levar ao coordenador.
- [ ] **Step 4: Igualdade de texto por tela (§7.4).** No `small`, primeira página de texto: para cada leitor, ler a primeira e a última palavra visíveis na captura e rodar `chars`; fora de ±15% do Galley, ajustar `kFontScale` do host pela API do leitor, recompilar (`build --host`), repetir. Valor e família de fonte efetiva em `calibration.json`; o que não iguala vai para "diferenças de condição".
- [ ] **Step 5: Direção e posições.** No `ar`, conferir o sentido que avança em cada leitor; `turnsToFirstChapter` por leitor e livro; referências da página 1 e 31 capturadas **depois** do ajuste de fonte.
- [ ] **Step 6: Trace real e fonte dos quadros (I6).** Uma execução D e uma B por leitor: o `trace_marker` foi aceito ou negado (anotar; plano B `clock.sql`); nomes das camadas de cada leitor (ajustar o `LIKE` se a WebView ou o Readium usarem outro nome); `layers.sql`/`buffer_tx.sql`/`input.sql`/`cpu.sql` rodam. **Por leitor:** se a camada de conteúdo tem linhas no FrameTimeline com uma apresentação por quadro visto no vídeo, `jankSource: frameTimeline`; senão `bufferTx`; gravar em `calibration.json` e, se os leitores ficarem com fontes diferentes, em "diferenças de condição". **Emenda 2026-12-07: validar também o `BufferTX` contra o vídeo, por leitor** (para os que ficarem com `bufferTx`, e como conferência nos demais): numa execução de vídeo + Perfetto `input` (D e vídeo nunca juntos: duas execuções com o mesmo roteiro), o nº de apresentações do `BufferTX` na janela de cada gesto concorda com o nº de quadros distintos vistos no vídeo na mesma janela a ±1 quadro por gesto (mediana); divergência maior vai para "diferenças de condição" e o `jankSource` do leitor é reavaliado. Recortar CSVs pequenos de cada fonte para `test/fixtures/perfetto/real-*.csv` e acrescentar um teste por fixture em `presentations_test.dart` (camada de conteúdo esperada por leitor).
- [ ] **Step 7: PSS real.** `dumpsys meminfo`, `ps -A -o PID,UID,NAME` e os `dumpsys activity` de um leitor de WebView aberto → `test/fixtures/dumpsys/real-*.txt`; teste em `app_processes_test.dart` que acha o renderer sandboxed; ajustar o parser se a ligação real for outra.
- [ ] **Step 8: Detector × olho (§16.3).** 3 execuções A por leitor (Wi-Fi): extrair os quadros em volta do início e do fim detectados (`ffmpeg -ss`) e conferir quadro a quadro que o detector acerta a ±1 quadro; ajustar `diffThreshold`/limiares se não; `analyze` de novo e conferir. Registrar a conferência (leitor, execução, quadro detectado × visto) no relatório da task e em `calibration.json` (`manualCheck`). Das mesmas execuções sai `textStableMedianMs` por leitor e livro.
- [ ] **Step 9:** Driver verde (com as fixtures novas); `flutter analyze --fatal-infos` nos hosts com `kFontScale` mudado. **Commit** `feat(bench): calibração no A13, referências e igualdade de texto`
- [ ] **Step 10: Congelar os limiares (I12, decisão do coordenador).** Conferir que `campaign.yaml` tem os valores finais de todos os limiares (IoU, estabilidade, detector, espera estável, portões de temperatura, `marginHi`/`marginLo`, `droppedMarginPp`, `maxLostGestureFraction`, `minAnimationFrames`) e que `calibration.json` está completo; nenhuma mudança neles depois deste commit sem `--reason`. **A regra da margem do segundo dia congela aqui junto (F11, decisão do coordenador):** `stats.day2Rule: scale-by-deviation` (sem reprodução, `1,10 × d` e `0,91 / d` em todas as afirmações, Task 14), que entra no `thresholdsSha256()`; não há consulta ao usuário depois de medir, e o relatório declara a regra. **Commit** `chore(bench): limiares do comparativo congelados para a campanha` (só esses dois arquivos); anotar o sha do commit para a Task 19.

---

### Task 19: Campanha de medição

**Modelo sugerido:** opus · **Aparelho:** **sessão de medição** (USB + Wi-Fi desligado + modo avião, várias sessões, possivelmente vários dias)

**Files:**
- Create: `results/<data>-a13/{builds/,runs.csv,runs/,frames/,sessions/}` (vídeos e traces em `results/<data>-a13/raw/`, no `.gitignore`)
- Modify: `results/<data>-a13/campaign.json` (criado na Task 18; `freeze` e sessões aqui)

**Interfaces:**
- Consumes: tudo das Tasks 1–18.
- Produces: `runs.csv` com 10 válidas em cada célula do plano §10.9; `campaign.json` com as sessões.

- [ ] **Step 1: Antes da primeira sessão.** Conferir que o commit medido é o candidato a 0.1.0 (`pubspec.yaml` da raiz com `xml` 6.6.1, `lib/` igual ao da `main`); `git tag bench-competitors-<data>` nele (local, sem push); gravar sha e `git rev-parse HEAD:lib` no `campaign.json`.
  - **Limiares congelados (I12):** conferir que o commit do Step 10 da Task 18 é ancestral do `HEAD` e que `git status --porcelain -- campaign.yaml calibration.json` está vazio; o `campaign freeze` abaixo grava em `campaign.json` (`frozen`) o sha desse commit, o `sha256` dos dois arquivos e `thresholdsSha256()`. Arquivo mudado depois do congelamento → parar (só seguir com `--reason` aprovado pelo coordenador).
  - **Entradas fora do git (I15):** as Tasks 16–21 rodam num único worktree; nele, `prepare-books --out ../.books` sem `--update-manifest` (confere os `sha256` do `books/manifest.json`) e `build --all --out results/<data>-a13/builds` limpo (`flutter clean` em cada host) no commit marcado, porque a Task 18 pode ter mudado `kFontScale`. O `--out` deixa os `builds/*.json` versionados intocados; os `results/<data>-a13/builds/*.json` (e `.log` de falha) entram no commit da campanha (F12).
  - **`campaign freeze --campaign <data>-a13 --commit <sha do Step 10 da 18> --builds results/<data>-a13/builds`** (Task 1, F5): grava `frozen`, `apkSha256` e `buildFailures`; só então `install --campaign <data>-a13 --builds results/<data>-a13/builds` (que recusa APK com `sha256` diferente do gravado).
  - Anunciar ao usuário a lista de ajustes de interface que a Task 16 não conseguiu fazer e **pedir: cabo USB, Wi-Fi desligado, modo avião**. Esperar a confirmação.
- [ ] **Step 2: Abertura da sessão.** `doctor --campaign <data>-a13 --session-kind usb` (passa ou a sessão não começa; inclui a tela inicial estática; abre a sessão seguinte no `campaign.json`); `install --campaign <data>-a13 --builds results/<data>-a13/builds` (confere `sha256` dos APKs e dos livros); WebView: versão registrada e igual à da calibração.
- [ ] **Step 3: Calibração do medidor (§10.2, §16.3).** Temperatura de repouso (10 min), gravada na sessão; o portão usa a da primeira sessão (Task 16). 10 execuções do modo `delay` do `baseline` gravadas → `evaluateKnownDelay` com `ok` (espalhamento ≤ 1 quadro). Se falhar, parar: o pipeline de vídeo está errado (voltar à Task 8/18).
- [ ] **Step 4: Cenários.** `run --campaign <data>-a13 --scenario f` (sem aparelho), depois `a`, `b`, `c`, `d`, `e-video`, `e-perfetto`, nesta ordem, cada um com `--resume` nas sessões seguintes. Vídeo e Perfetto completo nunca juntos (o Perfetto mínimo de `input` acompanha todo vídeo, emenda 2026-12-07). A cada pausa (portão, bateria < 80%, fim do dia): `doctor --campaign <data>-a13 --restore`, e na volta `doctor --campaign <data>-a13 --session-kind usb` de novo (sessão nova, instantâneo por sessão).
- [ ] **Step 5: Conferência da campanha.** Cada célula com 10 válidas; inválidas contadas por motivo e por leitor (assimetria de `temperatura` ou `sem-pagina-estavel` entre leitores é levada ao coordenador antes da Task 20); WebView sem mudança entre sessões (se mudou, refazer as células afetadas); frequências máximas da CPU nos traces dentro do normal (execuções com frequência máxima abaixo da normal marcadas).
- [ ] **Step 6: Commit** `feat(bench): campanha do comparativo no A13 (dados brutos)` — só os arquivos que entram no git (`git status` não pode listar nada de `raw/`, `release/` ou vídeo; os `builds/*.json` versionados continuam sem mudança).

---

### Task 20: Segundo dia, análise e relatório

**Modelo sugerido:** opus · **Aparelho:** **sessão de medição** (um dia diferente do da Task 19)

**Files:**
- Create: `results/<data>-a13/day2/{campaign.json,runs.csv,runs/,frames/,sessions/}` (brutos em `day2/raw/`, cobertos pelo `results/**/raw/` do `.gitignore`, F10), `results/<data>-a13/{report.md,claims.json}`
- Modify: `driver/lib/src/commands/pack_command.dart`, `results/<data>-a13/campaign.json`

**Interfaces:**
- `pack --campaign <c>` → `raw-videos.tar.zst` e `raw-traces.tar.zst` em `results/<c>/release/` (fora do git) com os `sha256` gravados em `campaign.json` (`assets`).

- [ ] **Step 1: Reprodutibilidade (§11).** Noutro dia, `campaign init --campaign <c>/day2` e `campaign freeze --campaign <c>/day2` com o mesmo commit e o mesmo `--builds results/<c>/builds` do dia 1 (F5; `frozen` e `apkSha256` iguais aos do dia 1, conferidos), depois a mesma preparação (Steps 2–3 da Task 19, com `--campaign <c>/day2`, sem nova tag): cenário A, livro `large`, Galley e o **concorrente que pagina** mais rápido nessa célula (o mesmo critério do `pickFastestPaginated` da Task 21, F18g), 10 execuções (`run --scenario a --readers galley,<concorrente> --books large --campaign <c>/day2`; com 2 leitores a ordem de Williams alterna a cada rodada).
- [ ] **Step 2:** `analyze` e `report --campaign <c> --day2 <c>/day2`. A regra da margem do segundo dia é a congelada na Task 18 Step 10 (`stats.day2Rule`, F11): aplicada sem consulta. Conferir no `report.md`: as 11 seções, a reprodutibilidade com a regra declarada (e a margem que passou a valer quando não reproduziu), a conferência vídeo × Perfetto, a lista de afirmações seguindo as regras da Task 14.
- [ ] **Step 3: Assets.** `pack`; os arquivos e os `sha256` conferidos. **Criar a release `bench-competitors-<data>` no GitHub só com aprovação do usuário** (publicação externa); até lá, o `campaign.json` guarda os `sha256` e o caminho local.
- [ ] **Step 4:** `doctor --campaign <c>/day2 --restore`. **Commit** `feat(bench): relatório e afirmações permitidas do comparativo`

---

### Task 21: Vídeo da landing

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** **sessão de medição** (sessão à parte, mesmas condições da §9)

**Files:**
- Create: `driver/lib/src/video/montage.dart`, `results/<data>-a13/video/{video.json,poster.png}` (MP4/WebM fora do git, na release)
- Modify: `driver/lib/src/commands/video_command.dart`
- Test: `driver/test/video/montage_test.dart`

**Interfaces:**
- `String pickFastestPaginated(Map<String, CellComparison> coldLarge, Map<String, CellStats> stats)` — entre os concorrentes que paginam (`ReaderSpec.paginated`), o de menor mediana `open-cold-text-stable` no `large`; o mesmo critério escolheu o concorrente do segundo dia (Task 20, F18g).
- `int pickMedianRun(List<double> runValues, double campaignMedian)` → índice da execução mais próxima da mediana da campanha (empate → a primeira).
- **[substituído pelo método de 2026-12-07]** ~~**Alinhamento (I13, decisão do coordenador):** a abertura fria não tem toque (é `am start`), então a parte da abertura alinha cada lado no **primeiro quadro da janela do app** (início do processo, o mesmo início da medida `open-cold`); a parte das viradas alinha cada lado no **quadro do toque** da primeira virada (círculo do `show_touches`). É a leitura do plano para "alinhados no quadro do toque de abertura" da §14.5, que não existe na abertura fria.~~ **Alinhamento (I13, decisão do coordenador):** a abertura fria não tem toque (é `am start`), então a parte da abertura alinha cada lado no **primeiro quadro da janela do app** (início do processo, o mesmo início da medida `open-cold`); a parte das viradas alinha cada lado no **instante `down`** da primeira virada, tirado do Perfetto `input` e convertido ao tempo do vídeo pela trilha Winscope (sem círculo do toque no vídeo da landing).
- `final class MontageCut { double leftStartS, rightStartS, durationS; }` e `List<String> montageArgs({required String left, required String right, required MontageCut open, required MontageCut turns, required String leftLabel, required String rightLabel, required String caption, required String endCard})` → argumentos do `ffmpeg`: por lado, dois `trim` (abertura a partir do primeiro quadro da janela; viradas a partir do toque da primeira virada, até o fim da 10ª), `setpts=PTS-STARTPTS` sem fator, `concat` das duas partes, `hstack`, `drawtext` dos rótulos (nome e versão), da legenda fixa e do cartão final com o número e o intervalo, saída 720 px de altura, sem mudar a velocidade. A espera parada entre a página estável e a primeira virada sai igual dos dois lados (o vídeo diz "corte" entre as partes); dentro de cada parte, nada é cortado.
- `video --campaign <c> --record|--montage`: `--record` grava 5 execuções de cada (abertura fria do `large` + 10 viradas, `screenrecord` 1080 × 2408 a 20 Mbit/s; se o codificador recusar, 720 × 1600, registrado); `--montage` mede `text-stable` de cada gravação, escolhe pela mediana da campanha e monta MP4 (H.264) e WebM (VP9) com alvo de ~5 MB (ajuste de `crf`) e o pôster PNG.

- [ ] **Step 1: Testes que falham:** `pickMedianRun([400, 420, 450, 380, 500], 430)` → índice 1 (420) — nunca o melhor nem o pior por regra; `montageArgs` contém `hstack`, `concat`, quatro `trim=start=` (os dois de abertura com os `startS` da janela, os dois de viradas com os do `down`), a legenda exata "Samsung Galaxy A13, build release, mesmo livro e mesmos gestos; execução mediana de 10" e nenhum `setpts` que acelere; `pickFastestPaginated` ignora `epub_view`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Decisão de publicar (§14.7).** Se a abertura fria do `large` não tem `galleyBetter` contra esse concorrente, o vídeo **não** é montado como argumento de velocidade: registrar em `video.json` (`published: false`, motivo) e, se houver outro cenário com margem clara, propor ao usuário a troca dita na legenda (decisão dele).
- [ ] **Step 6: Gravação no aparelho** (pedir USB + Wi-Fi desligado + modo avião). Antes de gravar, `doctor --campaign <c> --session-kind usb` de novo (o `--restore` da Task 20 devolveu os ajustes; sessão nova, F18h) e `install --campaign <c> --builds results/<c>/builds` se os hosts saíram; depois `--record`, `--montage`; conferir duração real, alinhamento (abertura no primeiro quadro da janela, viradas no `down` do Perfetto `input`), tamanho ≤ ~5 MB. Arquivos vão para a release junto com os da Task 20 (mesma aprovação).
- [ ] **Step 7:** `doctor --campaign <c> --restore`; `install --campaign <c> --uninstall-all` (fim da campanha, §9.1). **Commit** `feat(bench): vídeo lado a lado da landing`

---

### Task 22: Documentação, resultados e verificação final

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** só no Step 5, pelo usuário

**Files:**
- Create: `benchmark/competitors/readers/README.md`, `docs/comparativo-concorrentes-a13.md`
- Modify: `docs/PENDENCIAS.md`, `benchmark/README.md`

- [ ] **Step 1: `README.md` do harness.** Pré-requisitos (Flutter 3.50.1 ou o da `builds/toolchain.json`, Android SDK com `android-37`, `ffmpeg`, `apkanalyzer`), condições do aparelho (§9.1, com a lista de ajustes de interface), e o passo a passo para refazer **uma célula**: `prepare-books` → `build --host` → `campaign init` → `install` → `doctor` → `calibrate` → `run --scenario a --readers … --books …` → `analyze` → `report`. Nota do desvio de `books/prepare.dart` (comando `prepare-books`). O que fica fora do git e onde baixar.
- [ ] **Step 2: `docs/comparativo-concorrentes-a13.md`.** Uma página: data, aparelho, commit e tag, a tabela-resumo dos vereditos por métrica (só os números do `report.md`), as afirmações permitidas (pt e en) com a nota "medido num Samsung Galaxy A13, <data>; metodologia e dados: <link>", o estado do vídeo e o que não pode ser dito. Sem número que não esteja no `report.md`.
- [ ] **Step 3: `docs/PENDENCIAS.md`.**
  - Seção nova "Comparativo contra concorrentes (A13, <data>)": um item por métrica e célula em que o Galley perde ou não tem margem clara (número, concorrente, hipótese de causa, próximo passo); as decisões do plano e do coordenador (mediana zero sem razão; ordem de Williams; APK comparado direto, sem IC; quadros perdidos só entre leitores com animação comparável; margem do segundo dia; `turn-response` pelo Perfetto se `touchOverText` falhou; prepare como comando); a consequência da mediana zero para quadros perdidos (nenhuma afirmação de fluidez possível se o Galley perde 0) e a proposta de usar o p90 do intervalo entre apresentações (sempre > 0) como métrica de afirmação de fluidez numa campanha futura; a repetição da campanha depois do `xml` 7.2.0; e a decisão do gate contra concorrentes da 1.0 para o passo 4 do plano de publicação.
  - Itens existentes atualizados com referência: "Aparelho físico" (Android coberto em parte; iOS pendente), "Abertura de livros pequenos", "Estouros de fatia do agendador" (se houve quadros perdidos nas viradas), "Tamanho do APK"; em "Benchmark", o item "comparação com leitores que renderizam … ainda não existe" passa a apontar para o harness.
- [ ] **Step 4: `benchmark/README.md`.** Primeira linha da tabela "Aparelho físico" (data, A13, commit, abertura, quadros perdidos, PSS, link para o `report.md`) e uma seção curta apontando para `benchmark/competitors/readers/`.
- [ ] **Step 5: Reprodução por terceiro (§16.9).** Pedir ao usuário que refaça uma célula só com o `README.md` do harness; anotar o resultado (e corrigir o README se ele travar).
- [ ] **Step 6: Verificação**, todos com saída 0:
  - `git diff --stat main...HEAD -- lib pubspec.yaml test` vazio;
  - **§16.10 por inteiro (F15):** `git diff --name-only main...HEAD | grep -Ev '^(benchmark/competitors/readers/|docs/|benchmark/README\.md$)'` vazio (pega `example/pubspec.lock` e `benchmark/size/*/pubspec.lock`, que nunca entram);
  - na raiz, como o CI: `dart format --output=none --set-exit-if-changed .` (repo inteiro, hosts e driver incluídos);
  - no driver: `dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart test`;
  - em cada host: `flutter analyze --fatal-infos` (e `flutter test` no `baseline`);
  - na raiz: `flutter analyze --fatal-infos && flutter test --exclude-tags heavy,golden`;
  - `cd benchmark && dart analyze --fatal-infos && dart test -x slow`.
- [ ] **Step 7: Commit** `docs(bench): resultados do comparativo, pendências e checklist de aparelho`

---

## Ordem e paralelismo

Até 3 tasks por onda, em worktrees separados, integradas na ordem do número; no máximo **2 builds Gradle ao mesmo tempo** (a 3ª task de uma onda com dois hosts é lógica pura). Nenhum par de uma onda edita o mesmo arquivo. Tasks de aparelho nunca rodam em paralelo entre si.

| Onda | Task | Arquivos que edita | Depende de | Aparelho |
|---|---|---|---|---|
| O1 | 1 | `driver/` (base, `bin/`, `config/`, `data/`, `build/`, esqueletos de `commands/`), `campaign.yaml` | — | não |
| O1 | 2 | `hosts/baseline/**` | — | não |
| O2 | 3 | `driver/lib/src/books/{prepare_book,book_checks}.dart`, `prepare_books_command.dart`, `books/manifest.json` | 1 | não |
| O2 | 4 | `hosts/galley/**`, `builds/galley.json` | 1, 2 | não |
| O2 | 5 | `hosts/flutter_readium/**`, `builds/flutter_readium.json` | 1, 2 | não |
| O3 | 6 | `hosts/flutter_epub_viewer/**`, `builds/flutter_epub_viewer.json` | 1, 2 | não |
| O3 | 7 | `hosts/epub_view/**`, `builds/epub_view.json` | 1, 2 | não |
| O3 | 8 | `driver/lib/src/analysis/{video_frames,ink,timeline,time_to_text}.dart`, `test/support/frames.dart` | 1 | não |
| O4 | 9 | `hosts/cosmos_epub/**`, `builds/cosmos_epub.*` | 1, 2 | não |
| O4 | 10 | `driver/lib/src/analysis/gestures_video.dart` | 8 | não |
| O4 | 11 | `perfetto/**`, `driver/lib/src/analysis/{presentations,cpu,trace_processor}.dart`, `campaign.yaml` (`tools`) | 1 | não |
| O5 | 12 | `builds/**`, `campaign.yaml` (`readers`) | 2, 4–7, 9 | não |
| O5 | 13 | `driver/lib/src/analysis/{meminfo,app_processes,apk_size}.dart` | 1 | não |
| O5 | 14 | `driver/lib/src/stats/**` | 1, 11 | não |
| O6 | 16 | `driver/lib/src/device/**`, `device/**`, `{doctor,install}_command.dart`, `test/support/{fake_device,fake_clock}.dart`, `hosts_consistency_test.dart` | 1, 3, 8, 12, 13 | Wi-Fi |
| O7 | 17 | `driver/lib/src/run/**` (com `run_detail.dart`, `calibration_file.dart`), `{run,analyze}_command.dart`, `test/support/fake_device.dart` (acréscimos) | 8, 10, 11, 13, 16 | Wi-Fi |
| O8 | 15 | `driver/lib/src/report/**`, `report_command.dart` | 11, 12, 14, 17 | não |
| O8 | 18 | `calibration.json`, `chars*`, `calibrate_command.dart`, `hosts/*/lib/reader_page.dart` (`kFontScale`), `builds/<id>.json` dos hosts recompilados, `campaign.yaml` (limiares e `day2Rule`, congelados no Step 10), fixtures reais e testes das 11 e 13, `results/<data>-a13/{campaign.json,sessions/,screens/}` | 17 | Wi-Fi |
| O9 | 19 | `results/<data>-a13/**` (brutos, `builds/`, `campaign.json`) | 18 | **medição** |
| O10 | 20 | `results/<data>-a13/{day2/**,report.md,claims.json,campaign.json}`, `pack_command.dart` | 15, 19 | **medição** |
| O11 | 21 | `driver/lib/src/video/**`, `video_command.dart`, `results/<data>-a13/video/` | 20 | **medição** |
| O12 | 22 | `readers/README.md`, `docs/comparativo-concorrentes-a13.md`, `docs/PENDENCIAS.md`, `benchmark/README.md` | 21 | usuário (Step 5) |

- **Conferência:** `campaign.yaml` está nas Tasks 1 (O1), 11 (O4, só `tools`), 12 (O5, só `readers`) e 18 (O8): uma por onda; depois do Step 10 da 18 ele fica congelado. `builds/` é escrito por host nas O2–O4 (arquivos distintos), reescrito inteiro na 12 (O5) e, por host, na 18 (recompilação de `kFontScale`); a 19 reconstrói os APKs com `build --out results/<data>-a13/builds` (F12), então os `builds/*.json` versionados não mudam, e o `campaign freeze` tira o `apkSha256` dessa pasta. `hosts/*/lib/reader_page.dart` só volta a mudar na 18. As fixtures e testes das Tasks 11 e 13 voltam a mudar só na 18; a 15, na mesma onda, edita só `report/**` e o seu comando.
- **Mudanças de dependência na revisão:** a 15 passou a depender da 17 (o `RunDetail` é definido onde é produzido) e foi da O6 para a O8, ao lado da 18 (lógica pura × aparelho, arquivos distintos); a 16 passou a depender da 3 (livros em `.books/`) e da 8 (`Rect`).
- **Mudanças da varredura pré-execução (F1–F18):** nenhuma task mudou de onda. A 14 passou a depender da 11 (regra de comparabilidade, F6; a 11 está na O4, antes). `FakeDevice`/`FakeClock` nascem na 16 (O6), que já os usa, e a 17 só os estende (F2). `CalibrationFile` nasce na 17, que o consome; a 18 só o preenche. O `campaign.json` nasce no `campaign init` da 18 e é congelado no `campaign freeze` da 19 (F5).
- **Worktree único para o aparelho (I15):** as Tasks 16–21 rodam num só worktree, onde `.books/`, `.tools/`, os APKs e `results/**/raw/` (fora do git) existem; a 15, se rodar em paralelo com a 18, usa worktree próprio (não precisa desses arquivos).
- **Portão da O5:** a Task 12 decide toolchain e leitores. Se ela recuar para 3.47.5, as Tasks 16 em diante usam os builds novos; se parar (Steps 2/4), nada de aparelho começa sem o usuário.
- **Revisão:** tasks de opus com revisor opus; 1, 2, 4, 13, 15, 21 e 22 com revisor opus apesar de sonnet na implementação (dados que sustentam afirmações públicas); 3, 6, 7 e 9 com revisor sonnet.
- **PR:** um só, no fim, com o `report.md`, o link da release (se aprovada) e a lista de afirmações; abrir é decisão do usuário.

## Autorrevisão (cobertura do spec)

| Requisito do spec | Task |
|---|---|
| §5 toolchain 3.50.1, commit do 0.1.0 (`xml` 6.6.1), sem dependência no pacote, host só com API pública | 4, 12, 19 (Step 1), 22 (Step 6) |
| §7.1 leitores e versões, `baseline` | 2, 4–7, 9 |
| §7.2 `flutter create` igual, `applicationId`, configuração única com volta ao template, casca igual, intent `book`/`mode`/`autoOpen`, livro pelo arquivo, `pm clear`/posição inicial, nada além do leitor | 2, 4–9, 12, 16 (consistência), 17 |
| §7.3 API de cada concorrente; `cosmos_epub` com `initialize` no tempo; falha registrada | 4–7, 9 |
| §7.4 ±15% de caracteres, fonte efetiva, diferenças de condição | 18, 15 |
| §8 quatro livros, capa fora, `sha256`, conferência `ja`/`ar` | 3 |
| §9.1 rede, operação por adb, ajustes da interface, carga, tela, animações, Samsung, instantâneo | 16, 19 |
| §9.2 portão de temperatura, repouso, 10 válidas, ordem por quadrado latino equilibrado (Williams, §9.2 revisada), inválida por temperatura, retomada em vários dias | 16, 17, 19 |
| §10.1 gestos por script, marcadores, `trace_marker` e plano B | 16, 11, 18 |
| §10.2 vídeo (quadros esparsos, linha do tempo e segmentos), início frio/quente, `text-stable`/`first-ink`, conferência de página, calibração "atraso conhecido", 3 execuções à mão | 8, 16, 17, 18, 19 (Step 3) |
| §10.3 `turn-response`, `turn-settle` secundária, página 31 | 10, 17, 18 |
| §10.4 SurfaceFlinger por camada (FrameTimeline ou `BufferTX`), janela, quadro perdido, apresentados × esperados, medidas por sequência, conferência cruzada | 11, 15, 18 |
| §10.5 rolagem, distância por swipe | 10, 17 |
| §10.6 `TOTAL PSS` somando processos da WebView, `baseline` medido no cenário A, acrescentado pelo leitor | 1, 13, 15, 17, 18 |
| §10.7 CPU por `sched`, abertura com Perfetto, `/proc/<pid>/stat` | 11, 17 |
| §10.8 APK, delta, nota da WebView, comparação determinística | 13, 14, 15, 17 (F) |
| §10.9 plano A–F | 1 (`campaign.yaml`), 17, 19 |
| §10.10 capturas por escrita | 18 |
| §11 estatística, margem clara, fator, generalização, métricas elegíveis, segundo dia e margem que passa a valer | 14, 20 |
| §12 layout, driver em Dart com os comandos, tag, `pubspec.lock` e análise por host | 1, 2, 4–9, 19 (tag) — desvio: `books/prepare.dart` virou `prepare-books` |
| §13 `campaign.json`, `runs.csv`, `runs/`, `frames/`, `screens/`, `report.md`, brutos na release | 1, 8, 15, 17, 18, 20 |
| §14 vídeo: concorrente, execução mediana, montagem (alinhamento da decisão do coordenador), saídas, não publicar sem margem | 21 |
| §15 `claims.json`, "leve", PENDENCIAS, `benchmark/README.md`, 1.0 | 14, 22 |
| §16 critérios 1–10 | 1: 12 · 2: 16, 19 · 3: 18, 19 · 4: 19 · 5: 20 · 6: 20 · 7: 14, 21 · 8: 22 · 9: 22 · 10: 22 |
| §17 riscos: readium, cosmos, AOT, térmica, Samsung, WebView, swap, `screenrecord`, `trace_marker`, camadas | 5, 9, 4–12, 16, 17, 18, 19, 21 |

**Nomes conferidos entre as tasks:**
- `ProcessRunner`: Tasks 1, 8, 11, 16; `ProcessStarter`: Task 1 → 8 (F4).
- `Thresholds`, `ThermalSpec`, `StatsSpec` (com `marginHi`/`marginLo`/`day2Rule`), `ToolsSpec` (com URL e dois `sha256`), `Scenario` (`cliName`/`parse`), `HostSpec`, `ReaderSpec.enabled`, `thresholdsSha256`: Task 1 → 8, 10, 11, 12, 14, 15, 16, 17, 19.
- `lastRound`, `rewriteRuns`, `CampaignInfo.frozen`/`apkSha256`/`thresholdOverrides`/`sessions`, comando `campaign init|freeze`, `build --out`: Task 1 → 15, 16, 17, 18, 19, 20.
- `Rect`, `FrameSummary` (com `changedOutsideBand`), `InkMask`, `iou`, `rowProfile`, `summarizeFrames`, `extractFrames`: Task 8 → 10, 16 (`Rect`), 17; `TouchSignature`, `touchPresent`: Task 8 → 10, 18; `TimelineEvent`, `VideoTimeline`, `alignTimeline`, `Segment`, `segmentBetween`, `measureOpen`: Task 8 → 10, 16, 17, 21.
- `measureGestures` (com `expectedGestures`), `GestureTiming`: Task 10 → 17.
- `analyzeGesture`, `GestureJank`, `summarizeJank`, `SequenceJank`, `jankComparable`, `JankSource`, `crossCheckDiverges`, `parseMarkers`, `firstInputPerGesture`, `ensureTraceProcessor`: Task 11 → 14 (regra de `jankComparable` em `cellJankComparable`), 15, 17, 18.
- `appPids`, `totalPssKb`, `sumApp`, `measureApk`, `apkDeltas`: Task 13 → 17.
- `cellStats`, `compareCell`, `classifyCell`, `CellState`, `CellComparison.unavailable`, `cellJankComparable`, `CellKey` (com `scenario`), `compareDeterministic`, `MarginSpec`, `marginAfterDay2`, `dayDeviation`, `worstOfDays`, `claimMetrics`, `allowedClaims`: Task 14 → 15, 20, 21.
- `Device`, `Clock`, `FakeDevice`, `FakeClock`, `press`, `pmClear`, `roiHash`, `waitStable`, `StableWait`, `pushBook`, `waitForGate`, `decideMidRun` (com o teto em repouso), `ThermalReading`, `captureConditions`: Task 16 → 17, 18, 19.
- `roundOrder`, `williamsCycle`, `runCampaign`, `RunDetail` (com os serializadores dos tipos aninhados), `CalibrationFile`, `geometryFor`, `stableRoi`: Task 17 → 15 (`RunDetail`), 18 (`CalibrationFile`), 19, 20, 21.
