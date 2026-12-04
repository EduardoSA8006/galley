# Galley — Comparativo contra leitores concorrentes no Android: plano de implementação

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Montar o harness de `benchmark/competitors/readers/` (hosts, driver, análise, relatório), rodar a campanha de medição no Galaxy A13 e entregar `report.md`, `claims.json`, o vídeo da landing e as atualizações de PENDENCIAS e do `benchmark/README.md`.

**Architecture:**
- **Hosts:** um app Flutter mínimo por leitor (`hosts/<id>/`), todos criados do mesmo `baseline`, com a mesma casca (`lib/bench_shell.dart` e `MainActivity.kt` idênticos) e a mesma configuração Android; só `lib/reader_page.dart` e a dependência mudam.
- **Driver:** pacote Dart `galley_bench_readers` (`driver/`), CLI `bench_readers` com um comando por arquivo. A lógica pura (análise de vídeo, quadros do SurfaceFlinger, PSS, estatística, relatório) fica separada da camada de aparelho (`adb`, `ffmpeg`, `trace_processor_shell`), que é injetável para os testes.
- **Medição de fora:** `screenrecord` para tempo até o texto e viradas; Perfetto para quadros perdidos e CPU; `dumpsys meminfo` para PSS; o APK no PC. Os gestos saem de scripts de shell empurrados ao aparelho.

**Tech Stack:** Flutter 3.50.1 estável (Dart 3.14.0) em todos os hosts, build release arm64. Driver em Dart (`args`, `yaml`, `archive`, `crypto`, `path`, `galley_benchmark` por `path` para reaproveitar `bootstrapMedianRatio`, `loadManifest`, `CorpusFetcher` e `ZipWriter`). Ferramentas externas: `adb`, `ffmpeg`/`ffprobe`, `apkanalyzer`, `trace_processor_shell` (versão e `sha256` fixados).

**Spec:** `docs/superpowers/specs/2026-12-04-galley-comparativo-concorrentes-design.md` (aprovado em 2026-12-04). Os executores leem o spec junto com este plano.
- Decisões [U] são inegociáveis; [A] valem.
- O que a §18 deixa a quem implementa e as adaptações do plano: **(decisão do plano)**.
- Modelo de formato: `docs/superpowers/plans/2026-12-03-galley-sp7b-busca-tts.md`.

## Global Constraints

- **Nada muda no pacote `galley`:** `lib/`, `pubspec.yaml` da raiz e `test/` intocados. O PR traz só `benchmark/competitors/readers/`, `docs/` e `benchmark/README.md` (§16.10). Sem workflow novo de CI (§3: não é gate).
- **Anti-meta:** não ajustar o Galley para o benchmark antes de medir; não alterar código de concorrente (patch, fork) para compilar ou acelerar — falha de build é resultado registrado [U].
- **Toolchain único [U]:** Flutter 3.50.1 (Dart 3.14.0) em todos os hosts, build `flutter build apk --release --split-per-abi --target-platform android-arm64`. Misturar toolchains numa campanha é proibido. Recuo para 3.47.5 só pela regra da §17 (Task 12).
- **Configuração Android única [A]:** AGP 9.1.1+, Gradle 9.3.1+, Kotlin 2.3+, `compileSdk` 37+, `minSdk` 24, core library desugaring, `MainActivity` estendendo `FlutterFragmentActivity`, R8 e encolhimento do template. Só o host que não compilar volta ao template, registrado.
- **Hosts:** `applicationId` `online.eduardoalves.galleybench.<leitor>`; `publish_to: none`; `pubspec.lock` commitado; versões exatas (`flutter_epub_viewer: 2.2.1`, `flutter_readium: 0.10.2`, `epub_view: 3.3.0`, `cosmos_epub: 1.0.1`); host do Galley por `path` e só `package:galley/galley.dart`; nenhum pacote além do leitor (sem `path_provider`: o caminho vem do canal da activity).
- **Livros:** `small` = `pg-frankenstein`, `large` = `pg-war-and-peace`, `ja` = `pg-rashomon`, `ar` = `es-regime-anticancer-arabic`; edição de benchmark sem a capa só-imagem no spine; bytes fora do git, `sha256` no `books/manifest.json`.
- **Aparelho [U]:** Galaxy A13 (SM-A135M), Android 14, 1080 × 2408 a 60 Hz, sem root. O agente opera por adb (instalar, `pm clear`, `settings put` com instantâneo e restauração, `input`, `screencap`/`screenrecord`, Perfetto). Compilar e sondar: adb por Wi-Fi (`192.168.40.3:46579`). **Sessões de medição válidas:** adb por USB + Wi-Fi desligado + modo avião, trocados pelo usuário quando o agente pedir.
- **Limiares do spec:** IoU `text-stable` ≥ 0,90; conferência de página ≥ 0,85; `first-ink` > 0,5% dos pixels da ROI; quadro final estável = 3 s sem mudança; `turn-settle` fecha em 300 ms parados; janela de animação fecha em 200 ms sem apresentação; quadro perdido = intervalo > 1,5 × 16,67 ms, conta `round(intervalo / 16,67) − 1`.
- **Gestos:** virada = swipe horizontal de 720 px em 150 ms; rolagem = swipe vertical de 1.200 px em 200 ms; um gesto a cada 1,5 s; 30 por sequência; faixa do gesto ±80 px fora da ROI.
- **Controles:** portão CPU ≤ repouso + 3 °C, bateria ≤ repouso + 2 °C, `Thermal Status: 0`, consulta a cada 15 s, até 10 min; repouso mínimo de 30 s; bateria ≥ 80%; 10 execuções válidas por célula; ordem que gira e se inverte nas rodadas pares.
- **Estatística:** mediana + intervalo de ordem (2º e 9º de 10); razão concorrente ÷ Galley com IC 95% por bootstrap percentil, 10.000 reamostragens, semente fixa; margem clara = IC inteiro ≥ 1,10 ou ≤ 0,91 **e** intervalos de ordem sem sobreposição; fator anunciado = limite inferior do IC arredondado para baixo com uma casa; "várias vezes" só com limite ≥ 2.
- **Fora do git [A]:** vídeos das execuções e traces Perfetto (release `bench-competitors-<data>` do GitHub, com `sha256` no `campaign.json`). Dentro: `report.md`, `campaign.json`, `runs.csv`, `runs/`, `frames/`, `screens/`.
- Comentários e docs em pt-BR; commits `tipo(escopo): descrição` em português; sem push (o PR é decisão do usuário).
- `dart format --output=none --set-exit-if-changed .`, `dart analyze --fatal-infos` e `dart test` verdes no driver em todo commit; `flutter analyze --fatal-infos` verde em cada host tocado.
- A suíte do pacote continua verde: `flutter test --exclude-tags heavy,golden` na raiz e `cd benchmark && dart test -x slow` antes do commit final (Task 22).

## Review Focus

1. **Execução que não chega a uma página estável** (crash do host, tela de erro do leitor, gravação que termina antes de 3 s parados, spinner que nunca some): a execução é **inválida com motivo**, nunca um número. (Tasks 8 e 17.)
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
  calibration.json                  ROI, faixas, botão, limiares, assinatura do toque, fonte por leitor (18)
  books/manifest.json               id → corpus, sha256 de origem e da edição (3)
  builds/<host>.json, <host>.log    resultado de build por host; toolchain.json (2, 4–9, 12)
  hosts/{baseline,galley,flutter_epub_viewer,flutter_readium,epub_view,cosmos_epub}/  (2, 4–9)
  device/gestures.sh, open_warm.sh  gestos e marcadores, empurrados ao aparelho (16)
  perfetto/reading.pbtxt, open.pbtxt, layers.sql, input.sql, cpu.sql, clock.sql  (11)
  driver/
    bin/bench_readers.dart          registra os comandos (1)
    lib/src/paths.dart              readersRoot, caminhos (1)
    lib/src/config/campaign_config.dart  (1)
    lib/src/data/run_record.dart, runs_csv.dart, campaign_info.dart  (1)
    lib/src/build/gradle_versions.dart, build_host.dart  (1)
    lib/src/books/prepare_book.dart, book_checks.dart, chars.dart  (3; chars 18)
    lib/src/analysis/video_frames.dart, ink.dart, time_to_text.dart  (8)
    lib/src/analysis/gestures_video.dart  (10)
    lib/src/analysis/presentations.dart, cpu.dart, trace_processor.dart  (11)
    lib/src/analysis/meminfo.dart, app_processes.dart, apk_size.dart  (13)
    lib/src/stats/comparison.dart, claims.dart  (14)
    lib/src/report/report.dart  (15)
    lib/src/device/adb.dart, device.dart, conditions.dart, thermal_gate.dart  (16)
    lib/src/run/schedule.dart, runner.dart, scenarios.dart  (17)
    lib/src/video/montage.dart  (21)
    lib/src/commands/<nome>_command.dart  um por comando (1 cria os esqueletos; cada task preenche o seu)
    test/…  espelha lib/src; fixtures em test/fixtures/
  results/<data>-a13/               campaign.json, runs.csv, runs/, frames/, screens/, report.md, claims.json (19–21)
docs/comparativo-concorrentes-a13.md  resumo dos resultados para a landing (22)
```

**Comandos (decisão do plano).** A Task 1 cria `bin/bench_readers.dart` com todos os comandos registrados num `CommandRunner` (`package:args`), cada um num arquivo próprio que lança `UnimplementedError('Task N')` até a sua task: `build`, `prepare-books`, `doctor`, `install`, `calibrate`, `chars`, `run`, `analyze`, `report`, `video`, `pack`. Assim nenhuma task depois da 1 edita o `bin/`.

**`books/prepare.dart` (decisão do plano, desvio de caminho da §12):** a lógica fica no driver (`prepare-books`), porque um script solto em `books/` não tem `pubspec` para importar `archive` e o `ZipWriter`; `books/` guarda só o `manifest.json`. O `README.md` do harness diz isso.

**Convenções de teste.**
- Toda lógica pura testada com fixtures em `driver/test/fixtures/`, sem aparelho. Quadros de vídeo sintéticos montados por `test/support/frames.dart` (`syntheticFrame(width, height, {List<Rect> inkBoxes, int background = 255})`).
- A camada de aparelho é a interface `Device` (Task 16); os testes do orquestrador usam `FakeDevice`, que devolve saídas gravadas.
- Testes que chamam `ffmpeg` ou `trace_processor_shell` têm a tag `tools` e pulam (`skip:`) se a ferramenta não estiver no `PATH`/cache; o `dart_test.yaml` do driver declara a tag.
- "FAIL esperado" = símbolo inexistente ou asserção com a mensagem indicada.
- Comandos de verificação do driver, sempre dentro de `benchmark/competitors/readers/driver/`, com o `dart` do Flutter 3.50.1: `dart pub get && dart format --output=none --set-exit-if-changed . && dart analyze --fatal-infos && dart test`.

**Marcação de aparelho em cada task:** **Aparelho: não** · **Aparelho: Wi-Fi** (o agente opera, sem pedir nada ao usuário além da lista de ajustes de interface) · **Aparelho: sessão de medição** (o agente pede ao usuário USB + Wi-Fi desligado + modo avião e espera a confirmação).

---

### Task 1: Pacote do driver, `campaign.yaml`, dados brutos e comando `build`

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** não

**Files:**
- Create: `driver/pubspec.yaml`, `driver/analysis_options.yaml`, `driver/dart_test.yaml`, `driver/bin/bench_readers.dart`, `driver/lib/src/paths.dart`, `driver/lib/src/config/campaign_config.dart`, `driver/lib/src/data/{run_record,runs_csv,campaign_info}.dart`, `driver/lib/src/build/{gradle_versions,build_host}.dart`, `driver/lib/src/commands/*_command.dart` (11 esqueletos), `campaign.yaml`, `.gitignore` do harness (`.books/`, `.tools/`, `results/*/raw/`, `results/*/release/`, `results/*/video/*.mp4`, `results/*/video/*.webm`)
- Test: `driver/test/config/campaign_config_test.dart`, `driver/test/data/runs_csv_test.dart`, `driver/test/build/gradle_versions_test.dart`

(Caminhos relativos a `benchmark/competitors/readers/`.)

**Interfaces:**
- `pubspec.yaml`: `name: galley_bench_readers`, `publish_to: none`, `sdk: ">=3.13.0 <4.0.0"`; deps `args: ^2.7.0`, `yaml: ^3.1.4`, `archive: ^4.7.1`, `crypto: ^3.0.8`, `path: ^1.9.1`, `galley_benchmark: {path: ../../..}`; dev `test: ^1.25.0`, `flutter_lints: ^6.0.0`. Todas as dependências do driver entram aqui; nenhuma task depois acrescenta outra sem registrar no relatório.
- `analysis_options.yaml`: `include: ../../../../analysis_options.yaml` (como o `epubx_runner`). `dart_test.yaml`: tag `tools`.
- `Directory readersRoot()` (pai do pacote do driver, achado a partir de `Platform.script`); `String hostDir(String id)`, `String resultsDir(String campaign)`.
- **`final class CampaignConfig`** com `static CampaignConfig load(String path)`:
  - `List<ReaderSpec> readers` — `ReaderSpec(id, package, version, {paginated, scroll})`; `package` = `online.eduardoalves.galleybench.<id>`;
  - `List<BookSpec> books` — `BookSpec(id, corpusId)`;
  - `Map<Scenario, ScenarioSpec> scenarios`, `enum Scenario { a, b, c, d, eVideo, ePerfetto, f }` com `books` e `readers` (`all`, `paginated`, `scroll`) da tabela §10.9;
  - `int repetitions` (10), `Thresholds` (`iouStable 0.90`, `iouReference 0.85`, `inkFraction 0.005`, `stableHoldMs 3000`, `settleQuietMs 300`, `animationGapMs 200`, `vsyncMs 16.67`, `dropFactor 1.5`, `diffThreshold` em níveis de cinza, valor inicial 2.0, ajustado na Task 18);
  - `GestureSpec turn(720, 150)`, `GestureSpec scroll(1200, 200)`, `cadenceMs 1500`, `gesturesPerSequence 30`, `bandHalfPx 80`;
  - `ThermalSpec(cpuDeltaC 3, battDeltaC 2, pollS 15, maxWaitS 600, minRestS 30, minBatteryPct 80)`;
  - `StatsSpec(resamples 10000, seed 20261204)`;
  - `ToolsSpec(traceProcessorVersion, traceProcessorSha256)` (preenchidos na Task 11).
  - Lança `FormatException` com o caminho da chave em campo ausente ou inválido.
- **`final class RunRecord`** com os campos da §13, na ordem: `session`, `round`, `orderPos`, `reader`, `readerVersion`, `book`, `scenario`, `metric`, `value` (`double?`), `unit`, `runId`, `valid`, `invalidReason`, `cpuTempStart`, `cpuTempEnd`, `battTempStart`, `battLevel`, `charging`, `timestamp`.
  - `runs.csv` tem **uma linha por medida e por execução**: métricas por gesto entram como agregado da execução (mediana por gesto, soma, fração); o detalhe por gesto fica em `runs/<run_id>.json` (decisão do plano).
  - Execução inválida grava **uma** linha com `metric = 'run'`, `value = null`, `valid = false` e o motivo.
- `runs_csv.dart`: `void appendRuns(File f, List<RunRecord> rs)` (cria o cabeçalho se o arquivo não existe; nunca reescreve linhas), `List<RunRecord> readRuns(File f)`, `int validRuns(List<RunRecord> rs, {required String reader, required String book, required Scenario scenario})` (conta `runId` distintos com `valid`).
- `campaign_info.dart`: `final class CampaignInfo` (os campos da §13 para `campaign.json`, com `sessions: List<SessionInfo>`, `buildFailures`, `conditionDifferences`, `thresholds`, `seed`, `assets: Map<String, String>` nome → sha256) com `toJson`/`fromJson` e `void addSession(SessionInfo s)`.
- `gradle_versions.dart`: `AndroidToolchain parseAndroidToolchain({required String settingsGradle, required String wrapperProperties, required String appBuildGradle})` → `(agp, gradle, kotlin, compileSdk, minSdk, desugaring: bool, fragmentActivity: bool)`; o último lido do `MainActivity.kt` por parâmetro opcional `mainActivity`.
- `build_host.dart`: `Future<BuildResult> buildHost(String id, {required ProcessRunner run})` — `flutter --version --machine`, `flutter pub get`, `flutter build apk --release --split-per-abi --target-platform android-arm64`; grava `builds/<id>.json` (`host`, `flutter`, `dart`, toolchain Android, `config: unified|template`, `ok`, `reason`, `apk`, `apkSha256`, `durationS`) e, só em falha, `builds/<id>.log` (o log inteiro). Falha cujo log contém `linearscan.cc` ganha `reason: 'dart-aot-64917'`.
- `typedef ProcessRunner = Future<ProcessResult> Function(String exe, List<String> args, {String? workingDirectory});` (usado também pelas Tasks 8, 11, 16).
- Comando `build --host <id>|--all`.

- [ ] **Step 1: Testes que falham**
  - `campaign_config_test`: o `campaign.yaml` do repositório carrega; 5 leitores + `baseline` fora da lista de leitores (é host, não leitor); `epub_view` com `paginated: false, scroll: true`; cenário `c` só com paginados e livros `large`, `ja`, `ar`; `eVideo` só `large`; `repetitions == 10`; YAML sem `thresholds.iouStable` → `FormatException` contendo `thresholds.iouStable`.
  - `runs_csv_test`: `appendRuns` duas vezes no mesmo arquivo → um cabeçalho, linhas na ordem; ida e volta preserva `value == null` e `invalidReason`; `validRuns` conta 2 para dois `runId` válidos com 3 métricas cada e ignora um inválido.
  - `gradle_versions_test`: fixture do `size/with_galley` (copiada para `test/fixtures/gradle/`) → `agp '9.1.0'`, `gradle '9.3.1'`, `kotlin '2.4.0'`, `compileSdk` `null` (vem do Flutter) e `fragmentActivity false`; fixture da configuração única → `9.1.1`, `37`, `desugaring true`, `fragmentActivity true`.
  - `build_host` com `ProcessRunner` falso: saída do `gen_snapshot` com `linearscan.cc` → `ok false`, `reason 'dart-aot-64917'`, `.log` escrito.
- [ ] **Step 2:** FAIL (`dart test`).
- [ ] **Step 3:** Implementar; `campaign.yaml` com os valores da §§7.1, 8, 9, 10.9, 11 e os do `Thresholds` acima.
- [ ] **Step 4:** PASS + `dart format`/`dart analyze --fatal-infos`; `dart run bin/bench_readers.dart --help` lista os 11 comandos.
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
- **`lib/reader_page.dart` do baseline:** `blank` → tela vazia com o fundo; `delay` → mostra o texto fixo "Calibração 500 ms" depois de exatamente 500 ms, medido com `Stopwatch` (o `Timer` reagenda se disparar cedo).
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
- [ ] **Step 4: Sonda de build.** `flutter analyze --fatal-infos && flutter test`; depois `flutter build apk --release --split-per-abi --target-platform android-arm64`. Sai `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. Se a configuração única não montar no 3.50.1 (o plugin Gradle do Flutter recusa o AGP 9.1.1, por exemplo), **parar e relatar**: isso derruba a §7.2 para todos e é decisão do coordenador com o usuário.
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
- Comando `prepare-books --out <dir> [--update-manifest]`: baixa pelo `CorpusFetcher(cacheDir: <repo>/.corpus-cache)` com o `corpus/manifest.json` da raiz, prepara, confere `benchSha256` (diverge → sai 1, salvo `--update-manifest`), roda as conferências da §8 (`ja` sem vertical, `ar` com `rtl`) e sai 1 se alguma falhar.

- [ ] **Step 1: Testes que falham** (EPUBs montados no teste com o `ZipWriter`):
  - capa só com `<img>` no spine[0] → `removedIdref == 'cover'`, o OPF de saída é o de entrada menos a linha do `itemref`, as outras entradas têm os mesmos bytes descomprimidos;
  - spine[0] com `<p>Capa</p>` + `<img>` → nada sai (`removedIdref == null`);
  - capa SVG (`<svg><image …/></svg>`) → sai;
  - duas chamadas com a mesma entrada → `sha256` igual; a primeira entrada do zip é `mimetype`, método 0;
  - `declaresVerticalWriting` → `true` para `p { -epub-writing-mode: vertical-rl }`, `false` para `horizontal-tb`;
  - `pageProgressionDirection` → `'rtl'` e `null`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar.
- [ ] **Step 4: Rodar de verdade.** `dart run bin/bench_readers.dart prepare-books --out ../.books --update-manifest` (a pasta `.books/` já está no `.gitignore` da Task 1). Conferir: o `ja` não é vertical e o `ar` é `rtl`; se algum falhar, trocar por outro do corpus com o mesmo papel (tags `cjk`/`rtl`) e registrar o motivo no relatório. Rodar de novo sem `--update-manifest` → sai 0 (determinístico).
- [ ] **Step 5:** PASS. **Commit** `feat(bench): edição de benchmark dos quatro livros do comparativo`

---

### Tasks 4 a 9: sondas de build dos hosts (uma por leitor)

Regras comuns às seis (Tasks 4, 5, 6, 7 e 9 são leitores; a 12 consolida):
- Copiar `hosts/baseline/` para `hosts/<id>/`, trocar só: `name` (`bench_<id>`), `applicationId`/`namespace`/pasta do `MainActivity.kt`, a dependência do leitor (versão exata) e `lib/reader_page.dart`. `bench_shell.dart` e o corpo do `MainActivity.kt` ficam idênticos (a Task 16 tem o teste de consistência que confere).
- `reader_page.dart` define `const double kFontScale = 1.0;` (ajustado só na Task 18, pela API do leitor) e abre **pelo arquivo** (`launch.bookPath`), na posição inicial, tema claro, preferências padrão.
- `flutter analyze --fatal-infos`, depois `dart run ../../driver/bin/bench_readers.dart build --host <id>` (grava `builds/<id>.json`).
- **Se falhar com a configuração única:** registrar o log; tentar o mesmo host com o template do `flutter create` 3.50.1 (só para ele) e gravar `config: template`. Nunca patch nem fork do concorrente; nunca outro Flutter só para ele.
- **Se a falha for o crash do AOT** (`reason: dart-aot-64917`): achar o gatilho pelo log do `gen_snapshot` (função na pilha). No código do host ou do harness → contornar a forma do código, como em `benchmark/bin/bench_runner.dart`. Dentro do concorrente → **parar** e entregar à Task 12 (a regra da §17 recua a campanha inteira). Dentro de `lib/` do Galley → **parar e relatar**: a §17 manda contornar no nosso código e a §16.10 proíbe mexer em `lib/`; é decisão do usuário.
- Sem aparelho: o primeiro contato com o A13 é a Task 18.
- Commit por host: `feat(bench): host do <leitor> no comparativo` (com `builds/<id>.json` e, se houver, o `.log`).

### Task 4: Host do Galley e builds release do 3.50.1

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** não

**Files:** Create `hosts/galley/**`, `builds/galley.json`

**Interfaces:**
- Consumes: casca da Task 2; `build` da Task 1.
- `pubspec.yaml`: `galley: {path: ../../../..}`.
- `reader_page.dart`: `EpubBook.open(launch.bookPath)`; `GalleyController(layout: GalleyLayout(mode: launch.mode == BenchMode.scroll ? ReadingMode.scroll : ReadingMode.singlePage))`; `controller.open(book)`; `GalleyReader(controller: controller, transition: PageTransitions.slide)`; `dispose` descarta o controller. Fundo da casca = fundo do tema padrão do Galley.

- [ ] **Step 1:** Criar o host pelas regras comuns.
- [ ] **Step 2:** `flutter analyze --fatal-infos` e `build --host galley`.
- [ ] **Step 3: Pré-condição da §17.** `cd example && flutter build apk --release --target-platform android-arm64` e `cd benchmark/size/with_galley && flutter build apk --release --split-per-abi --target-platform android-arm64` no 3.50.1. Resultado no relatório; o crash em `lib/` segue a regra comum.
- [ ] **Step 4: Commit** `feat(bench): host do Galley no comparativo`

### Task 5: Host do `flutter_readium` (maior risco de build)

**Modelo sugerido:** opus · **Aparelho:** não

**Files:** Create `hosts/flutter_readium/**`, `builds/flutter_readium.json`

**Interfaces:**
- `flutter_readium: 0.10.2`. `reader_page.dart`: `openPublication(launch.bookPath)` + `ReadiumReaderWidget` com `EPUBPreferences(scroll: launch.mode == BenchMode.scroll)`; tamanho de fonte pela `EPUBPreferences` quando `kFontScale != 1.0`.
- A versão do kotlin-toolkit sai de `./gradlew :app:dependencies --configuration releaseRuntimeClasspath` (em `android/`), filtrada por `org.readium.kotlin-toolkit`, gravada em `builds/flutter_readium.json` (`readiumToolkit`; o spec espera 3.4.0).

- [ ] **Step 1:** Criar o host; conferir os requisitos do pacote (AGP 9.1.1+, Gradle 9.3.1+, Kotlin 2.3+, `compileSdk` 37+, `FlutterFragmentActivity`, desugaring) contra a configuração única.
- [ ] **Step 2:** `flutter analyze --fatal-infos` e `build --host flutter_readium`.
- [ ] **Step 3: Se não montar** (ex.: o plugin Gradle do Flutter 3.50.1 recusa a API do AGP 9): registrar; tentar a menor configuração que monte **sem mudar o Flutter** e só neste host; se nada montar, `ok: false` com o motivo "não compilou com Flutter 3.50.1".
- [ ] **Step 4:** Exportar a versão do kotlin-toolkit. **Commit** `feat(bench): host do flutter_readium no comparativo`

### Task 6: Host do `flutter_epub_viewer`

**Modelo sugerido:** sonnet · **Aparelho:** não

**Files:** Create `hosts/flutter_epub_viewer/**`, `builds/flutter_epub_viewer.json`

**Interfaces:** `flutter_epub_viewer: 2.2.1`. `EpubViewer(epubSource: EpubSource.fromFile(File(launch.bookPath)))`, fluxo paginado (padrão) ou rolado conforme `mode` (pela configuração de exibição do pacote), nenhum controle extra na tela; fonte pela mesma configuração quando `kFontScale != 1.0`.

- [ ] **Step 1:** Criar o host. **Step 2:** analyze + `build --host flutter_epub_viewer`. **Step 3:** Commit `feat(bench): host do flutter_epub_viewer no comparativo`

### Task 7: Host do `epub_view`

**Modelo sugerido:** sonnet · **Aparelho:** não

**Files:** Create `hosts/epub_view/**`, `builds/epub_view.json`

**Interfaces:** `epub_view: 3.3.0`. `EpubController(document: EpubDocument.openFile(File(launch.bookPath)))` + `EpubView`; só rolagem contínua: `mode: paginated` mostra a mesma vista (o driver nunca o pede, `campaign.yaml` diz `paginated: false`).

- [ ] **Step 1:** Criar o host. **Step 2:** analyze + `build --host epub_view`. **Step 3:** Commit `feat(bench): host do epub_view no comparativo`

### Task 9: Host do `cosmos_epub`

(Número 9 porque roda na onda O4; a 8 é lógica pura da O3.)

**Modelo sugerido:** sonnet · **Aparelho:** não

**Files:** Create `hosts/cosmos_epub/**`, `builds/cosmos_epub.json` (e `.log` se falhar)

**Interfaces:** `cosmos_epub: 1.0.1`. `await CosmosEpub.initialize()` dentro do fluxo de abertura (conta no tempo, §7.3) + `openLocalBook(localPath: launch.bookPath, bookId: 'bench', …)`; os demais parâmetros nos padrões do pacote.

- [ ] **Step 1:** Criar o host. **Step 2:** analyze + `build --host cosmos_epub`.
- [ ] **Step 3: Falha esperada possível** (`isar_community`, `book_progress_model.g.dart`): registrar log e motivo; o pacote sai das tabelas com "não compilou com Flutter 3.50.1 (motivo)". Nada de gerar código nem patch.
- [ ] **Step 4:** Commit `feat(bench): host do cosmos_epub no comparativo` (ou `docs(bench): falha de build do cosmos_epub registrada`).

---

### Task 8: Analisador de vídeo — quadros, tinta, IoU e tempo até o texto

**Modelo sugerido:** opus · **Aparelho:** não

**Files:**
- Create: `driver/lib/src/analysis/{video_frames,ink,time_to_text}.dart`, `driver/test/support/frames.dart`
- Test: `driver/test/analysis/{ink,time_to_text,video_frames}_test.dart`

**Interfaces:**
- `final class GrayFrame { double tMs; int width, height; Uint8List pixels; }`; `final class Rect { int left, top, width, height; }` (do driver, sem `dart:ui`).
- `List<double> parseFramePts(String ffprobeCsv)`: uma linha por quadro (`best_effort_timestamp_time` em segundos) → ms.
- `Stream<GrayFrame> extractFrames(String video, {required ProcessRunner run})`: `ffprobe -select_streams v -show_entries frame=best_effort_timestamp_time -of csv=p=0` para os tempos e `ffmpeg -i <v> -vf format=gray -fps_mode passthrough -f rawvideo -` para os bytes, lidos em blocos de `w × h`; nº de quadros ≠ nº de tempos → `StateError`.
- `InkMask inkMask(GrayFrame f, Rect roi, {required int luminanceThreshold, List<Rect> exclude = const []})` (bitset); `double inkFraction(InkMask m)`; `double iou(InkMask a, InkMask b)` — as duas vazias → 1,0; uma vazia → 0,0. `Uint16List rowProfile(InkMask m)` (tinta por linha, para a Task 10).
- `double meanAbsDiff(GrayFrame a, GrayFrame b, Rect region, {List<Rect> exclude})`.
- **`FrameSummary`** (`tMs`, `changed` em relação ao anterior, `InkMask ink`, `bool touch`) e `List<FrameSummary> summarize(Stream<GrayFrame>, AnalysisGeometry g, Thresholds t, {TouchSignature? touch})` — passada única, guarda só máscaras; `AnalysisGeometry` (`roi`, `bars: List<Rect>`, `band: Rect?`, `button: Rect?`) vem do `calibration.json` (Task 18).
- `final class TouchSignature { int lumMin, lumMax; int minPixels; }` e `bool touchPresent(GrayFrame f, Rect region, TouchSignature s)` — pixels da região com luminância em `[lumMin, lumMax]` ≥ `minPixels`; sem assinatura, `touch` fica `false`. A assinatura é aprendida na Task 18 (toque sobre a tela vazia do `baseline`); a região é o `button` (abertura quente) ou a `band` (gestos, Task 10).
- **`OpenTiming measureOpen(List<FrameSummary> fs, {required OpenKind kind, required Thresholds t, InkMask? reference})`** → `(startMs, firstInkMs?, textStableMs?, valid, invalidReason?)`:
  - início: `cold` → primeiro quadro com `changed` fora das barras; `warm` → primeiro com `touch` (no `button`);
  - quadro final estável = o último, exigido ≥ `stableHoldMs` depois da última mudança na ROI; senão inválida `'sem-quadro-estavel'`;
  - `text-stable` = primeiro quadro depois do início com `iou(quadro, final) ≥ iouStable`; `first-ink` = primeiro com `inkFraction > inkFraction`; resultados em ms relativos ao início;
  - `reference` dada e `iou(final, reference) < iouReference` → inválida `'pagina-errada'`.
- `KnownDelayCheck evaluateKnownDelay(List<double> measuredMs, {double expectedMs = 500, double frameMs = 16.67})` → `(constantMs = mediana − 500, spreadMs = max − min, ok = spreadMs ≤ frameMs)`.
- `String framesCsv(List<FrameSummary> fs, InkMask finalMask)` → `t_ms,changed,ink_fraction,iou_final,touch` (o `frames/<run_id>.csv` da §13).

- [ ] **Step 1: Testes que falham** (quadros sintéticos 54 × 120 com ROI no meio, quadros a cada 16,67 ms):
  - `parseFramePts('0.000000\n0.016667\n')` → `[0.0, 16.667]`;
  - `iou` de máscaras iguais 1,0; disjuntas 0,0; vazia × vazia 1,0;
  - sequência fria: branco (0 ms), janela inicial (100 ms), spinner pequeno (200 ms), texto provisório com outra máscara (400 ms), texto final (600 ms), parada até 3.700 ms → `startMs 100`, `firstInkMs 100` (spinner > 0,5%), `textStableMs 500`;
  - a mesma com o fim aos 2.000 ms (sem 3 s parados) → `valid false`, `'sem-quadro-estavel'`;
  - `reference` com outro texto → `'pagina-errada'`;
  - mudança só dentro das barras não conta como início;
  - `touchPresent`: região com 200 pixels cinza-médios e `minPixels: 150` → `true`; com texto preto → `false`;
  - `evaluateKnownDelay([530, 531, 530, 547, 530, 530, 531, 530, 530, 530])` → `ok true`, `constantMs 30`; com um 560 → `ok false`.
  - `video_frames_test` (tag `tools`): `ffmpeg -f lavfi -i color=white:s=540x1204:r=60:d=2,drawbox=…:enable='gte(t,0.5)'` gera um vídeo; o pipeline acha a primeira mudança a 500 ms ± 16,7 ms.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS + format/analyze.
- [ ] **Step 5: Commit** `feat(bench): analisador de vídeo do tempo até o texto`

---

### Task 10: Viradas e rolagem por vídeo

**Modelo sugerido:** opus · **Aparelho:** não

**Files:**
- Create: `driver/lib/src/analysis/gestures_video.dart`
- Test: `driver/test/analysis/gestures_video_test.dart`

**Interfaces:**
- Consumes: `FrameSummary`, `InkMask`, `iou`, `rowProfile`, `Thresholds` (Task 8).
- Consumes também `TouchSignature`/`touchPresent` (Task 8), já aplicados no `FrameSummary.touch`.
- **`List<GestureTiming> measureGestures(List<FrameSummary> fs, {required int count, required Thresholds t, required bool vertical, double? scriptedDurationMs})`** — por gesto: `downMs` (primeiro `touch` depois do `up` anterior), `responseMs` (primeiro `changed` na ROI depois do `down`, menos `down`), `upMs` (primeiro quadro sem `touch` depois do `down`; **se a assinatura não separar o círculo do conteúdo, `up = down + scriptedDurationMs`**, e `upFromScript = true` vai para os dados), `settleMs` (último `changed` antes de `settleQuietMs` parados, menos `up`), `videoDropped` (na janela resposta → assentamento, `Σ round(Δ/vsync) − 1` para `Δ > dropFactor × vsync`), `scrollPx?` (vertical: soma dos deslocamentos entre quadros consecutivos, cada um pelo melhor deslocamento do `rowProfile` em ±200 px).
  - Menos gestos detectados que `count` → `StateError('gestos: n de count')` (a execução fica inválida na Task 17).
- `bool finalPageMatches(InkMask last, InkMask reference, Thresholds t)` (`iou ≥ iouReference`; virada perdida ou dupla).

- [ ] **Step 1: Testes que falham** (sintéticos):
  - 3 viradas com toque aos 0/1.500/3.000 ms, conteúdo deslizando 10 quadros a partir de +33 ms → `responseMs ≈ 33`, `settleMs` = fim do deslize − `up`, `videoDropped 0`;
  - a mesma com um buraco de 50 ms no meio da animação → `videoDropped 2` naquele gesto;
  - `scriptedDurationMs: 150` com assinatura nula → `upMs == downMs + 150`, `upFromScript`;
  - rolagem: perfil deslocado 40 px por quadro em 5 quadros → `scrollPx == 200`;
  - 2 toques para `count: 3` → `StateError`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(bench): latência de virada e rolagem medida no vídeo`

---

### Task 11: Perfetto — configurações, consultas e quadros perdidos por apresentação

**Modelo sugerido:** opus · **Aparelho:** não (a validação com trace real é na Task 18)

**Files:**
- Create: `perfetto/{reading,open}.pbtxt`, `perfetto/{layers,input,markers,cpu,clock}.sql`, `driver/lib/src/analysis/{presentations,cpu,trace_processor}.dart`
- Modify: `campaign.yaml` (`tools.traceProcessorVersion`/`Sha256`)
- Test: `driver/test/analysis/{presentations,cpu,trace_processor}_test.dart`, fixtures `test/fixtures/perfetto/*.csv`

**Interfaces:**
- `reading.pbtxt`: `android.surfaceflinger.frametimeline`; `linux.ftrace` com `sched/sched_switch`, `sched/sched_wakeup`, `power/cpu_frequency`, `power/cpu_idle`, `ftrace/print`; atrace `gfx view input webview am`; `linux.process_stats` com `scan_all_processes_on_start`; buffer e duração a critério (cabem 30 gestos × 1,5 s + 10 s). `open.pbtxt`: o mesmo sem frametimeline obrigatória, para a CPU da abertura.
- SQL (saída CSV do `trace_processor_shell -q`):
  - `layers.sql` → `ts, dur, layer_name, present_type, jank_type` de `actual_frame_timeline_slice` com `layer_name LIKE '%' || $pkg || '%'`;
  - `input.sql` → `ts` das fatias `deliverInputEvent` das threads dos processos do pacote;
  - `markers.sql` → `ts, dur, name` das fatias `gesture-%`; `clock.sql` → `clock_snapshot` (plano B quando o `trace_marker` é negado);
  - `cpu.sql` → por `upid`: soma de `dur` das fatias de `sched` com `utid` do processo, e residência por frequência.
  - O nome do pacote entra por substituição de texto antes de rodar (`$pkg`), escapado.
- `final class Presentation { int tsNs; String layer; String? jankType; }`; `List<Presentation> parsePresentations(String csv)`.
- **`GestureJank analyzeGesture(List<Presentation> ps, {required int inputTsNs, int? nextInputTsNs, required Thresholds t})`**: camada de conteúdo = a de mais apresentações entre `inputTs` e `nextInputTs`; janela = primeira apresentação dela depois do `inputTs` até a última antes de um intervalo ≥ `animationGapMs`; `dropped = Σ round(Δ/vsync) − 1` para `Δ > dropFactor × vsync`; `intervalsMs`; `jankTypes` (contagem por tipo, `null` excluído); `contentLayer`.
- `SequenceJank summarize(List<GestureJank> gs)` → `droppedMedian`, `droppedSum`, `fractionWithDrop`, `p50`, `p90`, `p99`, `max` dos intervalos, `contentLayers` (camada → nº de gestos).
- `bool crossCheckDiverges(List<int> video, List<int> perfetto)` → `|mediana(video) − mediana(perfetto)| > 1`.
- `cpu.dart`: `Map<int, double> parseCpuMs(String csv)` e `ProcTimes parseProcStat(String stat)` (`utime + stime` em ticks, campos 14 e 15 depois do `)` do nome, que pode ter espaços).
- `trace_processor.dart`: `Future<File> ensureTraceProcessor(ToolsSpec s, Directory cache)` (baixa `https://get.perfetto.dev/trace_processor`… a versão fixada, confere `sha256`, recusa se divergir) e `Future<String> query(File tp, File trace, String sql, {required ProcessRunner run})`.

- [ ] **Step 1: Testes que falham** (fixtures CSV sintéticas):
  - apresentações a cada 16,67 ms por 300 ms numa camada `SurfaceView[online.eduardoalves.galleybench.galley…]` e 2 numa outra → conteúdo = a primeira, `dropped 0`;
  - com um intervalo de 50 ms → `dropped 2`; com 25 ms (1,5×) → `0`; 26 ms → `1`;
  - apresentação 250 ms depois da última → fora da janela;
  - `summarize` de `[0, 2, 0, 1]` → mediana `0.5`, soma 3, fração 0,5;
  - `crossCheckDiverges([0,0,1], [2,2,3])` → `true`;
  - `parseProcStat` com nome `(Thread (x) y)` → `utime + stime` certos;
  - `ensureTraceProcessor` com `sha256` errado → `StateError`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar; fixar em `campaign.yaml` a versão estável do `trace_processor_shell` na data, com o `sha256` do binário Linux x86-64.
- [ ] **Step 4:** PASS; teste `tools`: `trace_processor_shell` roda `layers.sql` sobre um trace mínimo gerado no teste (ou pula sem o binário).
- [ ] **Step 5: Commit** `feat(bench): Perfetto e quadros perdidos pelo SurfaceFlinger`

---

### Task 12: Consolidação dos builds e decisão de toolchain

**Modelo sugerido:** opus (o coordenador participa) · **Aparelho:** não

**Files:**
- Create: `builds/toolchain.json`
- Modify: `campaign.yaml` (leitores que saem; `config: template` por host), `builds/*.json`

**Interfaces:**
- Consumes: `builds/<id>.json` das Tasks 2, 4–7 e 9.
- Produces: `builds/toolchain.json` = `{flutter, dart, decision: '3.50.1' | '3.47.5', reason, hosts: {id: unified|template|failed}}`, lido pelo `campaign.json` (Task 19) e pelo relatório (Task 15).

- [ ] **Step 1:** `build --all` do zero (`flutter clean` em cada host) no toolchain atual; os 6 `builds/*.json` são reescritos pelo mesmo comando, na mesma máquina.
- [ ] **Step 2: Regra da §17, aplicada sem escolha.**
  - Nenhum `dart-aot-64917` dentro de concorrente → `decision: '3.50.1'`.
  - Gatilho dentro de concorrente → **a campanha inteira** vai para o Flutter 3.47.5 do CI: instalar ao lado (`git clone --branch 3.47.5 https://github.com/flutter/flutter ~/develop/flutter-3.47.5`), refazer **todos** os hosts com ele (`PATH` apontando para esse SDK), `flutter_readium` e quem mais não compilar ali registrados como falha de build. O coordenador avisa o usuário antes de reconstruir (custo de tempo), mas a regra decide.
- [ ] **Step 3:** Hosts que só montaram com o template ficam `config: template` e entram na tabela "diferenças de condição"; hosts que falharam saem de `campaign.yaml` (`readers`) com a linha de falha preservada para o relatório.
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
- `int pssPlusSwapKb(MemInfo m)` (= `totalPss + totalSwapPss`, o valor principal).
- `Set<int> appPids({required String package, required String ps, required String activityProcesses, required String services})`: os processos do pacote (`<pkg>` e `<pkg>:*`) **mais** os isolados (`u0_i*`, ex.: `com.google.android.webview:sandboxed_process*`) cujo serviço tem como cliente um pid do app (ligação lida de `dumpsys activity services`/`processes`; a forma exata sai da fixture real da Task 18, mantida a regra de somar).
- `AppMemory sumApp(Map<int, MemInfo> byPid)` → total e por processo (para `runs/<run_id>.json`).
- `ApkSize measureApk(File apk)` → `(fileBytes, libBytes /* lib/arm64-v8a/ */, dexBytes /* classes*.dex */, assetsBytes)` pelo diretório central (tamanho comprimido de cada entrada), e `int? parseDownloadSize(String apkanalyzerOut)` (`apkanalyzer apk download-size`).
- `Map<String, int> apkDeltas(Map<String, ApkSize> byHost)` contra `baseline`.

- [ ] **Step 1: Testes que falham:**
  - fixture escrita à mão no formato do Android 14: `totalPssKb 123456`, `totalSwapPssKb 2048` → `pssPlusSwapKb 125504`; `Graphics`, `GL mtrack`, `Native Heap` lidos;
  - `appPids`: o app 1234, `:sandboxed` próprio 1240, renderer isolado 2001 ligado a 1234 e outro isolado 2002 ligado a outro app → `{1234, 1240, 2001}`;
  - `measureApk` de um zip montado no teste com `lib/arm64-v8a/libapp.so`, `classes.dex`, `classes2.dex`, `assets/x` → somas certas;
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
- Consumes: `bootstrapMedianRatio(base, head, {resamples, seed})` de `package:galley_benchmark/src/modes/stats.dart` (`// ignore_for_file: implementation_imports`), com `base = galley`, `head = concorrente` → razão concorrente ÷ Galley; `median` do mesmo arquivo.
- `CellStats cellStats(List<double> xs)` → `median`, `orderLo = sorted[1]`, `orderHi = sorted[8]`, `min`, `max`; `xs.length != 10` → `ArgumentError` (as células têm sempre 10 válidas).
- `enum Verdict { galleyBetter, noClearDifference, galleyWorse, notApplicable, failed }` — `notApplicable` = o leitor não tem o cenário (ex.: `epub_view` nas viradas) ou não compilou; `failed` = compilou, mas a célula não chegou a 10 válidas (não abre o livro).
- **`CellComparison compareCell(List<double> galley, List<double> other, StatsSpec s)`** → `ratio?`, `ci?`, `verdict`, `factor?`. Todas as métricas do plano são "menor é melhor".
  - **Mediana zero (decisão do plano):** se alguma mediana é 0 ou alguma reamostragem dá divisão por zero, `ratio`/`ci` ficam `null` e o veredito é `noClearDifference` (sem fator); o relatório mostra os valores absolutos. Mais conservador que inventar suavização.
  - `galleyBetter` ⇔ `ci.lower ≥ 1.10` **e** `galley.orderHi < other.orderLo`; `galleyWorse` ⇔ `ci.upper ≤ 0.91` **e** `other.orderHi < galley.orderLo`.
  - `factor = (ci.lower * 10).floorToDouble() / 10` só com `galleyBetter`.
- `CellComparison worstOfDays(CellComparison d1, CellComparison d2)` (o menos favorável ao Galley) e `bool reproduces(CellStats day1, double day2Median)` (dentro de `[orderLo, orderHi]`).
- **`claims.dart`:** `List<Claim> allowedClaims(Map<CellKey, CellComparison> cells, {required List<String> competitors})`, `CellKey(metric, book, competitor)`; `Claim(id, pt, en, metric, cells, ratio, ci, conditions)`:
  - por concorrente e livro, uma frase com fator (`"Abre o livro large pelo menos 2,3× mais rápido que o flutter_epub_viewer"` / `"Opens the large book at least 2.3× faster than flutter_epub_viewer"`); "várias vezes"/"several times" só com `factor ≥ 2`;
  - "abrir livros" (sem citar o livro) só com `galleyBetter` em `small` **e** `large`;
  - "que os leitores existentes" só com `galleyBetter` contra **cada** concorrente com célula naquela métrica; célula `notApplicable` conta como ausente e a frase cita os nomes medidos; célula `failed` bloqueia a frase geral;
  - "leve"/"lightweight" só com `galleyBetter` em PSS **e** em APK contra o mesmo concorrente; senão a frase diz o eixo ("usa menos memória que…").
  - `String claimsJson(List<Claim>)`.

- [ ] **Step 1: Testes que falham:**
  - `cellStats([10..1])` → `orderLo 2`, `orderHi 9`;
  - Galley `[100 × 10 com ruído ±2]`, concorrente `[300 ± 5]` → `galleyBetter`, `factor` = limite inferior truncado (ex.: `2.9`);
  - concorrente 5% mais lento → `noClearDifference`;
  - IC além de 10% mas intervalos de ordem sobrepostos (um valor extremo) → `noClearDifference`;
  - Galley pior → `galleyWorse`, sem fator;
  - medianas 0 e 0, e 0 e 3 → `noClearDifference`, `ratio == null`, nenhum `NaN`/`∞` no JSON;
  - mesma semente → mesmo IC; outra semente → IC diferente;
  - `worstOfDays` escolhe o dia de menor `ci.lower`;
  - claims: `galleyBetter` só em `large` → nenhuma frase sem livro; contra 2 de 3 concorrentes → frase cita os 2 nomes, sem "os leitores existentes"; `factor 1.8` → sem "várias vezes"; PSS melhor e APK pior → frase só de memória; um concorrente `failed` no `ar` → nenhuma frase geral sobre `ar`, as frases por concorrente continuam.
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
- Consumes: `readRuns`, `CampaignInfo` (Task 1); `cellStats`, `compareCell`, `worstOfDays`, `allowedClaims`, `claimsJson` (Task 14); `crossCheckDiverges` (Task 11); `builds/toolchain.json` (Task 12).
- `String renderReport({required CampaignInfo info, required List<RunRecord> runs, required Map<String, RunDetail> details, CampaignInfo? day2Info, List<RunRecord>? day2Runs})`, seções na ordem da §13:
  1. cabeçalho (aparelho, toolchain, versões, condições, sha e tag do Galley) + aviso "um aparelho (Samsung Galaxy A13), estes quatro livros; fria = processo novo, cache de páginas do sistema não limpo";
  2. uma tabela por métrica e livro: `leitor | mediana [2º–9º] | razão [IC 95%] | veredito`, com `±16,7 ms` ao lado das métricas de vídeo e a duração da animação de cada leitor ao lado de `turn-settle`; células `notApplicable` como "não se aplica" e falhas como "falhou";
  3. diferenças de condição; 4. falhas de build (com o motivo); 5. execuções inválidas por motivo e por célula; 6. camada de conteúdo por leitor; 7. conferência vídeo × Perfetto (aponta os leitores que divergem); 8. reprodutibilidade do segundo dia (e a margem que passou a valer); 9. distância rolada por swipe; 10. APK com a nota "os leitores de WebView usam a WebView do sistema"; 11. afirmações permitidas.
- Comando `report --campaign <data>-a13 [--day2 <dir>]` grava `report.md` e `claims.json`.

- [ ] **Step 1: Testes que falham** (fixture de 2 leitores × 1 livro × cenário A, 10 válidas + 2 inválidas, e um cosmos falho no `campaign.json`):
  - `report.md` contém o aviso, a tabela `open-cold-text-stable` do `small` com o veredito certo, "Execuções inválidas" com `sem-quadro-estavel: 2`, a linha do `cosmos_epub` em "falhas de build" e "não compilou com Flutter 3.50.1";
  - duas chamadas → mesmo texto (determinístico);
  - célula com mediana 0 → "sem diferença clara" e nenhum `NaN`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Commit** `feat(bench): relatório do comparativo de leitores`

---

### Task 16: Camada de aparelho e `doctor`

**Modelo sugerido:** opus · **Aparelho:** Wi-Fi

**Files:**
- Create: `driver/lib/src/device/{adb,device,conditions,thermal_gate}.dart`, `device/gestures.sh`, `device/open_warm.sh`
- Modify: `driver/lib/src/commands/{doctor,install}_command.dart`
- Test: `driver/test/device/{conditions,thermal_gate,adb}_test.dart`, `driver/test/hosts_consistency_test.dart`

**Interfaces:**
- `final class Adb` (`serial`, `ProcessRunner`): `shell`, `push`, `pull`, `install`, `uninstall`.
- **`abstract interface class Device`** (o que o orquestrador usa): `Future<void> forceStop(pkg)`, `start(pkg, {book, mode, autoOpen})` → `amStartTotalMs` (`am start -W -n <pkg>/.MainActivity --es book … --es mode … --ez autoOpen …`), `tap(x, y)`, `back()`, `Future<int?> pid(pkg)`, `startScreenrecord(name, {size, bitRate})`/`stopScreenrecord` → arquivo puxado, `startPerfetto(config, name)`/`stopPerfetto`, `runGestureScript(GestureScriptArgs)`, `meminfo(pid)`, `appProcesses(pkg)` (as três saídas da Task 13), `procStat(pid)`, `Thermals thermals()`, `Battery battery()`, `screencap(name)`. `AdbDevice implements Device`.
- `device/gestures.sh <tipo> <n> <cadência_ms> <x1> <y1> <x2> <y2> <dur_ms>`: para cada gesto escreve `B|$$|gesture-<i>` no `trace_marker` (falha ignorada; o driver anota se o SELinux negou), `input swipe`, `E|$$`, `sleep` fracionário até a cadência. Empurrado para `/data/local/tmp/bench/`.
- **Condições:** `ConditionsSnapshot captureConditions(Device d)` (os itens da §9.1: `getprop`, `settings list global|system|secure` filtrado, `dumpsys webviewupdate|battery|thermalservice`, `/sys/class/thermal/*`, `/proc/meminfo`, `ps -A`) → JSON da sessão.
- **Ajustes reversíveis:** `SettingsPlan` com os pares `(namespace, chave, valor)` da §9.1 que o adb alcança (`window_animation_scale 0`, `transition_animation_scale 0`, `animator_duration_scale 1`, brilho manual e fixo, `screen_off_timeout` longo, `show_touches`, "Não perturbe", tema claro; `svc power stayon usb`); `Map<String, String?> snapshotSettings(...)` antes e `restoreSettings(...)` depois (chave que não existia é apagada com `settings delete`). O original fica em `results/<campanha>/sessions/<n>/settings-before.json` (não no aparelho).
- **`thermal_gate.dart`:** `GateDecision decide(Thermals now, ThermalBaseline base, ThermalSpec s)` → `open`/`wait(reason)`; `Future<bool> waitForGate(...)` (consulta a cada `pollS`, desiste depois de `maxWaitS` → sessão pausada). `ThermalBaseline measureBaseline(...)`: 10 min de tela ligada sem nada rodando, mediana das leituras. A zona de CPU é escolhida pelo `type` em `/sys/class/thermal/thermal_zone*/type` (gravada no `campaign.json`).
- `doctor [--restore] [--session-kind usb|wifi]`: confere `adb`, `ffmpeg`, `ffprobe`, `apkanalyzer`, `trace_processor_shell`; aparelho certo (`ro.product.model == SM-A135M`); grava o instantâneo de condições e o das configurações; aplica o `SettingsPlan`; confere bateria ≥ 80%, modo avião e transporte (USB ou Wi-Fi, anotado); devolve a lista do que só a interface do One UI faz e não deu para conferir (RAM Plus, "Proteger bateria", "Apps que nunca hibernam", atualização automática das lojas).
- `install`: instala os APKs de `builds/`, cria `files/books/` de cada pacote, empurra os livros de `.books/` e confere `sha256sum` no aparelho contra o `books/manifest.json`; `install --uninstall-all` remove os hosts (fim da campanha).

- [ ] **Step 1: Testes que falham** (`ProcessRunner` falso):
  - `snapshotSettings` → `restoreSettings` com uma chave ausente no começo → emite `settings delete` só para ela e `put` com o valor original para as outras;
  - `decide`: CPU repouso 35 °C e agora 38,1 → `wait`; 37,9 com bateria +2,5 → `wait`; `Thermal Status: 1` → `wait`; tudo dentro → `open`;
  - `waitForGate` com relógio falso: 41 consultas fechadas → `false` (pausa);
  - `start` monta exatamente `am start -W -n online.eduardoalves.galleybench.galley/.MainActivity --es book small --es mode paginated --ez autoOpen true` e lê `TotalTime`;
  - `hosts_consistency_test`: em todo `hosts/*/` existente, `lib/bench_shell.dart` igual ao do `baseline` e o `MainActivity.kt` igual tirando a linha `package`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: No aparelho (Wi-Fi).** `doctor --session-kind wifi`, depois `doctor --restore`; conferir que `settings list` depois da restauração é igual ao de antes (diff vazio, salvo chaves voláteis anotadas). Navegar pelos Ajustes do One UI com `input` + `screencap` e tentar: RAM Plus desligada (pede reinício), "Proteger bateria", hosts em "Apps que nunca hibernam" (depois do `install`), lojas sem atualização automática, economia de energia, bateria adaptativa e "Otimização automática" desligadas. Anotar o que exigiu o usuário: essa lista é anunciada antes da primeira sessão de medição.
- [ ] **Step 6: Commit** `feat(bench): camada de aparelho, doctor e scripts de gesto`

---

### Task 17: Orquestrador de execuções (`run`, `analyze`)

**Modelo sugerido:** opus · **Aparelho:** Wi-Fi (fumaça; dados descartados)

**Files:**
- Create: `driver/lib/src/run/{schedule,runner,scenarios}.dart`
- Modify: `driver/lib/src/commands/{run,analyze}_command.dart`
- Test: `driver/test/run/{schedule,runner}_test.dart`, `driver/test/support/fake_device.dart`

**Interfaces:**
- **`List<String> roundOrder(List<String> readers, int round)`** (rodadas a partir de 1): gira para começar em `readers[round % k]`; nas rodadas pares inverte a lista girada (decisão do plano sobre a frase da §9.2).
- `scenarios.dart`: uma função por cenário, todas com a forma `Future<RunOutcome> runX(Device d, RunContext c)`:
  - **A:** `forceStop` → `screenrecord` (540×1204, 8 Mbit/s) → `start(autoOpen: true)` → espera estável → +5 s → `meminfo` dos `appPids` → `back` → espera → `tap` no "Abrir" → estável → para a gravação; `pid` antes e depois iguais; `analyze` mede `open-cold-*`, `open-warm-*`, `am-start-total`, `pss-after-open`;
  - **B:** a mesma abertura fria com `open.pbtxt` e sem vídeo → `open-cpu-ms` (do `start` ao quadro estável, com o fim tirado do `text-stable` mediano da célula A) e a conferência por `/proc/<pid>/stat`;
  - **C/E-video:** abre, espera estável, vai ao começo do primeiro capítulo de texto (posição salva da calibração: nº de viradas a partir da abertura), `screenrecord` + `gestures.sh` 30× → `turn-response`, `turn-settle`, `video-dropped-per-gesture`, `scroll-px` (E);
  - **D/E-perfetto:** o mesmo com Perfetto (`reading.pbtxt`) → as métricas de `summarize`, `cpu-ms-sequence`, `cpu-ms-per-gesture` e `pss-after-turns` (5 s depois do último gesto);
  - **F:** sem aparelho: `measureApk` + `parseDownloadSize` + deltas.
- **`Future<void> runCampaign(Device d, CampaignConfig cfg, {required Scenario scenario, required String campaign, bool resume = false})`**: para cada rodada, para cada leitor de `roundOrder`, para cada livro do cenário cuja célula tem < 10 válidas: portão (`waitForGate`; pausa → sai com código 3 e mensagem "sessão pausada"), repouso mínimo, `am kill-all`, execução, `appendRuns` + `runs/<run_id>.json` + `frames/<run_id>.csv`, temperatura e bateria no começo e no fim; inválida → linha de inválida e a célula continua pedindo; para quando todas as células têm 10. `run_id = <cenário>-<leitor>-<livro>-<sessão>-<rodada>`.
  - **Retomada:** com `--resume`, conta as válidas de `runs.csv` e continua da próxima rodada (`max(round) + 1`); sem `--resume` e com `runs.csv` existente → recusa.
  - Inválida por: crash/`pid` mudou (`'pid-mudou'`), portão violado no meio (`'temperatura'`), `measureOpen`/`measureGestures` inválidos, página final errada, bateria < 80% (pausa).
- `analyze --campaign <c>` refaz `runs.csv` a partir dos brutos (vídeos e traces) — útil depois de ajustar um limiar na calibração, sem medir de novo.

- [ ] **Step 1: Testes que falham** (`FakeDevice`):
  - `roundOrder(['a','b','c'], 1..6)` → `[b,c,a]`, `[b,a,c]`, `[a,b,c]`, `[a,c,b]`, `[c,a,b]`, `[c,b,a]`; em 6 rodadas, cada leitor começa ao menos uma vez;
  - campanha de 2 leitores × 1 livro, 10 repetições, com a 3ª execução do leitor `b` com `pid` diferente → 11 execuções de `b`, 10 válidas, 1 `'pid-mudou'`;
  - interromper depois de 5 rodadas e chamar com `resume: true` → total 10 válidas por célula, nenhum `run_id` repetido, rodadas continuam em 6;
  - portão fechado por mais de 10 min → código 3, `runs.csv` intacto;
  - sem `resume` com `runs.csv` existente → `StateError`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Fumaça no aparelho (Wi-Fi).** `install`, depois `run --scenario a` com `campaign.yaml` reduzido por flag (`--readers baseline,galley --books small --repetitions 1 --campaign smoke`), e um `run --scenario d` igual. Conferir que os arquivos saem e que `analyze` roda; apagar `results/smoke/` (sessão Wi-Fi não vale).
- [ ] **Step 6: Commit** `feat(bench): orquestrador das rodadas, retomada e análise`

---

### Task 18: Calibração no aparelho

**Modelo sugerido:** opus · **Aparelho:** Wi-Fi

**Files:**
- Create: `calibration.json`, `driver/lib/src/books/chars.dart`, `results/<data>-a13/screens/*.jpg` (capturas da §10.10 e referências)
- Modify: `driver/lib/src/commands/{calibrate,chars}_command.dart`, `hosts/*/lib/reader_page.dart` (só `kFontScale`), `campaign.yaml` (`diffThreshold`), fixtures reais em `driver/test/fixtures/{dumpsys,perfetto}/` e testes das Tasks 11 e 13
- Test: `driver/test/books/chars_test.dart`

**Interfaces:**
- `calibration.json`: por leitor e livro: `roi`, `bars`, `band` (virada e rolagem), `button` (px reais 1080 × 2408 e na escala 540), `luminanceThreshold` (Otsu no quadro de referência), `touchSignature` (ou `null` → `up` pelo script), `advanceSwipe` (`ltr` ou `rtl`, conferido no `ar`), `turnsToFirstChapter`, `fontScale`, `charsPerScreen`, `animationMs` (duração da animação de virada medida no vídeo), `referenceFrames` (arquivos em `screens/`).
- `int charsBetween(String chapterText, String firstWords, String lastWords)`: caracteres sem espaços entre o começo de `firstWords` e o fim de `lastWords` no texto do capítulo do livro preparado (lido com `package:galley`); ambíguo ou ausente → `ArgumentError`. Comando `chars --book small --from "…" --to "…"`.
- `calibrate --reader <id> --book <id>`: instala se preciso, abre (`autoOpen`), espera estável, `screencap` da primeira página de texto (JPEG 540 px de largura em `screens/<leitor>-<livro>-p1.jpg`), 30 viradas e captura da página 31 (`-p31.jpg`), quadro final de rolagem para os leitores com `scroll`.

- [ ] **Step 1: `chars_test` que falha:** `charsBetween('Era uma vez um gato. Fim.', 'Era uma', 'um gato.')` → 15; trecho repetido → `ArgumentError`. FAIL → implementar → PASS.
- [ ] **Step 2: Fumaça de cada host no aparelho.** `install`; para cada leitor e livro: abrir, `screencap`, confirmar que mostra o livro (e não erro). Leitor que não abre um livro: registrar; a célula vai "falhou" no relatório (nunca trocar o livro por isso, §4).
- [ ] **Step 3: Geometria e assinatura do toque.** Pelos `screencap`: ROI (área de texto sem barras), faixa de ±80 px das linhas de swipe, botão "Abrir". Assinatura do toque: `show_touches` ligado, toque sobre a tela `blank` do `baseline`, gravação → `lumMin/lumMax/minPixels`; testar se separa o círculo do texto num leitor com texto; se não separar, `touchSignature: null` (a Task 10 usa a duração do script para o `up`) e registrar.
- [ ] **Step 4: Igualdade de texto por tela (§7.4).** No `small`, primeira página de texto: para cada leitor, ler a primeira e a última palavra visíveis na captura e rodar `chars`; fora de ±15% do Galley, ajustar `kFontScale` do host pela API do leitor, recompilar (`build --host`), repetir. Valor e família de fonte efetiva em `calibration.json`; o que não iguala vai para "diferenças de condição".
- [ ] **Step 5: Direção e posições.** No `ar`, conferir o sentido que avança em cada leitor; `turnsToFirstChapter` por leitor e livro; referências da página 1 e 31 capturadas **depois** do ajuste de fonte.
- [ ] **Step 6: Trace real.** Uma execução D e uma B por leitor: o `trace_marker` foi aceito ou negado (anotar; plano B `clock.sql`); nomes das camadas de cada leitor (ajustar o `LIKE` se a WebView ou o Readium usarem outro nome); `layers.sql`/`input.sql`/`cpu.sql` rodam. Recortar CSVs pequenos dessas saídas para `test/fixtures/perfetto/real-*.csv` e acrescentar um teste por fixture em `presentations_test.dart` (camada de conteúdo esperada por leitor).
- [ ] **Step 7: PSS real.** `dumpsys meminfo`, `ps -A -o PID,UID,NAME` e os `dumpsys activity` de um leitor de WebView aberto → `test/fixtures/dumpsys/real-*.txt`; teste em `app_processes_test.dart` que acha o renderer sandboxed; ajustar o parser se a ligação real for outra.
- [ ] **Step 8: Detector × olho (§16.3).** 3 execuções A por leitor (Wi-Fi): extrair os quadros em volta do início e do fim detectados (`ffmpeg -ss`) e conferir quadro a quadro que o detector acerta a ±1 quadro; ajustar `diffThreshold`/limiares se não; `analyze` de novo e conferir. Registrar a conferência (leitor, execução, quadro detectado × visto) no relatório da task e em `calibration.json` (`manualCheck`).
- [ ] **Step 9:** Driver verde (com as fixtures novas); `flutter analyze --fatal-infos` nos hosts com `kFontScale` mudado. **Commit** `feat(bench): calibração no A13, referências e igualdade de texto`

---

### Task 19: Campanha de medição

**Modelo sugerido:** opus · **Aparelho:** **sessão de medição** (USB + Wi-Fi desligado + modo avião, várias sessões, possivelmente vários dias)

**Files:**
- Create: `results/<data>-a13/{campaign.json,runs.csv,runs/,frames/,sessions/}` (vídeos e traces em `results/<data>-a13/raw/`, no `.gitignore`)

**Interfaces:**
- Consumes: tudo das Tasks 1–18.
- Produces: `runs.csv` com 10 válidas em cada célula do plano §10.9; `campaign.json` com as sessões.

- [ ] **Step 1: Antes da primeira sessão.** Conferir que o commit medido é o candidato a 0.1.0 (`pubspec.yaml` da raiz com `xml` 6.6.1, `lib/` igual ao da `main`); `git tag bench-competitors-<data>` nele (local, sem push); gravar sha e `git rev-parse HEAD:lib` no `campaign.json`. Anunciar ao usuário a lista de ajustes de interface que a Task 16 não conseguiu fazer e **pedir: cabo USB, Wi-Fi desligado, modo avião**. Esperar a confirmação.
- [ ] **Step 2: Abertura da sessão.** `doctor --session-kind usb` (passa ou a sessão não começa); `install` (confere `sha256` dos livros); WebView: versão registrada e igual à da calibração.
- [ ] **Step 3: Calibração do medidor (§10.2, §16.3).** Temperatura de repouso (10 min). 10 execuções do modo `delay` do `baseline` gravadas → `evaluateKnownDelay` com `ok` (espalhamento ≤ 1 quadro). Se falhar, parar: o pipeline de vídeo está errado (voltar à Task 8/18).
- [ ] **Step 4: Cenários.** `run --scenario f` (sem aparelho), depois `a`, `b`, `c`, `d`, `e-video`, `e-perfetto`, nesta ordem, cada um com `--resume` nas sessões seguintes. Vídeo e Perfetto nunca juntos. A cada pausa (portão, bateria < 80%, fim do dia): `doctor --restore`, e na volta `doctor` de novo (instantâneo por sessão).
- [ ] **Step 5: Conferência da campanha.** Cada célula com 10 válidas; inválidas contadas por motivo; WebView sem mudança entre sessões (se mudou, refazer as células afetadas); frequências máximas da CPU nos traces dentro do normal (execuções com frequência máxima abaixo da normal marcadas).
- [ ] **Step 6: Commit** `feat(bench): campanha do comparativo no A13 (dados brutos)` — só os arquivos que entram no git.

---

### Task 20: Segundo dia, análise e relatório

**Modelo sugerido:** opus · **Aparelho:** **sessão de medição** (um dia diferente do da Task 19)

**Files:**
- Create: `results/<data>-a13/day2/{runs.csv,runs/,frames/}`, `results/<data>-a13/{report.md,claims.json}`
- Modify: `driver/lib/src/commands/pack_command.dart`, `results/<data>-a13/campaign.json`

**Interfaces:**
- `pack --campaign <c>` → `raw-videos.tar.zst` e `raw-traces.tar.zst` em `results/<c>/release/` (fora do git) com os `sha256` gravados em `campaign.json` (`assets`).

- [ ] **Step 1: Reprodutibilidade (§11).** Noutro dia, mesma preparação (Steps 1–3 da Task 19, sem nova tag): cenário A, livro `large`, Galley e o concorrente mais rápido nessa célula, 10 execuções (`--campaign <c>/day2`).
- [ ] **Step 2:** `analyze` e `report --campaign <c> --day2 <c>/day2`. Conferir no `report.md`: as 11 seções, a reprodutibilidade (e a margem do pior dia quando não reproduziu), a conferência vídeo × Perfetto, a lista de afirmações seguindo as regras da Task 14.
- [ ] **Step 3: Assets.** `pack`; os arquivos e os `sha256` conferidos. **Criar a release `bench-competitors-<data>` no GitHub só com aprovação do usuário** (publicação externa); até lá, o `campaign.json` guarda os `sha256` e o caminho local.
- [ ] **Step 4:** `doctor --restore`. **Commit** `feat(bench): relatório e afirmações permitidas do comparativo`

---

### Task 21: Vídeo da landing

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** **sessão de medição** (sessão à parte, mesmas condições da §9)

**Files:**
- Create: `driver/lib/src/video/montage.dart`, `results/<data>-a13/video/{video.json,poster.png}` (MP4/WebM fora do git, na release)
- Modify: `driver/lib/src/commands/video_command.dart`
- Test: `driver/test/video/montage_test.dart`

**Interfaces:**
- `String pickFastestPaginated(Map<String, CellComparison> coldLarge, Map<String, CellStats> stats)` — o concorrente paginado de menor mediana `open-cold-text-stable` no `large`.
- `int pickMedianRun(List<double> runValues, double campaignMedian)` → índice da execução mais próxima da mediana da campanha (empate → a primeira).
- `List<String> montageArgs({required String left, required String right, required double leftStartS, required double rightStartS, required String leftLabel, required String rightLabel, required String caption, required String endCard})` → argumentos do `ffmpeg`: `trim` a partir do quadro do toque de abertura de cada lado, `hstack`, `drawtext` dos rótulos (nome e versão), da legenda fixa e do cartão final com o número e o intervalo, saída 720 px de altura, sem mudar a velocidade.
- `video --campaign <c> --record|--montage`: `--record` grava 5 execuções de cada (abertura fria do `large` + 10 viradas, `show_touches`, `screenrecord` 1080 × 2408 a 20 Mbit/s; se o codificador recusar, 720 × 1600, registrado); `--montage` mede `text-stable` de cada gravação, escolhe pela mediana da campanha e monta MP4 (H.264) e WebM (VP9) com alvo de ~5 MB (ajuste de `crf`) e o pôster PNG.

- [ ] **Step 1: Testes que falham:** `pickMedianRun([400, 420, 450, 380, 500], 430)` → índice 1 (420) — nunca o melhor nem o pior por regra; `montageArgs` contém `hstack`, os dois `trim=start=`, a legenda exata "Samsung Galaxy A13, build release, mesmo livro e mesmos gestos; execução mediana de 10" e nenhum `setpts` que acelere; `pickFastestPaginated` ignora `epub_view`.
- [ ] **Step 2:** FAIL. **Step 3:** Implementar. **Step 4:** PASS.
- [ ] **Step 5: Decisão de publicar (§14.7).** Se a abertura fria do `large` não tem `galleyBetter` contra esse concorrente, o vídeo **não** é montado como argumento de velocidade: registrar em `video.json` (`published: false`, motivo) e, se houver outro cenário com margem clara, propor ao usuário a troca dita na legenda (decisão dele).
- [ ] **Step 6: Gravação no aparelho** (pedir USB + Wi-Fi desligado + modo avião), `--record`, `--montage`; conferir duração real, alinhamento no toque, tamanho ≤ ~5 MB. Arquivos vão para a release junto com os da Task 20 (mesma aprovação).
- [ ] **Step 7:** `doctor --restore`; `install --uninstall-all` (fim da campanha, §9.1). **Commit** `feat(bench): vídeo lado a lado da landing`

---

### Task 22: Documentação, resultados e verificação final

**Modelo sugerido:** sonnet (revisão opus) · **Aparelho:** só no Step 5, pelo usuário

**Files:**
- Create: `benchmark/competitors/readers/README.md`, `docs/comparativo-concorrentes-a13.md`
- Modify: `docs/PENDENCIAS.md`, `benchmark/README.md`

- [ ] **Step 1: `README.md` do harness.** Pré-requisitos (Flutter 3.50.1 ou o da `builds/toolchain.json`, Android SDK com `android-37`, `ffmpeg`, `apkanalyzer`), condições do aparelho (§9.1, com a lista de ajustes de interface), e o passo a passo para refazer **uma célula**: `prepare-books` → `build --host` → `install` → `doctor` → `calibrate` → `run --scenario a --readers … --books …` → `analyze` → `report`. Nota do desvio de `books/prepare.dart` (comando `prepare-books`). O que fica fora do git e onde baixar.
- [ ] **Step 2: `docs/comparativo-concorrentes-a13.md`.** Uma página: data, aparelho, commit e tag, a tabela-resumo dos vereditos por métrica (só os números do `report.md`), as afirmações permitidas (pt e en) com a nota "medido num Samsung Galaxy A13, <data>; metodologia e dados: <link>", o estado do vídeo e o que não pode ser dito. Sem número que não esteja no `report.md`.
- [ ] **Step 3: `docs/PENDENCIAS.md`.**
  - Seção nova "Comparativo contra concorrentes (A13, <data>)": um item por métrica e célula em que o Galley perde ou não tem margem clara (número, concorrente, hipótese de causa, próximo passo); as decisões do plano (mediana zero sem razão, `up` pelo script se a assinatura do toque falhou, prepare como comando); a repetição da campanha depois do `xml` 7.2.0; e a decisão do gate contra concorrentes da 1.0 para o passo 4 do plano de publicação.
  - Itens existentes atualizados com referência: "Aparelho físico" (Android coberto em parte; iOS pendente), "Abertura de livros pequenos", "Estouros de fatia do agendador" (se houve quadros perdidos nas viradas), "Tamanho do APK"; em "Benchmark", o item "comparação com leitores que renderizam … ainda não existe" passa a apontar para o harness.
- [ ] **Step 4: `benchmark/README.md`.** Primeira linha da tabela "Aparelho físico" (data, A13, commit, abertura, quadros perdidos, PSS, link para o `report.md`) e uma seção curta apontando para `benchmark/competitors/readers/`.
- [ ] **Step 5: Reprodução por terceiro (§16.9).** Pedir ao usuário que refaça uma célula só com o `README.md` do harness; anotar o resultado (e corrigir o README se ele travar).
- [ ] **Step 6: Verificação**, todos com saída 0:
  - `git diff --stat main...HEAD -- lib pubspec.yaml test` vazio;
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
| O3 | 8 | `driver/lib/src/analysis/{video_frames,ink,time_to_text}.dart`, `test/support/frames.dart` | 1 | não |
| O4 | 9 | `hosts/cosmos_epub/**`, `builds/cosmos_epub.*` | 1, 2 | não |
| O4 | 10 | `driver/lib/src/analysis/gestures_video.dart` | 8 | não |
| O4 | 11 | `perfetto/**`, `driver/lib/src/analysis/{presentations,cpu,trace_processor}.dart`, `campaign.yaml` (`tools`) | 1 | não |
| O5 | 12 | `builds/**`, `campaign.yaml` (`readers`) | 2, 4–7, 9 | não |
| O5 | 13 | `driver/lib/src/analysis/{meminfo,app_processes,apk_size}.dart` | 1 | não |
| O5 | 14 | `driver/lib/src/stats/**` | 1 | não |
| O6 | 15 | `driver/lib/src/report/**`, `report_command.dart` | 11, 12, 14 | não |
| O6 | 16 | `driver/lib/src/device/**`, `device/**`, `{doctor,install}_command.dart`, `hosts_consistency_test.dart` | 1, 12, 13 | Wi-Fi |
| O7 | 17 | `driver/lib/src/run/**`, `{run,analyze}_command.dart` | 8, 10, 11, 13, 16 | Wi-Fi |
| O8 | 18 | `calibration.json`, `chars*`, `calibrate_command.dart`, `hosts/*/lib/reader_page.dart` (`kFontScale`), `campaign.yaml` (limiares), fixtures reais e testes das 11 e 13, `screens/` | 17 | Wi-Fi |
| O9 | 19 | `results/<data>-a13/**` (brutos) | 18 | **medição** |
| O10 | 20 | `results/<data>-a13/{day2,report.md,claims.json,campaign.json}`, `pack_command.dart` | 15, 19 | **medição** |
| O11 | 21 | `driver/lib/src/video/**`, `video_command.dart`, `results/<data>-a13/video/` | 20 | **medição** |
| O12 | 22 | `readers/README.md`, `docs/comparativo-concorrentes-a13.md`, `docs/PENDENCIAS.md`, `benchmark/README.md` | 21 | usuário (Step 5) |

- **Conferência:** `campaign.yaml` está nas Tasks 1 (O1), 11 (O4, só `tools`), 12 (O5, só `readers`) e 18 (O8): uma por onda. `builds/` é escrito por host nas O2–O4 (arquivos distintos) e reescrito inteiro só na 12 (O5). `hosts/*/lib/reader_page.dart` só volta a mudar na 18. As fixtures e testes das Tasks 11 e 13 voltam a mudar só na 18.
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
| §9.1 rede, operação por adb, ajustes da interface, carga, tela, animações, Samsung, `show_touches`, instantâneo | 16, 19 |
| §9.2 portão de temperatura, repouso, 10 válidas, ordem alternada, retomada em vários dias | 16, 17, 19 |
| §10.1 gestos por script, marcadores, `trace_marker` e plano B | 16, 11, 18 |
| §10.2 vídeo, início frio/quente, `text-stable`/`first-ink`, conferência de página, calibração "atraso conhecido", 3 execuções à mão | 8, 18, 19 (Step 3) |
| §10.3 `turn-response`, `turn-settle` secundária, página 31 | 10, 17, 18 |
| §10.4 SurfaceFlinger por camada, janela, quadro perdido, medidas por sequência, conferência cruzada | 11, 15, 18 |
| §10.5 rolagem, distância por swipe | 10, 17 |
| §10.6 PSS + Swap somando processos da WebView, `baseline` | 13, 17, 18 |
| §10.7 CPU por `sched`, abertura com Perfetto, `/proc/<pid>/stat` | 11, 17 |
| §10.8 APK, delta, nota da WebView | 13, 15, 17 (F) |
| §10.9 plano A–F | 1 (`campaign.yaml`), 17, 19 |
| §10.10 capturas por escrita | 18 |
| §11 estatística, margem clara, fator, generalização, segundo dia | 14, 20 |
| §12 layout, driver em Dart com os comandos, tag, `pubspec.lock` e análise por host | 1, 2, 4–9, 19 (tag) — desvio: `books/prepare.dart` virou `prepare-books` |
| §13 `campaign.json`, `runs.csv`, `runs/`, `frames/`, `screens/`, `report.md`, brutos na release | 1, 8, 15, 17, 18, 20 |
| §14 vídeo: concorrente, execução mediana, montagem, saídas, não publicar sem margem | 21 |
| §15 `claims.json`, "leve", PENDENCIAS, `benchmark/README.md`, 1.0 | 14, 22 |
| §16 critérios 1–10 | 1: 12 · 2: 16, 19 · 3: 18, 19 · 4: 19 · 5: 20 · 6: 20 · 7: 14, 21 · 8: 22 · 9: 22 · 10: 22 |
| §17 riscos: readium, cosmos, AOT, térmica, Samsung, WebView, swap, `screenrecord`, `trace_marker`, camadas | 5, 9, 4–12, 16, 17, 18, 19, 21 |

**Nomes conferidos entre as tasks:**
- `ProcessRunner`: Tasks 1, 8, 11, 16.
- `Thresholds`, `ThermalSpec`, `StatsSpec`, `ToolsSpec`, `Scenario`: Task 1 → 8, 10, 11, 14, 16, 17.
- `FrameSummary`, `InkMask`, `iou`, `rowProfile`: Task 8 → 10, 17; `TouchSignature`, `touchPresent`: Task 8 → 10, 18.
- `analyzeGesture`, `summarize`, `crossCheckDiverges`: Task 11 → 15, 17.
- `appPids`, `pssPlusSwapKb`, `measureApk`, `apkDeltas`: Task 13 → 17.
- `cellStats`, `compareCell`, `worstOfDays`, `allowedClaims`: Task 14 → 15, 20, 21.
- `Device`, `waitForGate`, `captureConditions`: Task 16 → 17, 18, 19.
- `roundOrder`, `runCampaign`: Task 17 → 19, 20.
