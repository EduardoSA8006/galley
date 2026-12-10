# Gerador do site do Galley

Gera o site estático (landing em `/` e `/pt-BR/`, guias em `/docs/`) a partir
do repositório. Dart puro, sem dependência de Flutter.

## Gerar

```sh
cd tool/site
dart run site --commit <sha> --out <pasta> [--repo <raiz>]
```

`--out` é apagada antes se estiver vazia ou se for um site gerado antes. Saída:
0 = ok, 1 = erro na geração (dado de entrada inválido, com o caminho do
arquivo na mensagem), 64 = uso errado.

## Arquivos da landing

Ficam em `tool/site/landing/`:

- `page.html`: molde único das duas línguas.
- `not-found.html`: página 404.
- `strings.json`: textos por língua, `{"en": {...}, "pt-BR": {...}}`. Chaves
  `^[a-z0-9_]+$`; o valor entra escapado, exceto chave terminada em `_html`.
- `partials/*.html`: trechos reutilizados (afirmações, vídeo, avisos de
  "em andamento").
- `assets/`: copiado para `/landing-assets/`. Só isso vai para a saída;
  `PRODUCT.md`, `DESIGN.md` e `.impeccable/` nunca são publicados.
- `results.json`: resultados medidos (abaixo). Opcional.

A landing não faz requisição a terceiros: sem fonte web, CDN, badge ou
analytics.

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
`docs` do `ci.yml`, para um hash errado quebrar já no PR. (Subcomando
implementado na Task 5 do plano da landing.)

## Imagens da vitrine

As capturas de tela (WebP) em `landing-assets/showcase/` são geradas por
`tool/showcase` a partir do próprio leitor; ver o README daquela pasta. As
fontes usadas na captura não são commitadas.

## Testes

```sh
cd tool/site
dart analyze --fatal-infos
dart test
```
