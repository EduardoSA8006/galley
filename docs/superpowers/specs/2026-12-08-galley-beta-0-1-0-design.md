# Galley — Preparação da beta 0.1.0 para o pub.dev

- **Data:** 2026-12-08
- **Status:** rascunho para aprovação
- **Documento pai:** `2026-11-24-galley-arquitetura-design.md`; segue `2026-12-08-galley-metadados-design.md` (PR #12).
- **Insumos:** `docs/PENDENCIAS.md` §"Antes da primeira publicação no pub.dev" e §"Beta 0.1.0 — metadados do livro"; levantamento do repositório nesta data (números abaixo).
- **Entrega:** uma branch `chore/beta-0.1.0`, empilhada sobre `feat/metadados` (PR #12) e rebaseada na `main` quando o #12 entrar **[R]**; um PR único **[U]**, executado por subagentes em ondas paralelas **[U]**.

Legenda das decisões: **[U]** decisão do usuário; **[R]** decisão do redator deste spec, revisável (lista na §12).

## 1. Intenção e porquê

O Galley está pronto para a primeira publicação: SP1–SP7 concluídos e metadados refeitos no #12. Falta o que faz dele um **pacote publicável e adotável**: `pubspec` e `CHANGELOG` de verdade, avisos de licença de terceiros, documentação pública em inglês, exemplo que não quebra, CI que garante o `dry-run` e o pana, e os arquivos de comunidade. A versão é **0.1.0** **[U]**: uma beta pública, com a API ainda livre para quebrar em versão menor, mas com documentação e política de estabilidade claras.

Publicar é quase permanente (não se apaga versão), então tudo o que dá para conferir antes vira critério de aceite deste PR.

## 2. Objetivos

1. `flutter pub publish --dry-run` com 0 avisos e pana com a pontuação máxima possível; o que faltar, explicado no PR **[R]**.
2. Metadados do pacote completos no `pubspec.yaml` (versão, descrição em inglês, links, topics, plataformas).
3. Avisos de terceiros (padrões de hifenização, dados Unicode, folha padrão do WHATWG) cumpridos no pacote e na tela de licenças dos apps.
4. **README como apresentação do produto** **[U]**, em inglês, com espelho `README.pt-BR.md` **[U]**; **guias por tarefa** em inglês e português no repositório, fonte única que o site só espelha **[U]**, com testes de paridade e de divergência do site **[U]**.
5. Dartdocs da API pública em inglês, sem jargão interno, com um teste que impeça o jargão de voltar **[U]**.
6. Política de estabilidade escrita e as decisões de API pendentes resolvidas ou adiadas com registro.
7. Exemplo, CI, testes e arquivos de comunidade no nível de um pacote público.

## 3. Não-objetivos

- **Landing de verdade e números do comparativo com concorrentes:** outro trabalho (skill impeccable, números oficiais, vídeo). Este PR só põe na raiz do site uma página provisória simples, que aquele trabalho substitui (§7.13).
- **Publicar de fato, DNS, Search Console e publisher:** ficam com o mantenedor (§10).
- **Migração do `xml` 7.x:** segue adiada até o Flutter estável trazer Dart ≥ 3.14.1 (PENDENCIAS, "Dependem de upstream").
- **APIs novas sugeridas pelos atritos** (`linksIn`, `toHighlight`, `onTapOutside`, entrada atual do sumário): aditivas, ficam para 0.2+ (§7.4).
- **Publicação automática por OIDC:** depois **[R]**.
- **Traduzir comentários internos, specs e PENDENCIAS:** continuam em português **[U]**.

## 4. Anti-objetivos

- **README longo** ou virando manual: guias, desempenho e benchmarks não moram nele.
- **Dartdoc público com jargão interno** (SP, Task, spec, §, ruling, PENDENCIAS, readlivra, "fix round").
- **Publicar algo que não passa no `dry-run`** ou com exemplo de código que não compila.
- **Quebrar a API dos metadados** do #12 ou o formato JSON v1 do `EpubInfo`.
- **Mudar comportamento ao traduzir:** o diff da tradução de dartdocs toca só comentários.

## 5. Restrições

- Flutter mínimo `>=3.47.0` (CI no 3.47.5) e estável atual (3.50.1); Dart `>=3.13.0`.
- `lib/` em feature-first + core; nada de dependência nova em `dependencies`.
- `tool/api_surface` só roda no 3.47.5 (falha local no 3.50.1, ver PENDENCIAS); testes que dependem dele vão para esse job.
- Goldens só no Linux 3.47.5.
- Sem `adb` e sem aparelho: validação por testes, CI e `dry-run`.

## 6. Abordagens

1. **PR único com ondas paralelas (escolhida [U]).** Uma revisão, uma rebase sobre o #12, e o `dry-run`/pana medidos sobre o estado final. Custo: diff grande (a tradução de dartdocs domina); mitigado separando commits por item e com o guarda "só comentários" (§7.6).
2. **Dois PRs (infra/pubspec × documentação).** Revisões menores, mas o pana e o README só fecham com os dois juntos.
3. **Um PR por item.** Doze revisões e rebases empilhadas sobre um PR ainda aberto; caro demais para uma preparação.

### Ondas **[R]**

- **Onda 1 (independentes, em paralelo):** itens 1, 2 e 11 (pubspec, CHANGELOG, `.pubignore`); 3 (NOTICE e licenças); 7 (exemplo e AGP); 8 (CI); 9 (comunidade); 10 (testes); decisões de API de código pequeno do item 4.
- **Onda 2:** item 6 (dartdocs), fatiado por área: `container` + metadados; `reader` (controller, widget, estado, eventos); `reading` + `style` + `core`. O teste-guarda entra antes das fatias.
- **Onda 3:** item 5 (README, README.pt-BR, guias em `doc/en/` e espelho em `doc/pt-BR/`, `doc/snippets/`, README do exemplo), depois da API e da política fechadas; `tool/docs_check`, os testes de paridade, o gerador `tool/site/` com a landing provisória e os workflows `docs`/`docs-site`/`site` podem começar já na onda 1, com árvores mínimas de teste.
- **Onda 4:** verificação: `dry-run`, pana, CI completa nas duas versões do Flutter, revisão final da branch.

## 7. Desenho por item

Cada item lista o estado levantado, o que fazer e os critérios de aceite (CA).

### 7.1 `pubspec.yaml`

**Estado:** `version: 0.0.1`; `description` em português com 52 caracteres; só `repository`; sem `homepage`, `issue_tracker`, `topics`, `platforms`, `screenshots`; `xml: ^6.5.0` (7.2.0 disponível); `lib/` importa `dart:io` e `dart:isolate` (4 arquivos), então não há web.

**Fazer:**

```yaml
version: 0.1.0
description: >-
  Native EPUB reader for Flutter in pure Dart, no WebView: fast, lightweight
  pagination with typography, hyphenation, search and TTS across many languages.
homepage: https://galley.eduardoalves.online
repository: https://github.com/EduardoSA8006/galley
issue_tracker: https://github.com/EduardoSA8006/galley/issues
topics: [epub, ebook, reader, typography, text-layout]
platforms:
  android:
  ios:
  linux:
  macos:
  windows:
```

- A descrição tem 153 caracteres (limite 60–180). O construtor pode ajustar o texto, mantendo o foco: nativo, sem WebView, rápido, leve, muitos idiomas.
- `homepage` sem barra final e sem caminho **[R]**. O site sobe **antes** da publicação no pub.dev **[U]** (§7.13), então o `homepage` responde quando o pana o conferir. `documentation` fica de fora **[R]**: o pub.dev aponta para a referência da API que ele mesmo gera; os guias são alcançados pelo README (§7.5). Se convier, `documentation: https://galley.eduardoalves.online/docs/en/` entra numa versão seguinte.
- **Topics:** até 5, minúsculas, `a-z0-9-`, 2–32 caracteres, começando por letra. O construtor confere a lista em pub.dev/topics e prefere os já usados (`epub`, `ebook`, `reader`) aos inventados.
- **Screenshots:** nenhuma na 0.1.0 **[R]**; o logo não é captura. Se o mantenedor fornecer uma captura do exemplo (PNG/WebP, < 4 MB), entra em `screenshots:` com `description`.
- `platforms` explícito, igual ao README.

**CA:** `dry-run` sem avisos; pana sem perda em "Follow Dart file conventions"; descrição entre 60 e 180 caracteres, em inglês.

### 7.2 `CHANGELOG.md`

**Estado:** só `## 0.0.1` em português (scaffolding), nunca publicado.

**Fazer:** substituir por uma entrada `## 0.1.0`, em inglês, curta: primeira beta pública e o que o pacote faz (abertura de EPUB 2/3 com diagnósticos; motor próprio de CSS, layout e paginação; modos página, página dupla e rolagem; preferências do leitor; seleção, destaques, notas e links; busca; frases para TTS; metadados tipados, capa, `readInfo` com JSON v1; hifenização embutida em pt, en-us, es, fr, de). A entrada 0.0.1 sai **[R]** (não foi publicada). Uma linha aponta a política de estabilidade.

**CA:** pana reconhece a entrada da versão atual; nenhuma referência interna.

### 7.3 Licenças de terceiros

**Estado:** nenhum `NOTICE`, nenhum uso de `LicenseRegistry`. Embutidos em `lib/`:

| Origem | Onde | Licença | Exigência |
|---|---|---|---|
| hyph-utf8 `hyph-pt.tex` | `layout/data/hyphenation/hyph_pt.dart` | BSD 3-clause | reproduzir aviso, condições e isenção na documentação do binário |
| `hyph-en-us.tex` | `hyph_en_us.dart` | all-permissive | preservar aviso de copyright e de licença |
| `hyph-es.tex`, `hyph-fr.tex`, `hyph-de-1996.tex` | `hyph_es/fr/de_1996.dart` | MIT / MIT-X11 | aviso e permissão em todas as cópias |
| Unicode 16.0.0 (`UnicodeData.txt`, `CaseFolding.txt`) | `reading/data/fold_table_data.dart` (gerado) | Unicode License v3 | aviso com as cópias ou na documentação associada |
| HTML Living Standard, seção "Rendering" | `style/data/default_stylesheet.dart` ("baseada em") | CC BY 4.0 | atribuição |

Tabelas ISO 639 de `container/domain/metadata/language_tables.dart` são fatos (códigos), escritas à mão: sem aviso. O construtor confere se há outra origem (grep por "baseado em", "gerado", URLs de terceiros).

**Fazer:**

- `NOTICE` na raiz (inglês), com o texto completo de cada aviso acima, separado por origem, citando o commit fixo do hyph-utf8 (`ORIGEM.md`).
- Registro na tela de licenças **[R]**: `LicenseRegistry.addLicense` com uma `LicenseEntryWithLineBreaks(['galley'], …)` por origem, feito uma vez (guarda estática) na primeira construção de `GalleyController`. Os textos vivem num `const` em `lib/src/core/licenses/third_party_notices.dart`, e um teste confere que o `NOTICE` e o `const` têm o mesmo conteúdo. Não acrescentar ao `LICENSE` **[R]**: a ferramenta do Flutter já leva o `LICENSE` do pacote para os `NOTICES` do app, mas misturar licenças nele confunde a detecção de licença do pana.
- README: uma linha em "License" citando o `NOTICE`.

**CA:** teste de widget mostra as entradas `galley` em `LicenseRegistry.licenses` depois de criar um controller (texto contém "Pedro J. de Rezende", "Unicode", "WHATWG"); teste de igualdade `NOTICE` × `const`; pana continua com `BSD-3-Clause`.

### 7.4 Estabilidade da API e decisões pendentes

**Política [R]** (vai para o README em uma linha e para o guia `stability` (`doc/en/stability.md` e `doc/pt-BR/stability.md`)):

- 0.x: quebras de API só em versão menor (0.1 → 0.2), sempre listadas no CHANGELOG; correções em patch.
- `@experimental` (`PageOverlay`, `PageGeometry`) pode mudar em qualquer versão.
- `ReaderEvent` e `ReaderState` são `sealed`: subtipos novos podem chegar em versão menor; o app deve ter `case _`.
- `DiagnosticCodes`: códigos novos podem surgir; os existentes não mudam de nome na série 0.1.x.
- **Formato JSON v1** de `EpubInfo`/`EpubMetadata` é estável desde já: versões futuras leem v1.

**Decisões pendentes levantadas** (PENDENCIAS §"Antes da primeira publicação" e atritos das Tasks 18 e 23) e proposta:

| Pendência | Proposta para a 0.1.0 |
|---|---|
| `PageOverlay`/`PageGeometry` experimentais | Manter `@experimental`, documentado |
| `ReaderEvent` `sealed` | Manter; documentar `case _` |
| Unidades das preferências (`paragraphSpacing`/`letterSpacing` em em; `fontSize` fator × px) | Documentar no dartdoc e no guia de temas |
| `GalleyLayout` sem `copyWith` | Acrescentar `copyWith` (aditivo, barato) **[R]** |
| `open` completa antes de o widget medir; falhas só por `ReaderFailed` | Documentar no dartdoc de `open` e no guia de leitura |
| Relógio falso do `testWidgets` trava com worker real; `next()`/`goToSpine()` só completam com quadros | Documentar (`LiveTestWidgetsFlutterBinding`/`runAsync`) no dartdoc do controller e no guia de testes |
| Espaço de coordenadas do `anchorRect` | Documentar no dartdoc (o `Stack` do `GalleyReader`) |
| `controller.highlights` só com a lista inteira | Documentar o padrão |
| `NavPoint` sem identidade de entrada atual; `linksIn`; `toHighlight`; `onTapOutside`; `HighlightTapped` só com ids | Adiar para 0.2+ (aditivos); continuam no PENDENCIAS |
| Forma da API (`sealed`, códigos, `DrmProtectedException.algorithms`, nome `diagnostics`) | Manter como está |
| `xml ^6.5.0` | Manter (migração adiada); explicar a perda no pana |

**CA:** política no README (uma linha + link) e no guia; `GalleyLayout.copyWith` com teste; superfície da API (`tool/api_surface`) atualizada só com o `copyWith`; PENDENCIAS atualizado (itens resolvidos apagados, adiados mantidos).

### 7.5 README e documentação

**Divisão [U]:** o README é a **apresentação do produto**; o "como fazer" mora na **documentação**.

**`README.md` (inglês) e `README.pt-BR.md`** (link recíproco no topo), nesta ordem:

1. Logo e uma frase: leitor EPUB nativo para Flutter, sem WebView.
2. Diferencial em 3–4 linhas: Dart puro, rápido, leve, muitos idiomas e escritas (hifenização embutida, RTL, CJK).
3. Recursos principais em até 8 tópicos de uma linha.
4. Quick start mínimo: `flutter pub add galley` e abrir/mostrar um livro em ~10 linhas.
5. Plataformas: Android, iOS, Linux, macOS, Windows (web não).
6. Status em uma linha: beta 0.x, link para a política de estabilidade.
7. Links: documentação (índice dos guias no site, `https://galley.eduardoalves.online/docs/en/` ou `/docs/pt-BR/`, com o GitHub `blob/main/doc/<língua>/README.md` como alternativa), referência da API no pub.dev, site (galley.eduardoalves.online), exemplo, contribuir, licença e `NOTICE`.

Links absolutos (GitHub ou pub.dev): `docs/` e `benchmark/` não vão no pacote, e links relativos quebram no pub.dev. Alvo: README em inglês com até ~80 linhas de Markdown **[R]**.

**Onde vive a documentação [U]:** no repositório, como **fonte única**, em duas línguas com a mesma estrutura de arquivos; o site galley.eduardoalves.online só publica/espelha essas pastas, e nada existe só no site.

```
doc/
  en/                      fonte [R]
    README.md              índice: um link e uma linha por guia
    getting-started.md
    reading.md
    ...
  pt-BR/                   espelho [R], mesmos nomes de arquivo
    README.md
    getting-started.md
    ...
  snippets/                código compartilhado pelas duas línguas (§ abaixo)
  logo/
```

- **Inglês é a fonte, português o espelho [R]:** uma mudança de guia entra nas duas línguas no mesmo commit; o espelho não ganha seção que a fonte não tenha.
- **Links relativos [R]:** a troca de língua (primeira linha de cada página: `[Português](../pt-BR/<arquivo>.md)` em `en/`, `[English](../en/<arquivo>.md)` em `pt-BR/`, e o mesmo nos índices) e os links entre guias são **relativos** aos `.md`: funcionam no GitHub, e o gerador do site os reescreve para as páginas HTML (`x.md` → `x/` ou `x.html`, `README.md` → índice da pasta).
- **Sem categorias do dartdoc [R]:** os guias não são ligados ao dartdoc (`{@category}`/`dartdoc_options.yaml`): nas páginas de categoria do pub.dev os links relativos quebram. O caminho a partir do pub.dev é o README publicado, que aponta com links **absolutos** para o índice no site (`https://galley.eduardoalves.online/docs/en/` e `/docs/pt-BR/`), com o GitHub (`https://github.com/EduardoSA8006/galley/blob/main/doc/<língua>/README.md`) como alternativa.
- No GitHub, `doc/en/README.md` e `doc/pt-BR/README.md` são lidos direto; o site publica as mesmas árvores (§7.13).

Alternativas descartadas: conteúdo só no site (contraria a fonte única); guias como categorias do dartdoc (links relativos quebram no pub.dev); só dartdoc de símbolos (sem lugar para guias de tarefa); `docs/` (pasta interna em português, fora do pacote).

**Guias (curtos, um por tarefa, mesmos nomes nas duas línguas):** `getting-started` (instalar, abrir, mostrar, fechar), `reading` (paginar, página dupla, rolagem, transições, toques nas bordas, `open` e `ReaderFailed`), `reading-position` (salvar e restaurar `DocumentPosition`), `themes-and-preferences` (tema, fonte do app, unidades, `GalleyLayout`), `selection-highlights-notes`, `search`, `text-to-speech`, `metadata-and-shelf` (`metadata`, `readCover`, `readInfo` em isolate, JSON v1, chave do livro), `diagnostics-and-errors` (`diagnostics`, `GalleyException`, `FormatException` do `fromJson`), `performance` (orçamento por quadro, worker, nota do GTK/Linux, tamanho no APK e hifenização, link para `benchmark/README.md`), `testing` (relógio do `testWidgets`), `stability`.

**Paridade das árvores [R]:** um teste (`test/docs/docs_parity_test.dart`) falha se:

- os conjuntos de arquivos `.md` de `doc/en/` e `doc/pt-BR/` diferirem;
- a estrutura de títulos de um arquivo diferir da do par: mesma quantidade de títulos e mesma sequência de níveis (`#`, `##`, `###`). Os textos são traduzidos e as âncoras são as automáticas do GitHub (slug do título), que diferem entre as línguas: isso é aceito, e não se usa `{#...}` **[R]**;
- a sequência de trechos de código (nomes das regiões, abaixo) diferir;
- faltar o link de troca de língua na primeira linha, ou um link relativo (troca de língua ou entre guias) apontar para arquivo inexistente;
- um índice não listar todos os guias da sua árvore.

**Site × repositório [U]:** o site (§7.13) é gerado de `doc/` e publica um manifesto; o repositório confere que o publicado é igual ao `doc/` da `main`.

1. **Contrato do site:** o site é **gerado** a partir de `doc/` de um commit do repositório, nunca editado à mão, e publica `https://galley.eduardoalves.online/docs/manifest.json`:

   ```json
   {
     "v": 1,
     "commit": "<sha do commit de origem>",
     "pages": {
       "en":    { "getting-started.md": "<sha256>", "...": "..." },
       "pt-BR": { "getting-started.md": "<sha256>", "...": "..." }
     }
   }
   ```

   O hash é o sha256 do **Markdown de origem** (UTF-8, fins de linha LF), não do HTML: o gerador e o verificador calculam o mesmo valor sem depender do template. Páginas = todos os `.md` de `doc/en/` e `doc/pt-BR/`, caminhos relativos à pasta da língua. O formato `v: 1` é contrato estável **[R]**; o gerador escreve o manifesto com a mesma biblioteca do verificador.
2. **Script `tool/docs_check/`** (pacote de ferramenta com o próprio `pubspec`, como `tool/api_surface`, fora do pacote publicado) **[R]**:
   - `dart run docs_check` (local): roda a paridade en × pt-BR e a conferência dos trechos (a mesma lógica dos testes de `test/docs/`, numa biblioteca compartilhada pelo teste e pelo script) e imprime o manifesto esperado;
   - `--write-manifest <arquivo>`: grava o manifesto esperado (usado pelo gerador do site, §7.13);
   - `--remote [url]` (padrão: a URL acima): baixa o manifesto publicado e falha listando páginas **ausentes** no site, **sobrando** no site e com **hash diferente**, e informa se o `commit` publicado não é ancestral da `main` ou está atrás dela. Saída: 0 = igual; 1 = divergente; 2 = site/manifesto indisponível (404, DNS, JSON inválido).
3. **CI:**
   - **Todo PR** (job `docs`, no `ci.yml`): paridade en × pt-BR, trechos iguais às regiões e `flutter analyze` dos `doc/snippets/` (os testes de `test/docs/` já rodam no `flutter test`; o job roda também o modo local do script).
   - **Workflow `docs-site.yml`**, agendado (diário) e manual (`workflow_dispatch`): roda `--remote` contra a `main`. **Liga/desliga** pela variável de repositório `DOCS_SITE_LIVE`: ausente ou `false` (antes do primeiro deploy ou do DNS) → código 2 vira aviso (`::warning::site ainda não publicado`) e código 1 também só avisa, o job passa; `true` → códigos 1 e 2 falham o job (o GitHub notifica a falha do agendado). O mantenedor define `true` assim que `https://galley.eduardoalves.online/docs/manifest.json` responder pelo domínio próprio, o que acontece antes da publicação no pub.dev; para desligar (migração de hospedagem, DNS fora), volta para `false`. Nenhuma mudança de código para ligar ou desligar. Como o deploy acontece a cada push na `main`, uma divergência real indica deploy falho, edição fora do gerador ou cache.

**O que sai do README atual e para onde [R]:**

| Seção atual | Destino |
|---|---|
| Tabela "Estado" dos subprojetos | `docs/ESTADO.md` (português, interno), citado no `CONTRIBUTING` |
| "Uso — O leitor", seleção, notas, busca, TTS, "Só o container", metadados | guias correspondentes em `doc/en/` e `doc/pt-BR/` |
| "Desempenho" (meta de 4 ms, worker) e nota do GTK/Linux | guia `performance` |
| "Benchmarks" (gates, teto do APK, números) | `benchmark/README.md` (já existe), linkado do guia `performance` e do `CONTRIBUTING`; os números do APK saem do README |
| Links para `docs/superpowers/specs` e PENDENCIAS | `CONTRIBUTING.md` |
| "Licença" | fica, com o `NOTICE` |

**Exemplos que compilam, compartilhados [R]:** o código fica em arquivos `.dart` únicos, `doc/snippets/*.dart`, em regiões marcadas (`// #docregion nome` … `// #enddocregion nome`), referenciadas pelas duas línguas e pelos dois READMEs. Cada bloco ```` ```dart ```` de um `.md` é precedido por `<!-- snippet: arquivo#nome -->` e tem de ser igual à região. Um teste (`test/docs/snippets_test.dart`) confere a igualdade; um script `tool/docs/sync_snippets.dart` reescreve os blocos a partir das regiões (o construtor roda, o teste confere). Os trechos não têm comentários de prosa, ou só identificadores autoexplicativos, porque o mesmo código serve às duas línguas; a explicação fica no texto da página. Os `.dart` de `doc/snippets/` são analisados pelo `flutter analyze` da raiz (`doc/` não está no `exclude` do `analysis_options.yaml`; se o analisador não os alcançar, um `test/docs/snippets_compile_test.dart` os importa).

**Exemplo no pub.dev:** a aba "Example" mostra `example/README.md` (português hoje). Traduzir para inglês e enxugar **[R]**; o construtor confere no pana qual arquivo a aba escolhe.

**CA:**

- README em inglês ≤ ~80 linhas, sem números de desempenho, sem tabela de subprojetos, sem links relativos; `README.pt-BR.md` equivalente com link recíproco; `README.md` aponta para `https://galley.eduardoalves.online/docs/en/` e `README.pt-BR.md` para `/docs/pt-BR/`, ambos com a alternativa do GitHub (`blob/main/doc/<língua>/README.md`).
- 12 guias + índice em `doc/en/` e o espelho completo em `doc/pt-BR/`, com link relativo de troca de língua em todas as páginas; nenhum `{@category}` nem `{#...}`.
- Links relativos funcionando no GitHub e reescritos no site gerado (teste do gerador, §7.13).
- `docs_parity_test` e `snippets_test` verdes em todo PR; `doc/snippets/` sem avisos no `flutter analyze`; teste negativo de cada um (arquivo a mais numa árvore, título a menos ou de nível trocado, link relativo quebrado, trecho alterado) prova que falham.
- `tool/docs_check` com testes próprios: manifesto esperado determinístico (mesma entrada → mesmo JSON); `--remote` contra um servidor local de teste cobre igual, ausente, sobrando, hash diferente e indisponível, com os códigos 0/1/2.
- Job `docs` no `ci.yml` verde no PR; `docs-site.yml` roda manualmente na branch e termina verde com aviso enquanto `DOCS_SITE_LIVE` não for `true`; o liga/desliga está no `CONTRIBUTING.md`.
- Links do README conferidos (sem 404 depois que o site estiver no ar; antes, só os do GitHub e do pub.dev).

### 7.6 Dartdocs da API pública

**Estado:** `lib/galley.dart` exporta de 42 arquivos, com ~1.935 linhas `///` (limite superior: inclui membros privados), praticamente todas em português. Com o padrão `SP\d|Task \d|spec|ruling|PENDENCIAS|§\d|7a/7b|D\d|fix round|readlivra|subprojeto|.superpowers|docs/`, há **69 linhas em 31 dos 42 arquivos** exportados (307 em todo o `lib/`; a contagem de ~278 era anterior ao #12). Os piores: `reader/presentation/page/galley_page.dart` (14), `galley_controller.dart`, `galley_reader.dart` e `epub_title.dart` (4 cada).

**Fazer:**

- Traduzir para inglês o dartdoc de todo símbolo público alcançável por `package:galley/galley.dart` (classes, membros públicos, enums e valores, construtores, typedefs) e o comentário de biblioteca de `lib/galley.dart`. Estilo: uma frase de resumo, depois só o essencial (unidades, erros lançados, `null`, custo, thread). Sem histórico nem referências internas.
- Comentários de membros privados, `//` e arquivos não exportados continuam em português **[U]**; referências internas neles podem ficar.
- Sem `{@category}`: os guias ficam fora do dartdoc (§7.5); o comentário de biblioteca de `lib/galley.dart` aponta para o índice dos guias no site (link absoluto).
- **Guarda [R]:** um teste em `tool/api_surface/test/` (já usa o `analyzer` e enumera a superfície pública) que, para cada elemento público, falha se o `documentationComment` casar o padrão de referências internas acima ou contiver marcas de português fora de uma lista de permissão (palavras como " não ", " é ", "ção", "ões"; exemplos de busca com "ação" entram na lista). Roda no job 3.47.5 do CI, onde o `api_surface` já roda.
- **Guarda "só comentários":** antes do commit de cada fatia, o construtor compara o código sem comentários (`dart format` + remoção de comentários por script descartável na pasta de rascunho) entre base e fatia; diferença ≠ vazio bloqueia.

**CA:** guarda verde; padrão de referências internas = 0 nos dartdocs públicos; `flutter analyze --fatal-infos` limpo (`public_member_api_docs` continua ligado); `dart doc` sem avisos novos; pana com pontuação cheia em documentação.

### 7.7 `example/`

**Estado:** o leitor não trata `ReaderOpening` nem `ReaderFailed` (EPUB inválido deixa a tela vazia); `Image.memory` da capa sem `errorBuilder`; AGP `9.1.0` em `example/android/settings.gradle.kts` e em `benchmark/size/{with,without}_galley/android/settings.gradle.kts` (Gradle 9.3.1), que falha no Flutter 3.50.1.

**Fazer:**

- No leitor, `ReaderOpening` mostra indicador de progresso; `ReaderFailed` mostra uma mensagem simples (tipo da `GalleyException` e texto) e "Voltar".
- `errorBuilder` na capa (ícone de livro).
- AGP ≥ 9.1.1 nos três apps, com Gradle compatível; build Android do exemplo no 3.47.5 e no 3.50.1.
- Teste de widget do exemplo com EPUB inválido (bytes não zip) → mensagem de erro visível.
- O teste do botão Ler desabilitado com DRM (pendência) entra se couber na mesma fatia.

**CA:** testes do exemplo verdes nos dois Flutter; `flutter build apk --debug` do exemplo nos dois; gate de tamanho do `benchmark/size` rodado depois da troca de AGP, com a variação registrada no PR.

### 7.8 CI

**Estado:** `ci.yml` já tem a matriz `3.47.5` + `stable` (a mais recente do canal, hoje 3.50.1) para análise e testes; integração fixa em 3.47.5; nenhum job de pana nem de `dry-run`.

**Fazer:**

- Job `publish-check` (ubuntu, estável): `flutter pub publish --dry-run` e `dart pub global activate pana` + `pana --exit-code-threshold <perda aceita>` (a perda aceita é a do `xml`, ver §11), com o relatório no resumo do job.
- Job `docs` em todo PR (paridade en × pt-BR, trechos, `tool/docs_check` local) e workflow `docs-site.yml` agendado e manual, tolerante até `DOCS_SITE_LIVE=true` (§7.5); geração do site nos PRs e deploy no GitHub Pages pelo `site.yml` (§7.13).
- Fixar a versão do pana no workflow (evita CI vermelho por pana novo).
- Integração: manter 3.47.5 **[R]**; o estável já cobre análise e testes.

**CA:** jobs novos verdes no PR; o limiar do pana explicado em comentário no workflow e no PR.

### 7.9 Comunidade

**Fazer** (inglês, curtos):

- `CONTRIBUTING.md`: preparar o ambiente; `flutter test --exclude-tags heavy,golden`; `--tags heavy` e `--tags golden` (só Linux, 3.47.5); `tool/api_surface`; benchmarks e gates (link para `benchmark/README.md`, rótulo `perf-regression-accepted`); commits no padrão Conventional Commits, mensagens em português aceitas e usadas pelo mantenedor **[R]**, issues e PRs em inglês ou português; links para `docs/` (specs, PENDENCIAS, `ESTADO.md`).
- `CODE_OF_CONDUCT.md`: Contributor Covenant 2.1, com o contato do mantenedor (fornecido por ele; até lá, link para o GitHub do mantenedor).
- `.github/ISSUE_TEMPLATE/bug_report.yml` (formulário): versão do Galley e do Flutter, plataforma, passos, comportamento esperado, saída de `book.diagnostics`, EPUB anexo ou link (só se o autor puder compartilhar o arquivo) e alternativa (EPUB mínimo que reproduz); `feature_request.yml`; `config.yml` com issues em branco desligadas **[R]**.
- `.github/PULL_REQUEST_TEMPLATE.md`: o que muda, testes rodados, gates de benchmark, CHANGELOG atualizado se a API pública mudou.

**CA:** os arquivos existem e os formulários YAML são válidos (`actionlint` ou validação do GitHub no PR).

### 7.10 Testes de navegação

**Estado:** `goToSpine` e `goToTocEntry` têm testes no `galley_controller_test.dart`, mas não no `test/api/public_usage_test.dart` (o teste que usa só a API pública).

**Fazer:** acrescentar ao `public_usage_test` o uso de `goToSpine` (índice válido e inválido → `InvalidPositionException` ou o comportamento documentado) e `goToTocEntry` (entrada com e sem fragmento), só com `package:galley/galley.dart`.

**CA:** testes novos verdes nos dois Flutter.

### 7.11 `.pubignore` e tamanho

**Estado:** o `.pubignore` já repete o `.gitignore` e tira `docs/`, `benchmark/`, `corpus/`, `tool/`, `.superpowers/`, `test/fixtures/fonts/` e o fuzz da revisão. `dry-run` atual: **2 MB compactado, 0 avisos**. Arquivos ocultos (`.github/`, `.worktrees/`) já ficam de fora. Mas o pacote leva `test/` inteiro, que referencia o que foi tirado (`test/fixtures/fonts/`, `tool/` em `test/tool/generate_fold_table_test.dart`): os testes publicados não rodam.

**Fazer:** tirar `/test/` do pacote **[R]** (não é exigido pelo pub.dev e hoje vai quebrado); manter `doc/` (logo usado pelo README, `doc/en/`, `doc/pt-BR/` e `doc/snippets/`; os guias servem a quem lê o pacote baixado); acrescentar `/.worktrees/` ao `.gitignore` e ao `.pubignore` por segurança.

**CA:** `dry-run` com 0 avisos; listagem sem `test/`, `docs/`, `benchmark/`, `corpus/`, `tool/`; tamanho registrado no PR.

### 7.12 Outros bloqueios encontrados

- **Links relativos** do README para pastas fora do pacote (`docs/`, `benchmark/`): resolvido pela §7.5.
- **Comentário de biblioteca** de `lib/galley.dart` em português: vai para inglês (§7.6), é a primeira coisa da página da API.
- **`pana` "dependências atualizadas":** `xml ^6.5.0` não aceita a 7.2.0; perda esperada de pontos (§11).
- **Downgrade:** o pana analisa com as versões mínimas (`meta ^1.15.0`, `xml ^6.5.0`); o construtor roda `flutter pub downgrade && flutter analyze` e sobe o mínimo se falhar.
- **`analysis_options.yaml`** publicado inclui `flutter_lints` (dev dependency): inofensivo; manter.
- **Versão mínima do Flutter:** pendência "atualizar o Flutter local e conferir a versão mínima": a CI confirma `>=3.47.0`; manter.

**CA:** cada ponto resolvido ou explicado no PR.

### 7.13 Site (galley.eduardoalves.online)

**Decisão [U]:** o site sobe **antes** da publicação no pub.dev; hospedado no **GitHub Pages** publicado pelo próprio repositório, a cada push na `main`; domínio próprio por `CNAME` `galley` → GitHub (o mantenedor cria o DNS; o repositório leva a configuração). Este PR traz a infraestrutura; a landing de verdade é outro trabalho.

**Gerador [R]:** um script Dart em `tool/site/` (pacote de ferramenta com o próprio `pubspec`, fora do pacote publicado), dependências só `package:markdown` e `package:crypto` (esta compartilhada com `tool/docs_check`, ou o gerador importa a biblioteca dele). Sem Jekyll, Node ou geradores de terceiros.

- Entrada: `doc/en/`, `doc/pt-BR/`, `doc/logo/`, `tool/site/template.html` (HTML mínimo: `<html lang>`, título, troca de língua, navegação para o índice, CSS curto embutido, `prefers-color-scheme`) e `tool/site/landing/index.html`.
- Saída (`build/site/`): `/docs/en/<guia>/index.html`, `/docs/pt-BR/<guia>/index.html`, índices em `/docs/en/` e `/docs/pt-BR/`, `/docs/manifest.json` (§7.5), `/index.html` (landing provisória), `/CNAME` com `galley.eduardoalves.online`, logo e `404.html`.
- Reescreve links relativos `.md` → URL da página; link para fora de `doc/` (ex.: `benchmark/README.md`) → URL absoluta do GitHub em `blob/<commit>`; âncoras mantidas (o slug do gerador segue o do GitHub para os títulos, conferido em teste).
- Trechos de código saem do Markdown já sincronizado com `doc/snippets/`; realce de sintaxe fica de fora **[R]**.
- Saída determinística: mesmo commit → mesmos bytes (sem data de geração; o `commit` vem do argumento `--commit`).

**Landing provisória [R]:** `/index.html` com o nome, o diferencial em uma linha, e links para a documentação (en e pt-BR), o pub.dev e o GitHub; mesmo template, sem números, sem script. Substituída por inteiro pelo trabalho da landing, que mantém `/docs/` intocado.

**Workflow `site.yml` [R]:** em push na `main` (e `workflow_dispatch`): `dart run tool/site --commit $GITHUB_SHA --out build/site`, `actions/upload-pages-artifact` e `actions/deploy-pages` (permissões `pages: write`, `id-token: write`, ambiente `github-pages`, `concurrency` de grupo `pages`). Nos PRs, o job `docs` do `ci.yml` só gera o site (sem publicar), para pegar quebra do gerador antes do merge.

**CA:** testes do gerador (`tool/site/test/`): reescrita de links, âncoras iguais às do GitHub nos títulos dos guias, manifesto igual ao de `docs_check --write-manifest`, saída determinística, `CNAME` presente; geração verde no PR; `site.yml` válido (`actionlint`); depois do merge e do DNS, `https://galley.eduardoalves.online/` e `/docs/en/` respondem e `docs_check --remote` dá 0.

## 8. Critérios de aceite do PR

1. `flutter pub publish --dry-run`: 0 avisos.
2. pana: pontuação máxima menos as perdas explicadas (esperado: só a do `xml`).
3. CI verde nas entradas 3.47.5 e estável, incluindo `api_surface`, goldens, integração e `publish-check`.
4. Todos os CA da §7.
5. Commits por item, Conventional Commits; nenhum commit mistura tradução de dartdoc com mudança de código.
6. PENDENCIAS atualizado: §"Antes da primeira publicação" fica só com o que é do mantenedor ou foi adiado.

## 9. Fica para o construtor

Tudo da §7, os testes e guardas, as medições (`dry-run`, pana, tamanho do APK depois do AGP), a revisão por subagente de cada onda e a revisão final da branch, e a rebase sobre a `main` quando o #12 entrar.

## 10. Fica com o mantenedor

- **Domínio e publisher:** DNS de `galley.eduardoalves.online`, verificação no Google Search Console e criação do *verified publisher* no pub.dev.
- **Site:** criar o registro DNS `CNAME galley` → `<usuário>.github.io`; em Settings → Pages, fonte "GitHub Actions" e domínio `galley.eduardoalves.online` com HTTPS obrigatório; conferir o primeiro deploy do `site.yml`; definir `DOCS_SITE_LIVE=true` quando o manifesto responder pelo domínio.
- **Site no ar antes de publicar** **[U]**: o pana confere o `homepage`; só então `flutter pub publish`.
- **Contato do código de conduta** (e-mail ou formulário).
- **Captura de tela** do exemplo, se quiser `screenshots`.
- **Publicar:** merge do #12 e deste PR; `flutter pub publish` pela conta pessoal; transferir o pacote para o publisher (aba Admin); tag `v0.1.0` e release no GitHub.
- **Repositório no GitHub:** descrição, topics e social preview (`doc/logo/galley-social-preview.png`).

## 11. Riscos

- **pana e `xml`:** a regra de dependências atualizadas tira pontos enquanto o `xml` ficar na 6.x. Mitigação: explicar no PR e no limiar do CI; migrar quando o Dart 3.14.1 chegar ao estável.
- **`homepage` fora do ar** na análise do pub.dev (DNS ou certificado do Pages atrasado): mitigado pela ordem da §10 (site antes de publicar).
- **AGP 9.1.1 no Flutter 3.47.5:** pode não ser aceito pela versão mínima; se falhar, o exemplo usa a maior versão aceita pelas duas e o motivo vai para o PR. A troca pode mexer no gate de tamanho (medir e registrar).
- **Tradução muda comportamento ou quebra `[referências]`:** guarda "só comentários" e `dart doc` sem avisos.
- **Diff grande:** commits por fatia e por item; revisor por onda.
- **Falso positivo da heurística de português** no teste-guarda: lista de permissão explícita e revisável.
- **Slug do gerador × slug do GitHub:** se divergirem, links com âncora quebram só no site; teste do gerador sobre os títulos reais dos guias.
- **GitHub Pages com domínio próprio:** o certificado HTTPS pode levar horas depois do DNS; o `DOCS_SITE_LIVE` só vira `true` depois disso.
- **Site divergente sem ninguém ver:** enquanto `DOCS_SITE_LIVE` não for ligada, divergência só avisa; o `CONTRIBUTING` e a §10 dizem quando ligar.
- **Custo do espelho pt-BR:** toda mudança de guia vira trabalho dobrado; o teste de paridade impede esquecer, a tradução é do mesmo commit.
- **Registro de licenças** não aparece em apps que não criam `GalleyController` (uso só do container): o `NOTICE` no pacote cobre a exigência; documentar no guia `diagnostics-and-errors` ou no README que `showLicensePage` mostra os avisos quando o leitor é usado.

## 12. Decisões [R] para revisão

1. Branch empilhada sobre `feat/metadados`, rebaseada na `main` depois do #12.
2. 0.x: quebras em versão menor, no CHANGELOG; JSON v1 estável desde já; `sealed` com `case _`; códigos de diagnóstico estáveis na 0.1.x.
3. pana: meta máxima; perdas explicadas no PR e no limiar do CI.
4. `homepage` = `https://galley.eduardoalves.online`; sem `documentation`; sem `screenshots` sem captura do mantenedor; `platforms` explícito.
5. Entrada 0.0.1 removida do CHANGELOG.
6. `NOTICE` + `LicenseRegistry` na primeira construção do `GalleyController`; `LICENSE` intacto.
7. Documentação no repositório como fonte única [U], em `doc/en/` (fonte) e `doc/pt-BR/` (espelho), trechos em `doc/snippets/*.dart`; links entre guias e de troca de língua relativos; sem categorias do dartdoc; README com links absolutos para `/docs/en/` e `/docs/pt-BR/` no site, GitHub como alternativa; paridade por níveis e quantidade de títulos, com âncoras automáticas do GitHub.
8. Seções do README atual redistribuídas conforme a tabela da §7.5; tabela de subprojetos em `docs/ESTADO.md`.
9. Trechos de código de README e guias verificados por regiões compiladas e teste de igualdade.
10. README do exemplo traduzido para inglês.
11. Teste-guarda de dartdoc no `tool/api_surface`, com heurística de português e lista de permissão.
12. `GalleyLayout.copyWith` entra; APIs aditivas dos atritos ficam para 0.2+.
13. `test/` fora do pacote publicado; `/.worktrees/` no `.gitignore` e no `.pubignore`.
14. Commits em Conventional Commits com mensagens em português; issues em branco desligadas.
15. Integração continua só no 3.47.5; ondas como na §6.
16. Manifesto do site `v: 1` com sha256 do Markdown de origem (LF), em `/docs/manifest.json`; `tool/docs_check` com códigos 0/1/2; `docs-site.yml` diário e manual, liga/desliga por `DOCS_SITE_LIVE`.
17. Gerador próprio em Dart (`tool/site/`, `package:markdown` + template HTML mínimo), sem realce de sintaxe; landing provisória na raiz; deploy pelo `site.yml` no GitHub Pages a cada push na `main`.
