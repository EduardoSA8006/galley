# Galley — Medidor em aparelho Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Um comando, `medir`, que compara duas versões do Galley num celular Android em ~22 min (PRs 1 a 3) e, depois, o Galley com outros leitores (PRs 4 a 7).

**Architecture:** Pacote Dart próprio em `benchmark/device/`, em camadas `core` ← `shared` ← `features`. Um app de teste gerado por versão (`flutter create` mais um molde pequeno) abre o livro sozinho e grava o instante do primeiro quadro com a página certa; o PC só instala, abre, lê e calcula. Todo teste roda contra um `adb` falso.

**Tech Stack:** Dart ≥ 3.13, Flutter ≥ 3.47 (molde), `args`, `crypto`, `path`, `test`; `archive` só nos testes do molde.

**Spec** (o executor lê a seção indicada em cada PR; o plano não a repete): `docs/superpowers/specs/2026-12-23-galley-medidor-aparelho-design.md`, citada como **[S]**.

Código antigo a copiar, arquivo por arquivo, da branch **local** `cmp-lockcheck`, prefixo `benchmark/competitors/readers/`, citado como **[V]**. Ler com `git show cmp-lockcheck:benchmark/competitors/readers/<arquivo>`. Nunca fazer merge nem push dela. Caminhos sem prefixo são relativos a `benchmark/device/`.

## Mapa dos PRs

| PR | Branch | Pode começar | Precisa do celular | Linhas | Modelo |
|---|---|---|---|---|---|
| 1 app de teste e marca | `feat/medidor-host` | **hoje**, de `origin/main` | não | ~1.000 | opus |
| 2 `medir versoes` | `feat/medidor-versoes` | tarefas 2.1 a 2.5 **hoje** (só a 2.6 usa o PR 1) | código não; **merge só depois da sessão B** | ~1.500 | opus; 2.1 e 2.5 sonnet, revisão opus |
| V validação da marca | `cmp/marca-video`, **local, nunca publicada** | depois do PR 1 | código não; execução na sessão B | ~250 | opus |
| 3 completo, contribuição, APKs | `feat/medidor-completo` | depois do 2 | não (confere na sessão C) | ~1.500 | sonnet; revisão opus |
| 4 análise de vídeo e traço | `feat/medidor-analise` | depois do 1 | não | ~4.000 | sonnet; revisão opus |
| 5 hosts dos leitores e calibração | `feat/medidor-calibracao` | depois do 2 e do 4 | execução na sessão C | ~4.000 | opus |
| 6 `medir leitores` | `feat/medidor-leitores` | depois do 5 | execução na sessão C | ~2.500 | opus |
| 7 landing | `feat/medidor-landing` | depois do 6 e do design aprovado | não | ~1.200 | opus |

- A spec e este plano entram antes, num PR só de documentos (`docs/medidor-aparelho`), ou dentro do PR 1, como o controlador preferir.
- **Fatia 1 = PR 1 + PR 2, no máximo 2.500 linhas.** Se passar, sai conteúdo do 2 para o 3; nunca os filtros da marca, a limpeza ou o `adb` falso.
- Os PRs 4 a 7 estão só com objetivo, interfaces, riscos e aceite: cada um ganha plano próprio quando chegar a vez.
- Só este trabalho toca `benchmark/device/`: não disputa arquivo com as outras frentes. Exceções: `benchmark/analysis_options.yaml` (1.1), `docs/PENDENCIAS.md` e `tool/site/` (PR 7).
- Merge só com OK do usuário, um por vez. Worktree por PR: `git fetch origin && git worktree add .worktrees/<nome> -b <branch> origin/main`.

## Sessões no celular

Três sessões, com hora marcada com o usuário. Nada mais toca o aparelho.

| sessão | quando | o que | tempo [E] |
|---|---|---|---|
| **A** restauração | já, antes de qualquer outra | roteiro em `.superpowers/medicao-aparelho/roteiro-restauracao.md`, com a ferramenta antiga | ~15 min, usuário ao lado |
| **B** `versoes` | PR 2 e PR V prontos e revisados | capítulo "Sessão B" | ~3 h 15; 15 min com o usuário |
| **C** `leitores` | PRs 3, 5 e 6 prontos | calibração, perfil completo de `versoes`, primeira campanha | ~4 h 30; pode ser à noite |

Sem celular ficam prontos: o PR 1 inteiro, todo o código do 2 e do V, o 3, o 4 e o código do 5 e do 6.

## Global Constraints

- **`versoes` não altera nenhum ajuste do celular.** Só instala e remove apps com o prefixo próprio, abre, encerra e lê. Não cria pasta no aparelho: o resultado fica na pasta do app e sai com ele. Comando fora da lista de permissão lança antes de chegar ao `adb`.
- **Nunca** mexer em Play Protect ou verificação de instalação, em nenhum medidor.
- **Prefixo dos apps:** `online.eduardoalves.galleybench.`; variantes `a` e `b`.
- **API do Galley:** o molde importa só `package:galley/galley.dart`; o interno é lido por nome. Nada muda em `lib/`.
- **Versões:** garantia da 0.2.0 em diante; mesmo Flutter nos dois lados.
- **Valores fixos, em `lib/src/shared/rules.dart`:** 12 pares (rápido), 30 (completo); 3 quentes; observação 2 s; prazo da marca 20 s; aquecimento 8 execuções; portão ±2 °C; par ±1 °C, espera até 2 min; bloco novo após 5 min; repouso mínimo 10 s; confiança 98,3%; "sem diferença" 0,95–1,05; espera do cabo 10 min.
- **Privacidade:** o JSON só tem as chaves da lista de [S] §7. Serial nunca é gravado nem mostrado em arquivo. Nos testes, só `APARELHO-FALSO-1` e `APARELHO-FALSO-2`, de uma constante.
- **APKs dos concorrentes não são publicados** *(decidido pelo usuário)*; os do Galley podem ser.
- **CI comum sem custo:** nada em `ci.yml`. O workflow próprio só roda quando `benchmark/device/**` muda, mais uma vez por semana.
- **Fora do pacote:** `/benchmark/` já está no `.pubignore`; conferido no F4.
- **Camadas:** `features` importa `shared`, que importa `core`; uma feature não importa outra. Teste próprio confere (Task 1.1).
- **Testes:** todo defeito tem teste que falha antes; teste de "nada acontece" tem controle positivo.
- **Repo:** commits em pt-BR com acentos, `tipo(escopo): …`, sem Co-Authored-By nem menção a IA, sem `--no-verify`, `git stash`, `pkill` nem force-push. Implementador não faz push, não abre PR, não toca celular nem emulador.
- **Máquina:** `dart test -j 2` e um build Android por vez.

### Fechamento padrão (F1–F7), em todo PR

- [ ] **F1.** `git fetch origin && git rebase origin/main`.
- [ ] **F2.** De `benchmark/device/`: `dart pub get && dart analyze --fatal-infos && dart test -j 2` → sem achado, PASS. De `benchmark/`: `dart analyze --fatal-infos` → sem achado. Da raiz: `dart format --output=none --set-exit-if-changed .` → 0.
- [ ] **F3.** Dado pessoal: `dart run tool/scan_personal.dart` (Task 1.1) → `nada encontrado`, com o celular conectado se houver um. Conferir à mão toda gravação que entra.
- [ ] **F4.** Da raiz: `dart pub publish --dry-run | grep benchmark` → nada.
- [ ] **F5.** `docs/PENDENCIAS.md` conforme o capítulo. **Sem CHANGELOG** nos PRs 1 a 6: o pacote não muda.
- [ ] **F6.** Relatório ao controlador, até 12 linhas: commits, teste que falhava, linhas somadas, dúvidas.
- [ ] **F7. (controlador)** Revisão, PR curto, CI verde, OK do usuário, merge.

**Pronto** quer dizer: F1–F6 feitos, revisão sem achado aberto e o critério do capítulo atendido.

## Review Focus

1. **Dois aparelhos conectados (celular e emulador):** a ferramenta lista e pede `--aparelho`; nunca escolhe sozinha → Task 2.2.
2. **A segunda variante não instala (pouco espaço, recusa na tela):** a primeira é removida e nada fica para trás → Task 2.6.
3. **Tela de taxa variável (60/90/120 Hz) que muda no meio do par:** o par é refeito; a taxa vai no resultado → Task 2.4.
4. **Celular reiniciado no meio:** tratado como cabo solto, com aquecimento e bloco novos; nada medido antes se perde → Task 2.6.
5. **Dois `medir` ao mesmo tempo:** o segundo recusa, dizendo que há uma medição em curso → Task 2.6.

---

## PR 1 — App de teste e marca ([S] §3.1, §3.4)

### Task 1.1: Pacote, livros e guardas

**Files:**
- Create: `pubspec.yaml` (`galley_device_meter`, `publish_to: none`), `analysis_options.yaml` (inclui o da raiz, exclui `hosts/**` e `.runs/**`), `.gitignore` (`.runs/`)
- Create: `lib/src/shared/books.dart`, `lib/src/shared/rules.dart`, `tool/scan_personal.dart`
- Modify: `benchmark/analysis_options.yaml` (excluir `device/**`, com o motivo, como os vizinhos)
- Test: `test/shared/books_test.dart`, `test/layering_test.dart`, `test/personal_data_test.dart`

**Interfaces:**
- Produces:

```dart
final class MeterBook {
  const MeterBook({required this.id, required this.corpusId,
      required this.sha256, required this.url, required this.spineIndex,
      required this.prefix});
  final String id;        // 'small' | 'large'
  final String corpusId;  // nome do arquivo no cache do corpus
  final String sha256;
  final Uri url;
  final int spineIndex;   // onde o app abre
  final String prefix;    // 40 primeiros caracteres do texto, sem espaços repetidos
}
const List<MeterBook> meterBooks;
typedef Download = Future<List<int>> Function(Uri url);
Future<File> fetchBook(MeterBook b, {required Directory cache,
    Directory? corpusCache, Download? download});
```

- Livro `small`: `pg-frankenstein`, sha256 `4af39abf2fce568360b493c01d3d1a1be8cdf01ab2d819cac58c32b9320af4d6`, prefixo `The Project Gutenberg eBook of Frankenst`. Livro `large`: `pg-war-and-peace`, sha256 `7b032ea0ead55ad5ce2d00ef05761dc63497d9b27d0f278f8d05f696961782fa`, prefixo `The Project Gutenberg eBook of War and P`. Os dois com `spineIndex: 1` (o item 0 é capa só de imagem) e a `mirrorUrl` de `corpus/manifest.json`.

- [ ] **Step 1: Testes que falham.**
  - `fetchBook` devolve o arquivo do cache sem baixar; copia de `corpusCache/dl/<corpusId>.epub` se o sha256 bate; baixa se não há; sha256 errado lança `StateError` com o id do livro e não deixa arquivo no cache.
  - `meterBooks` bate com `corpus/manifest.json` (id, sha256, url).
  - Camadas: nenhum arquivo de `core/` importa `shared/` ou `features/`; nenhum de `shared/` importa `features/`; nenhuma feature importa outra. Controle: uma string com import proibido é acusada.
  - Dado pessoal: em todo arquivo versionado do pacote, o que vem depois de `-s ` em chamada de `adb`, ou antes de `\tdevice`, é `APARELHO-FALSO-1|2`; nenhum `/home/<nome>/`, `/Users/<nome>/` ou e-mail. Controle: um serial inventado de 11 caracteres é acusado.
- [ ] **Step 2:** `dart test` → FAIL.
- [ ] **Step 3: Implementar.** `scan_personal.dart` roda a mesma checagem e, se houver aparelho em `adb devices`, procura o serial de cada um nos arquivos rastreados e nos commits de `origin/main..HEAD`. Mostra só o arquivo, nunca o serial. `rules.dart` guarda os "Valores fixos" e `const int rulesVersion = 1`.
- [ ] **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): pacote do medidor em aparelho, livros e guardas`.

### Task 1.2: Reconhecer a página certa

**Files:**
- Create: `hosts/galley/lib/page_probe.dart`, `hosts/galley/test/page_probe_test.dart`, `hosts/galley/test/support/epubs.dart`

**Interfaces:**
- Produces:

```dart
enum PageVerdict { none, ok, wrongPage, unavailable }
typedef PageHit = ({PageVerdict verdict, RenderObject? page, Object? content});
PageHit inspectPage(RenderObject root,
    {required int spineIndex, required String prefix});
```

- `epubs.dart`: `Uint8List tinyEpub({required List<String?> chapters})`, com `archive`; `null` declara o capítulo no spine e deixa o arquivo fora do zip. Textos inventados.

- [ ] **Step 1: Testes que falham** (`testWidgets`, `GalleyReader` real, tela de 400 × 800):

| caso | `verdict` |
|---|---|
| antes de `open` | `none` |
| aberto em `at: DocumentPosition(1, 0, 0)`, texto certo | `ok` |
| aberto no começo, esperado o spine 1 | `wrongPage` |
| spine certo, prefixo diferente | `wrongPage` |
| capítulo 1 ausente, Galley ≥ 0.2.4 | `unavailable` |
| capítulo 1 ausente, Galley < 0.2.4 | `wrongPage` (o leitor pula em silêncio) |
| página só com imagem | `none` |

- [ ] **Step 2:** rodar numa cópia gerada à mão → FAIL.
- [ ] **Step 3: Implementar.** Percorrer com `visitChildren`; `o.runtimeType.toString() == 'RenderGalleyPage'`, `RenderBox` com tamanho não vazio; ler por `dynamic`: `snapshot.content`, dele `start.spineIndex`, `paragraphs[i].spec.text` e `unavailable`. `NoSuchMethodError` só em `unavailable` vira `false` (não existe antes da 0.2.4); nos outros, deixar subir: o interno mudou. O texto é a junção dos parágrafos, com `\s+` virando um espaço.
- [ ] **Step 4:** → PASS com 0.2.0, 0.2.4 e 0.2.5. **Step 5: Commit** `feat(medidor): o app de teste reconhece a página certa`.

Base: sonda em release no Linux com 0.1.0, 0.2.0, 0.2.4 e 0.2.5; os nomes acima existem nas quatro.

### Task 1.3: O instante da marca

**Files:**
- Create: `hosts/galley/lib/open_mark.dart`, `hosts/galley/test/open_mark_test.dart`

**Interfaces:**
- Consumes: `inspectPage`.
- Produces:

```dart
const int markVersion = 1;
final class OpenMark {
  final int? rasterFinishUs;   // relógio monotônico
  final int? changedAtUs;      // última troca de conteúdo depois da marca
  final String? invalid;       // 'marca-ausente' | 'pagina-errada' |
                               // 'capitulo-indisponivel' | 'falha-de-pintura' | 'sem-foco'
}
final class MarkRecorder {
  MarkRecorder({required PageHit Function() inspect,
      required int Function() frameNumber, required int Function() nowUs});
  void onFrameEnd();                       // callback pós-quadro
  void onTimings(List<FrameTiming> t);     // SchedulerBinding.addTimingsCallback
  void onDiagnostic(String code);          // sink público do controller
  void onFocusLost();
  Future<OpenMark> get result;
}
```

- [ ] **Step 1: Testes que falham**, com `FrameTiming` construído e relógio falso:
  - hit `ok` no quadro 7; tempos chegam em lote com 6, 7 e 8 → `rasterFinishUs` é o do 7. Os tempos chegando **antes** e **depois** do hit dão o mesmo.
  - depois do hit, `inspect` não é mais chamado; a troca de conteúdo é vista pela identidade do `content` do mesmo objeto.
  - conteúdo troca 300 ms depois → `changedAtUs` preenchido; sem troca → `null`.
  - `wrongPage` e `unavailable` encerram na hora com o motivo; nenhum `rasterFinishUs`.
  - `reader.paintFailed` antes do fim da observação → `falha-de-pintura`; outro código não invalida.
  - 20 s sem página, ou página sem `FrameTiming` → `marca-ausente`. Perda de foco → `sem-foco`.
  - `result` só completa 2 s depois da marca.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(medidor): instante do primeiro quadro com a página`.

### Task 1.4: Uma execução dentro do app

**Files:**
- Create: `hosts/galley/lib/main.dart`, `hosts/galley/lib/run_flow.dart`, `hosts/galley/android/MainActivity.kt.tmpl`, `hosts/galley/test/run_flow_test.dart`

**Interfaces:**
- Produces, protocolo entre PC e app (`v: 1`):
  - abrir: `am start -W -n <pkg>/.MainActivity --es run <id> --es mode run|hold`; `run` casa com `^[a-z0-9-]{1,40}$`. `hold` num app já aberto mostra a página vazia.
  - resultado: `/sdcard/Android/data/<pkg>/files/<id>.json`, escrito em arquivo temporário e renomeado:

```json
{"v":1,"markVersion":1,"run":"p01-a","state":"done",
 "cold":{"ms":1873.2,"openToMarkMs":702.1,"firstFrameMs":612.0,"changedAfterMs":null,"invalid":null},
 "warm":[{"ms":210.4,"changedAfterMs":null,"invalid":null}],
 "refreshRate":60.0,"markMonoUs":0,"bootMinusMonoNs":0}
```

- Sequência: copia o livro dos assets na primeira vez (modo `hold`, no aquecimento); fria: `ms` = marca − `Process.getStartUptimeMillis()`; três quentes com página vazia de 500 ms entre elas, `ms` = marca − instante da chamada; grava `done` com a página ainda aberta, para o PC ler a memória.

- [ ] **Step 1: Testes que falham** (`run_flow` com abertura e relógio falsos): ordem `cold, warm, warm, warm`; cada quente cria controller e `EpubBook` novos e fecha os anteriores; quente inválida não apaga as outras; fria inválida encerra sem quentes, com `state: done`; `firstFrameMs > ms` → fria inválida `marca-ausente` (relógios incoerentes); `run` fora do padrão é recusado.
- [ ] **Step 2:** → FAIL.
- [ ] **Step 3: Implementar.** Só `package:flutter/widgets.dart`: sem `material_ui`, para valer no Flutter 3.47. `GalleyController(layout: GalleyLayout(mode: ReadingMode.singlePage), diagnostics: …)` e `open(book, at: DocumentPosition(b.spineIndex, 0, 0))`. Kotlin (~60 linhas): canal `galleybench/launch`; `FLAG_KEEP_SCREEN_ON`, `screenBrightness = 0.5f` e `preferredRefreshRate = 60f` **na janela**; `onNewIntent`; `onWindowFocusChanged`; `overridePendingTransition(0, 0)`.
- [ ] **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): o app de teste faz uma execução completa`.

### Task 1.5: Gerar e compilar uma variante

**Files:**
- Create: `lib/src/core/process_runner.dart`, `lib/src/features/versoes/variant.dart`, `lib/src/features/versoes/variant_builder.dart`, `tool/variante.dart`
- Test: `test/features/versoes/variant_test.dart`, `variant_builder_test.dart`

**Interfaces:**
- Produces:

```dart
typedef ProcessRunner = Future<ProcessResult> Function(
    String exe, List<String> args, {String? workingDirectory});
sealed class GalleySource {
  static GalleySource parse(String v); // '0.2.4' | caminho; senão FormatException
}
final class PublishedGalley extends GalleySource { final String version; }
final class LocalGalley extends GalleySource {
  final Directory root; final String commit; final bool dirty;
}
final class BuiltVariant {
  final String slot;                 // 'a' | 'b'
  final GalleySource source;
  final File apk; final String apkSha256;
  final Map<String, String> dependencies; // do pubspec.lock gerado
  final String flutterVersion;
}
final class VariantBuilder {
  VariantBuilder({required Directory runsDir, required ProcessRunner run});
  Future<BuiltVariant> build(String slot, GalleySource s, {required String abi});
  Future<Directory> generate(String slot, GalleySource s); // sem compilar
}
```

- [ ] **Step 1: Testes que falham** (processos falsos):
  - `generate` chama `flutter create --platforms=android --org online.eduardoalves.galleybench --project-name <slot>`, copia `hosts/galley/{lib,test}`, escreve o Kotlin com o pacote do slot, o `pubspec.yaml` com a origem certa e os dois livros nos assets.
  - `build` usa `flutter build apk --release --target-platform <plataforma>`: `arm64-v8a` → `android-arm64`, `armeabi-v7a` → `android-arm`, `x86_64` → `android-x64`; outra ABI → erro em português.
  - Mesma origem, molde, Flutter e ABI → não compila de novo; árvore local suja sempre compila.
  - Slot fora de `a|b` recusado. `flutter` ausente e build que falha → `VariantFailure` com a mensagem e o caminho do log.
  - O `sha256` do molde é igual nos dois slots, fora a linha `package` do Kotlin.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. A chave do cache é o `sha256` de (origem, molde, `flutter --version --machine`, ABI). `tool/variante.dart --galley <v> [--slot a] [--so-testar]` gera e compila, ou gera e roda `flutter test`.
- [ ] **Step 4:** → PASS. **Step 5: Prova real, sem celular:** `dart run tool/variante.dart --galley 0.2.4` e `0.2.5` compilam; `apkanalyzer manifest application-id <apk>` → `online.eduardoalves.galleybench.a`; `--so-testar` com 0.2.0, 0.2.4, 0.2.5 e `../..` → PASS.
- [ ] **Step 6: Commit** `feat(medidor): gera e compila o app de teste de cada versão`.

### Task 1.6: Workflow próprio

**Files:** Create `.github/workflows/device-meter.yml`

- [ ] **Step 1:** `on:` `pull_request` e `push` na main com `paths: ['benchmark/device/**', '.github/workflows/device-meter.yml']`; `schedule` semanal; `workflow_dispatch`. `permissions: contents: read`, ações fixadas por hash como em `ci.yml`.
  - job `ferramenta` (`ubuntu-latest`): `dart pub get`, `dart analyze --fatal-infos`, `dart test`.
  - job `molde` (`ubuntu-latest`): `tool/variante.dart --so-testar` para 0.2.0, a última publicada e `../..`. Com `../..` é informativo (`continue-on-error: true`): acusa mudança do interno sem barrar.
  - job `outros-sistemas` (`macos-latest`, `windows-latest`): só `dart test`, `continue-on-error: true`. Se não passar sem trabalho extra, **remover o job** e anotar em PENDENCIAS.
- [ ] **Step 2:** `actionlint .github/workflows/device-meter.yml` → sem achado. `git diff origin/main -- .github/workflows/ci.yml` → vazio.
- [ ] **Step 3: Commit** `ci(medidor): workflow próprio, só quando o medidor muda`. Depois, F1–F7.

**PENDENCIAS:** "Comparativo → sem nada fixo do A13" aponta para esta spec.
**Pronto:** duas variantes compiladas lado a lado sem celular, com a marca testada em 0.2.0, 0.2.4, 0.2.5 e na árvore local.

---

## PR 2 — `medir versoes` ([S] §1, §2, §3.3 a §3.6, §7, §9)

### Task 2.1: `adb` com lista de permissão, e o `adb` falso

**Files:**
- Create: `lib/src/core/adb.dart`, `lib/src/core/clock.dart`; `test/support/fake_device.dart`, `test/support/fake_adb.dart`, `test/support/fake_clock.dart`
- Test: `test/core/adb_test.dart`
- Reuso: [V] `driver/lib/src/device/adb.dart` (`shQuote`, `AdbFailure`, conferência do pacote)

**Interfaces:**
- Produces:

```dart
abstract interface class Clock { int get nowMs; Future<void> delay(Duration d); }
final class Adb {
  Adb({required String serial, required ProcessRunner run, String executable = 'adb'});
  static Future<List<({String serial, String state, String? model})>> devices(
      ProcessRunner run, {String executable = 'adb'});
  Future<String> read(String command);       // só leituras permitidas
  Future<void> install(File apk);            // InstallFailure com o código do Android
  Future<void> uninstall(String pkg);
  Future<int> startApp(String pkg, {required String run, required String mode}); // TotalTime, ms
  Future<void> forceStop(String pkg);
  Future<String?> readResult(String pkg, String run); // null = ainda não existe
}
final class ForbiddenCommand implements Exception {}
final class DeviceGone implements Exception {} // 'device not found' | 'offline' | 'unauthorized'
```

- `read` aceita só comandos que casam com: `getprop`, `settings get`, `pm list packages <prefixo>`, `pidof <pkg>`, `dumpsys` de `battery|thermalservice|trust|window|power|meminfo <pid>|display`, `wm size`, `wm density`, `cat /proc/uptime`, `cat /sys/devices/system/cpu/…/cpuinfo_max_freq`, `df /data`. Argumento com `;`, `|`, `&`, `>`, crase ou `$(` é recusado.
- `FakeDevice`: pacotes, arquivos, processos, ajustes, temperatura, tela, `uptime`, e `List<String> log`; `Map<String, Object?> snapshot()` compara antes e depois. `failNext(FakeFault f)`, com `unplug`, `lock`, `installRestricted`, `installNoSpace`, `appCrash`, `appNeverOpens`, `reboot`, `hot`, `focusLost`.
- `fake_adb.dart`: executável com o mesmo `FakeDevice`, estado em JSON no caminho de `FAKE_ADB_STATE`, para os testes que matam o processo.

- [ ] **Step 1: Testes que falham.** `settings put`, `settings delete`, `svc`, `setprop`, `cmd`, `pm clear` e `settings get x; rm -rf /` → `ForbiddenCommand`, e **nada** no `log`; `settings get global zen_mode` passa (controle). Pacote fora do prefixo é recusado em `install`, `uninstall`, `startApp` e `forceStop`. As três mensagens de aparelho ausente viram `DeviceGone`. `INSTALL_FAILED_USER_RESTRICTED` chega como código, não como texto cru.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. `install` usa `adb install -r <apk>`, depois de ler o `application-id` com `apkanalyzer` ou do `BuiltVariant`. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(medidor): adb com lista de permissão e aparelho falso`.

### Task 2.2: Conferir o PC e o celular

**Files:**
- Create: `lib/src/shared/device_info.dart`, `lib/src/shared/lock_state.dart`, `lib/src/shared/checkup.dart`
- Test: `test/shared/checkup_test.dart`, `lock_state_test.dart`
- Reuso: [V] `driver/lib/src/device/lock_state.dart` e o teste dele

**Interfaces:**
- Produces:

```dart
final class DeviceInfo { // só campos da lista de [S] §7
  Map<String, Object?> toJson();
}
Future<DeviceInfo> readDeviceInfo(Adb adb);
final class Problem { final String title; final String fix; final bool blocking; }
Future<List<Problem>> checkPc(ProcessRunner run, {required bool needsFlutter});
Future<List<Problem>> checkPhone(Adb adb);
Future<Adb> pickDevice({String? wanted, required ProcessRunner run});
Future<void> waitUnlocked(Adb adb, Clock clock, void Function(String) say);
```

- [ ] **Step 1: Testes que falham.** Um por caso, com título e instrução: sem `adb`; sem `flutter` (só se precisa); nenhum aparelho; `unauthorized`; **dois aparelhos sem `--aparelho` → lista modelo e posição, não escolhe**; emulador recusado para resultado; Android 6; tela bloqueada; bateria < 30%; economia de energia ligada (aviso); menos de 500 MB livres. `DeviceInfo.toJson()` não tem serial nem fingerprint, mesmo com eles no `getprop` falso.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. Com dois aparelhos, a escolha é `--aparelho <n>`, a posição na lista. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(medidor): confere o PC e o celular em linguagem comum`.

### Task 2.3: Térmica

**Files:** Create `lib/src/shared/thermal.dart`; Test `test/shared/thermal_test.dart`. Reuso: [V] `driver/lib/src/device/device.dart:283-359`

**Interfaces:**
- Produces:

```dart
final class ThermalReading { final double? cpuC; final double batteryC; final int? status; }
Future<ThermalReading> readThermal(Adb adb);
enum Gate { open, reheat }                       // reheat = bloco novo
final class ThermalControl {
  ThermalControl({required Adb adb, required Clock clock});
  bool get limited;                              // sem sensor de CPU
  void addWarmup(ThermalReading r);              // referência = mediana das 3 últimas
  Future<Gate> beforePair();                     // ±2 °C, até 5 min
  Future<bool> beforeSecond(ThermalReading first); // ±1 °C, até 2 min; false = refazer o par
}
```

- [ ] **Step 1: Testes que falham**, com relógio e temperatura falsos: 8 aquecimentos subindo de 30 a 37 °C → referência é a mediana dos 3 últimos; 2,0 °C acima abre, 2,1 espera; **abaixo** também espera; 5 min fechado → `reheat`; segunda a 1,1 °C que cai em 90 s → `true`; que não cai → `false`; alerta térmico do Android ≥ 2 segura; sem `thermalservice` → `limited`, repouso de 10 s e bateria; o repouso mínimo é sempre 10 s; durante a espera, bloqueio de tela chama `waitUnlocked` e não conta no prazo.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): portão térmico relativo ao aquecimento`.

### Task 2.4: Uma execução e o par

**Files:** Create `lib/src/features/versoes/run_once.dart`, `lib/src/features/versoes/pairs.dart`; Test os dois

**Interfaces:**
- Consumes: `Adb`, `ThermalControl`, protocolo da Task 1.4.
- Produces:

```dart
final class RunResult {
  final String slot; final int pair; final int block;
  final double? coldMs, openToMarkMs, warmMs, pssKb; // warmMs: mediana das 3
  final double refreshRate; final ThermalReading start;
  final bool changedAfter; final String? invalid;    // código, nunca texto livre
}
Future<RunResult> runOnce(Adb adb, Clock clock, {required String slot,
    required int pair, required int block, required ThermalReading start});
Iterable<List<String>> pairOrder(); // ['a','b'], ['b','a'], …
Future<({RunResult a, RunResult b})> runPair(/* … */); // refaz até 3 vezes
final class PairFailed implements Exception { final List<String> reasons; }
```

- [ ] **Step 1: Testes que falham.**
  - Comandos em ordem: `force-stop` das duas variantes, `am start` da vez, espera do resultado, `dumpsys meminfo`, `am start` com `hold`. O app da vez **fica na frente** até o próximo começar.
  - Resultado com `run` de outra execução é ignorado; app morto (sem `pidof`) → `app-morreu`; sem resultado em 90 s → `sem-resultado`; `sem-foco`, `pagina-errada` e os outros passam como estão; `markVersion` diferente → `molde-antigo`.
  - Uma inválida → o par inteiro é refeito, na mesma ordem, com `run` novo; 3 falhas seguidas → `PairFailed`. Bloqueio e cabo solto não gastam tentativa.
  - Taxa de atualização diferente entre as duas execuções → par refeito.
  - `pairOrder` alterna e, em 12 pares, cada variante começa 6 vezes.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): execução e par alternado`.

### Task 2.5: Razão, intervalo e veredito

**Files:** Create `lib/src/shared/stats.dart`, `lib/src/shared/verdict.dart`; Test os dois

**Interfaces:**
- Produces:

```dart
typedef Ratio = ({double point, double low, double high});
Ratio pairedRatio(List<double> a, List<double> b,
    {double confidence = 0.983, int resamples = 10000, int seed = 42});
enum Verdict { faster, slower, equivalent, unclear, withheld }
Verdict judge(Ratio r, {bool contentChangedDiffers = false});
```

- [ ] **Step 1: Testes que falham.**
  - `a = b` → ponto 1, IC [1; 1], `equivalent`. `b = 0,8a` com ruído de 5% e 12 pares → `faster`. Entradas de tamanhos diferentes, vazias ou não positivas → `ArgumentError`. Mesma semente, mesmo resultado.
  - `judge`: IC [0,81; 0,92] → `faster`; [1,03; 1,20] → `slower`; [0,96; 1,04] → `equivalent`; [0,93; 1,04] → `unclear`; [0,96; 0,99] → `faster` (fora de 1 vem antes de "sem diferença"); com `contentChangedDiffers` → `withheld`.
  - Simulação (tag `slow`), 2.000 sorteios, log-normal com desvio de 7%, 12 pares: falso positivo ≤ 2,5% com razão 1; detecta razão 0,8 em ≥ 95%.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar: mediana das razões por par; reamostrar **pares**. `median` é reescrita aqui (5 linhas): importar `galley_benchmark` traria o Galley local e os concorrentes para dentro da ferramenta. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(medidor): razão pareada, intervalo e veredito`.

### Task 2.6: A sessão e a limpeza

**Files:** Create `lib/src/features/versoes/session.dart`, `lib/src/shared/cleanup.dart`, `lib/src/shared/result_file.dart`, `lib/src/core/atomic_file.dart`; Test os quatro e `test/session_faults_test.dart`

**Interfaces:**
- Consumes: tudo acima e `VariantBuilder`.
- Produces:

```dart
final class SessionPlan { final GalleySource a, b; final List<MeterBook> books; final int pairs; }
Future<File> runSession(SessionPlan p, {required Adb adb, required Clock clock,
    required VariantBuilder builder, required Directory runsDir,
    required void Function(Progress) onProgress});
Future<List<String>> cleanup(Adb adb);  // desinstala os apps do prefixo
const Set<String> resultKeys;           // lista de permissão, por caminho
Map<String, Object?> checkResult(Map<String, Object?> json); // lança em chave desconhecida
```

- Arquivos: `.runs/<id>/runs.jsonl` (uma linha por execução, gravada antes da próxima) e `.runs/<id>/result.json`. `<id>`: data mais 6 caracteres aleatórios. O par de versões sorteia qual fica em `a`.

- [ ] **Step 1: Testes que falham.**
  - Sessão feliz de 12 pares: 8 aquecimentos fora da conta, 24 execuções, `result.json` com só chaves de `resultKeys`, `regras` e `markVersion` gravados.
  - **Nenhum ajuste:** `FakeDevice.snapshot()` igual antes e depois, em toda falha abaixo.
  - Falhas injetadas em 5 pontos da sessão: `unplug` (volta em 2 min → continua; 10 min → para com o que tem), `lock`, `appCrash`, `hot`, `reboot` (uptime menor → aquecimento e bloco novos, pares anteriores mantidos).
  - Segunda variante com `installRestricted` ou `installNoSpace` → a primeira é removida; a mensagem tem a orientação de [S] §3.4.
  - Ctrl+C, `SIGTERM` e `SIGHUP` → limpa e sai com 130, 143 e 129; dois Ctrl+C não pulam a limpeza. `SIGKILL` com `fake_adb.dart` → o próximo `medir` limpa antes de começar.
  - Segundo `medir` com o primeiro vivo → recusa; trava de processo morto é ignorada.
  - App do dono com nome parecido (`online.eduardoalves.outro`) nunca é tocado (controle).
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. `cleanup` lista por `pm list packages` e só remove o que casa com o prefixo e `[a-z0-9_]+`; apps `galleybench` da campanha antiga também saem, com aviso antes. **Step 4:** → PASS.
- [ ] **Step 5: Commit** `feat(medidor): sessão completa, com limpeza em toda saída`.

### Task 2.7: O comando

**Files:** Create `bin/medir.dart`, `lib/src/features/versoes/versoes_command.dart`, `lib/src/features/versoes/report_text.dart`, `lib/src/features/restauracao/restaurar_command.dart`, `README.md`; Test `test/cli_test.dart`, `report_text_test.dart`

**Interfaces:** `medir versoes --a <v> --b <v> [--aparelho <n>] [--sim]`; `medir restaurar`; opção oculta `--adb <caminho>` para os testes. Saída 0 mediu, 1 não mediu, 2 uso errado.

- [ ] **Step 1: Testes que falham** (processo real com `fake_adb.dart` e build falso):
  - sem argumentos, pergunta o que medir; sem `--sim`, nada é instalado antes do "s".
  - a tela antes de começar tem: versões, pares, `Provável: 22 min (de 18 a 35)`, o que se instala e apaga, "Nenhum ajuste do celular muda", o aviso de que menos de 10% costuma sair como "não dá para afirmar".
  - o texto do resultado, linha por linha, para os cinco vereditos, com vírgula decimal; `withheld` mostra os dois instantes; a linha "trecho do Galley na abertura fria" sem veredito; `local` com mudança não commitada e dependências diferentes entre os lados aparecem.
  - **"marca ainda não validada contra vídeo"** aparece enquanto `markValidated` em `rules.dart` for `false`.
  - tempo restante recalculado depois do primeiro par.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. README curto: o que precisa, os dois comandos, o que muda no celular (nada), como ler o resultado.
- [ ] **Step 4:** → PASS; `medir versoes --a 0.2.4 --b 0.2.5 --adb <falso>` de ponta a ponta.
- [ ] **Step 5: Commit** `feat(medidor): medir versoes`. Depois, F1–F6 e **esperar a sessão B** antes do merge.

**PENDENCIAS:** viradas e rolagem em `versoes`; macOS e Windows; o que a sessão B mostrar.
**Pronto:** sessão B aprovada; [S] critérios 1, 2 e 4.

---

## V — Validação da marca contra o vídeo ([S] §3.2)

Worktree `.worktrees/marca-video`, branch local `cmp/marca-video` a partir de `cmp-lockcheck`. **Nunca publicada**; não toca `.worktrees/cmp-campanha`.

### Task V.1: Script, sem celular

**Files:** Create [V] `driver/tool/marca_video.dart`, `driver/test/tool/marca_video_test.dart`

**Interfaces:**
- Consumes: `AdbDevice.startScreenrecord/stopScreenrecord`, `summarizeFrames`, `measureOpen` de [V]; o app do PR 1 com os slots `a` (0.2.4) e `b` (0.2.5); `markMonoUs` e `bootMinusMonoNs` do resultado.
- Produces: `({bool ok, Map<String, Object?> json}) evaluateMark(List<MarkSample> s)`, com `MarkSample = ({String slot, String kind, double markBootMs, double videoBootMs})`.

- [ ] **Step 1: Testes que falham.** 16 amostras por slot e tipo: diferença constante de 58 ms → `ok`; 12 de 16 a até 16,7 ms da mediana → `ok`, 11 de 16 → não; medianas entre slots a 8,3 ms → `ok`, 8,4 → não; menos de 16 válidas → não. Conversão monotônico → BOOTTIME com desvio de 205 s.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. O script grava, abre pelo protocolo da Task 1.4 (fria e a **primeira** quente), puxa e apaga cada vídeo. **Não chama o `doctor`** nem `applySettings`: tela e brilho são da janela do app. **Step 4:** → PASS. **Step 5: Commit** local.

---

## Sessão B — no celular

Pré-requisitos: sessão A concluída; PR 2 e V revisados; celular ≥ 80%, no cabo, fora da capa; APKs já compilados. Usuário: desbloquear, aceitar os avisos de instalação, ligar o Não perturbe. O controlador conduz; nenhum subagente toca o aparelho.

- [ ] **B1. Antes (5 min).** Salvar em `.superpowers/medicao-aparelho/sessao-b/` a saída de `settings get` das chaves do roteiro de restauração.
- [ ] **B2. Ritmo térmico (~25 min).** `medir versoes --a 0.2.5 --b 0.2.5 --sim`; ler do `runs.jsonl` a mediana do tempo por execução, a espera e os pares refeitos.

| mediana por execução | o que fazer |
|---|---|
| ≤ 45 s | seguir com os limites de `rules.dart` |
| 45 a 60 s | seguir; corrigir o tempo mostrado ao usuário e em [S] §3.5 |
| > 60 s, ou > 25% dos pares refeitos | **parar** e levar os números ao usuário antes de mudar limite |

- [ ] **B3. Mesma versão dos dois lados (~45 min).** Mais duas sessões iguais; com a B2, 9 vereditos. **No máximo 1** pode ser `faster` ou `slower`. Dois ou mais: a ferramenta não passa; investigar com superpowers:systematic-debugging.
- [ ] **B4. Marca contra vídeo (~55 min).** `dart run tool/marca_video.dart` (32 execuções). `ok` → `markValidated = true`, com data e aparelho. Não → fica o aviso, e a landing não usa abertura de `versoes`.
- [ ] **B5. Saídas (~15 min).** Ctrl+C no meio; cabo solto por 1 min; matar o processo e rodar `medir restaurar`. Em cada um, `pm list packages` sem o prefixo no fim.
- [ ] **B6. O primeiro número (~22 min).** `medir versoes --a 0.2.4 --b 0.2.5`. Vai para o usuário como saiu, mesmo se a 0.2.5 perder.
- [ ] **B7. Depois (5 min).** Repetir a leitura da B1: `diff` vazio, fora o que o usuário mudou à mão. Nenhum app do prefixo.
- [ ] **B8.** Commits no PR 2: `docs: resultado da prova do medidor no A13` ([S], tempos com **[M]**) e, se passou, `feat(medidor): marca validada contra vídeo`. Depois, F1–F7 do PR 2.

---

## PR 3 — Completo, contribuição e APKs prontos ([S] §2.2, §3.5, §7, §8)

### Task 3.1: Retomar

**Files:** Modify `lib/src/features/versoes/{session,versoes_command}.dart`; Create `lib/src/features/versoes/resume.dart`; Test `test/resume_test.dart`

**Interfaces:** `Future<Resumable?> findResumable(Directory runsDir, SessionPlan p, DeviceInfo d)`; `final class Resumable { final String id; final int pairsDone; final String? restartReason; }`

- [ ] **Step 1: Testes que falham.** `SIGKILL` em cada etapa (instalar, aquecer, 1ª e 2ª do par, entre pares, calcular), retomar e terminar: mesma ordem e semente da sessão sem a morte; par pela metade é refeito; aquecimento e bloco novos. Mudou Android, `sha256` dos APKs, `rulesVersion` ou aparelho → recomeça e diz qual. Última linha cortada do `runs.jsonl` é descartada; linha ilegível no meio para com erro.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): retoma a sessão interrompida`.

### Task 3.2: Perfil completo e disco cheio

**Files:** Modify `lib/src/shared/rules.dart`, `lib/src/features/versoes/{session,versoes_command,report_text}.dart`; Test os existentes e `session_faults_test.dart`

- [ ] **Step 1: Testes que falham.** `--perfil completo`: 30 pares de `small` e 30 de `large`, alternados por par, seis vereditos com confiança `1 − 0,05/6`; tela com `Provável: 1 h 25 min`. Duas sessões do mesmo par no mesmo aparelho: o resultado traz `sessoes: 2`, e nenhum caminho junta os dados. Disco cheio no PC (escrita que lança) e no celular (`df` abaixo do limite no meio) → para com mensagem e limpa. O PC fica acordado: `systemd-inhibit` se existir; senão, aviso.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): perfil completo`.

### Task 3.3: Contribuição

**Files:** Create `lib/src/features/versoes/contribution.dart`, `results/README.md`, `test/results_test.dart`; Test `contribution_test.dart`

**Interfaces:** `File writeContribution(Map<String, Object?> result, {required Directory results});` → `results/versoes/<modelo>/<data>-<id>.json`

- [ ] **Step 1: Testes que falham.** Modelo vira nome de pasta seguro (`SM-A135M`, `Moto G(7)` → `moto-g-7`); árvore local com mudanças é recusada; data sem hora; bateria em faixas de 10; a saída mostra o JSON inteiro e os passos do PR, e **nada é enviado**. `results_test.dart` lê todo `results/**/*.json`: chaves da lista, até 200 KB, livros e regras conhecidos, ordem alternada, razão e IC recalculados iguais a 1e-9. Controles: um arquivo com `serial`, um com a razão alterada e um sem uma medida, todos acusados.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): arquivo de contribuição conferido por teste`.

### Task 3.4: APKs prontos do Galley

**Files:** Create `.github/workflows/device-meter-apks.yml`, `lib/src/features/versoes/prebuilt.dart`, `hosts/prebuilt.json`; Test `prebuilt_test.dart`

**Interfaces:** `Future<BuiltVariant?> findPrebuilt(String slot, PublishedGalley s, {required String abi, required Directory cache, Download? download})`

- [ ] **Step 1: Testes que falham.** Usa o pronto só se os **dois** lados são versões publicadas, têm APK pronto e o mesmo Flutter e `markVersion`; senão, compila os dois. `sha256` diferente de `prebuilt.json` → recusa e apaga. Com os dois prontos, `checkPc` não pede Flutter nem SDK.
- [ ] **Step 2:** → FAIL. **Step 3:** implementar. O workflow é `workflow_dispatch`, com a lista de versões: compila `a` e `b` universais, compila `medir` para Linux e cria um **rascunho** de release `medidor-<n>`; o nome não casa com `v*`, então `release.yml` não dispara. Publicar é passo do controlador, com OK do usuário. Só hosts do Galley: um teste recusa outro nome em `prebuilt.json`.
- [ ] **Step 4:** → PASS. **Step 5: Commit** `feat(medidor): apps de teste prontos das versões publicadas`.

### Task 3.5: Guia

- [ ] `README.md` com seção em inglês; caminho **sem Flutter** primeiro; as orientações de fabricante de [S] §3.4; como contribuir; limites. Link em `benchmark/README.md`. Conferir cada comando com o `adb` falso. **Commit** `docs(medidor): guia de uso`. Depois, F1–F7.

**PENDENCIAS:** `enviar` automático. **Pronto:** pessoa com só o `adb` mede duas versões publicadas (conferido na sessão C).

---

## PRs 4 a 7 — a detalhar quando chegar a vez

### PR 4 — Análise de vídeo e traço ([S] §4, "Emendas")

- **Objetivo:** trazer de [V] `driver/lib/src/analysis/` o que mede de fora, e a spec de 12-04 com as emendas de [S].
- **Interfaces:** `summarizeFrames`, `measureOpen`, `presentations`, `screenrecord_meta`, `trace_processor`, sem nada fixo do A13: `frameMs` e geometria viram parâmetros. Ficam de fora `gestures_video.dart` e a CPU da abertura.
- **Riscos:** gravações de teste com dado pessoal: `perfetto` e `dumpsys` são **refeitos** com nomes falsos ou cortados, e o `.pftrace` real de 183 KB só entra depois de inspecionado; tamanho do PR, que pode ser dividido em vídeo e traço.
- **Aceite:** testes trazidos passam; F3 limpo; nenhuma constante 540, 1204, 16,67 ou `SM-A135M` em `lib/`; `trace_end.sql` vazio é erro, não silêncio.

### PR 5 — Hosts dos leitores e calibração ([S] §4.4, §4.5)

- **Objetivo:** os quatro concorrentes e o `baseline`, compilados no PC de quem mede, e a calibração por aparelho.
- **Interfaces:** `Calibration calibrate(Adb, …)` com aceite ou motivo; `GlobalSetting` com ler, aplicar, restaurar e conferir, e a **lista vazia**; `bookId` por livro no `cosmos_epub`; `Adb` ganha `input` e `screenrecord`, só para `leitores`; `stopPerfetto` apaga o traço.
- **Riscos:** `screenrecord` sem relógio fora do A13; versões dos concorrentes que não compilam em outro Flutter; licença: nada deles é publicado.
- **Aceite:** no aparelho falso, cada recusa diz o motivo e o que ainda dá para fazer; no A13 (sessão C), a calibração passa sem intervenção em até 20 min; ajuste só entra com prova.

### PR 6 — `medir leitores` ([S] §4.1, §4.2)

- **Objetivo:** perfil da landing em ~1 h 45, e o completo.
- **Interfaces:** `SequentialRule.next(primary)` com avaliações em 5, 6, 8 e 10; `resultKeys` estendida; reaproveita sessão, térmica, limpeza, retomada e contribuição do `versoes` (subir para `shared` o que os dois usam).
- **Riscos:** os ~95 s por sequência de viradas não foram medidos; os 55 s por abertura também.
- **Aceite:** as simulações de [S] §4.2 viram teste; veredito só na abertura fria; quente e memória sem veredito e com o mesmo destaque; `falhou` depois de 3 falhas iguais; no A13, até 2 h 30.

### PR 7 — Landing ([S] §10)

- **Objetivo:** `results.json` v2, gerado de `results/`, e a página.
- **Interfaces:** `tool/site/lib/src/results.dart` aceita `v: 2` e mantém o v1; gerador em `tool/site/`.
- **Riscos:** design por decidir *(o usuário decide neste PR)*; começa pela skill impeccable e pelo OK dele.
- **Aceite:** sem `results.json`, a página fica como hoje; perda do Galley aparece com o mesmo peso; quente ao lado da fria; cada aparelho separado.

### Sessão C — no celular

Uma noite, com os PRs 3, 5 e 6 prontos: calibração (~20 min), perfil completo de `versoes` com os APKs prontos (~1 h 25), `leitores` da landing (~1 h 45 a 2 h 30), limpeza e conferência como na B7.
