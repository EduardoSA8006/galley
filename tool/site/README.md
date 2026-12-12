# Gerador do site do Galley

Gera o site estático (landing em `/` e `/pt-BR/`, guias em `/docs/`) a partir
do repositório. Dart puro, sem dependência de Flutter.

## Gerar

Pré-requisito: Node (o CI usa 26.13.1) com as dependências do realce
instaladas uma vez, a partir da raiz do repositório:

```sh
npm ci --ignore-scripts --prefix tool/site/highlight
```

```sh
cd tool/site
dart run site --commit <sha> --out <pasta> [--repo <raiz>]
```

O código dos guias e da landing é colorido na geração pelo Shiki
(`highlight/highlight.mjs`, uma chamada de Node por build; temas e contraste
no cabeçalho do script). Sem Node, sem o `npm ci`, com linguagem sem gramática
no Shiki ou se o Node passar de 60 s, a geração falha (saída 1) com a
mensagem; bloco sem linguagem ou `text` sai sem cor. Os testes do gerador
rodam sem Node, exceto os de integração do `highlight_test.dart`, que pulam
sem Node localmente e falham no CI (`CI` definida).

`--out` é apagada antes se estiver vazia ou se for um site gerado antes. Saída:
0 = ok, 1 = erro na geração (dado de entrada inválido, com o caminho do
arquivo na mensagem), 64 = uso errado.

## Arquivos da landing

Ficam em `tool/site/landing/`:

- `page.html`: molde único das duas línguas.
- `not-found.html`: página 404.
- `strings.json`: textos por língua, `{"en": {...}, "pt-BR": {...}}`. Chaves
  `^[a-z0-9_]+$`; o valor entra escapado, exceto chave terminada em `_html`.
- `partials/*.html`: trechos reutilizados (`benchmarks`, `claim`, `video` e
  seus avisos de "em andamento" `benchmarks-pending`, `video-pending`) e o
  cabeçalho e o rodapé do site (`site-header.html`, `site-footer.html`),
  comuns à landing e às docs.
- `results.json`: resultados medidos (abaixo). Opcional.
- `landing-assets/`: copiado para `/landing-assets/`: `site.css` (fontes,
  cores, cabeçalho, rodapé e botão de copiar, comuns à landing e às docs),
  `landing.css`, `docs.css`, `copy.js`, fontes e capturas. Só isso vai para a
  saída; `PRODUCT.md`, `DESIGN.md` e `.impeccable/` nunca são publicados.

As docs usam `tool/site/template.html`: o mesmo cabeçalho e rodapé da landing
(a troca de língua leva ao mesmo guia na outra língua), `site.css` +
`docs.css` e `copy.js`, que acrescenta o botão de copiar aos blocos de código.
O `<main>` é o Markdown renderizado, sem nada do molde.

A landing não faz requisição a terceiros: sem fonte web de terceiros (Galley
Sans e Galley Mono vêm do próprio site), CDN, badge ou analytics.

## `results.json` (formato v1)

Nenhum número de desempenho é escrito à mão na página: o que ela afirma vem
deste arquivo, gerado de uma campanha de medição real.

```json
{
  "v": 1,
  "campaign": "<identificador da campanha>",
  "measuredOn": "<máquina ou ambiente da medição>",
  "date": "AAAA-MM-DD",
  "methodologyUrl": "https://example.com/metodologia",
  "claims": [
    { "id": "<slug>", "en": "<texto em inglês>", "pt": "<texto em português>" }
  ],
  "video": {
    "mp4": { "url": "https://example.com/video.mp4", "sha256": "<64 hex>" },
    "webm": { "url": "https://example.com/video.webm", "sha256": "<64 hex>" },
    "poster": { "url": "https://example.com/poster.jpg", "sha256": "<64 hex>" },
    "caption": { "en": "<legenda>", "pt": "<legenda>" }
  }
}
```

Regras (qualquer violação é erro de build, `tool/site/landing/results.json:
<campo>: <motivo>`):

- Sem chave desconhecida, na raiz ou em qualquer objeto (pega `methodologyURL`).
- `v` é o inteiro `1`.
- `campaign` e `measuredOn` são textos não vazios.
- `date` é `AAAA-MM-DD` e uma data real (`2026-02-30` é erro); aparece assim
  mesmo na página.
- `methodologyUrl` e toda `url` usam `https`, têm host e não têm usuário.
- `sha256` tem 64 hexadecimais minúsculos.
- `claims` é uma lista não vazia; `id` casa `^[a-z0-9-]+$` e não se repete;
  `en` e `pt` não ficam vazios (depois de `trim`).
- `video` é opcional; se presente, exige `mp4`, `webm`, `poster` e
  `caption {en, pt}`. O poster termina em `.jpg`, `.jpeg`, `.png` ou `.webp`.
- BOM no início e fim de linha CRLF são aceitos.

### Sem `results.json` (modo "em andamento")

Sem o arquivo, a landing sai sem números nem vídeo e mostra o aviso de que a
medição está em andamento. Sem `video`, a seção de vídeo não traz player.

A conversão do `claims.json` do comparativo para este formato fica para
quando o comparativo for mergeado; até lá o `results.json` é escrito (ou
gerado por script próprio) a partir dos resultados dele.

## Mídia do vídeo

```sh
dart run site media --out <pasta-do-site>
```

Baixa `mp4`, `webm` e `poster` do `results.json`, confere o `sha256` e grava
em caminhos fixos no site: `/media/side-by-side.mp4`,
`/media/side-by-side.webm` e `/media/poster.<ext>` (`ext` tirada da URL do
poster). Sha divergente é erro. Roda no `site.yml` antes do upload e no job
`docs` do `ci.yml`, para um hash errado quebrar já no PR. `--repo <raiz>`
indica a raiz do repositório (padrão: `../..`). A pasta de saída precisa já
ter sido gerada e conter o `CNAME` (a mesma trava do gerador); a mídia vai
para `<pasta>/media/`. Saída: 0 = baixado ou nada a baixar, 1 = erro,
64 = uso errado.

## Imagens da vitrine

As capturas de tela (WebP) em `landing-assets/showcase/` são geradas por
`tool/showcase` (`./export.sh`, que precisa de Flutter e `cwebp`) a partir do
próprio leitor. As fontes usadas na captura não são commitadas. Os defeitos do
motor que a vitrine contorna estão em `docs/PENDENCIAS.md`.

## Testes

```sh
cd tool/site
dart analyze --fatal-infos
dart test
```
