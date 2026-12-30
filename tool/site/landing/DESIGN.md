---
name: Galley
description: Native EPUB reader for Flutter. Landing built from the logo; docs quiet and plain.
colors:
  action-blue: "#0175c2"
  action-blue-deep: "#02569b"
  prompt-cyan: "#13b9fd"
  field-sky: "#13b9fd"
  field-night: "#02569b"
  logo-ribbon: "#e53935"
  ribbon-red: "#c62828"
  paper: "#ffffff"
  pale-blue-field: "#f3f8fc"
  hairline: "#dce7f0"
  navy-ink: "#0f1b2a"
  slate-ink: "#4a5b6e"
  command-key: "#24364b"
  code-scroll: "#5b7894"
  selection: "#cdeefe"
  night-ground: "#0a1420"
  night-field: "#0f1d2c"
  night-hairline: "#1d3044"
  night-ink: "#e8f0f7"
  night-slate: "#a3b5c7"
  night-link: "#6cd0fd"
  night-command: "#12243a"
  night-command-line: "#24405e"
  night-command-key: "#23405f"
  night-selection: "#0e4a73"
  night-page-dark-line: "#4d7196"
typography:
  display:
    fontFamily: "Archivo Display, Galley Sans, system-ui, sans-serif"
    fontSize: "clamp(2.5rem, 1.1rem + 3.3vw, 4.25rem)"
    fontWeight: 800
    lineHeight: 1
    letterSpacing: "-0.03em"
  headline:
    fontFamily: "Archivo Display, Galley Sans, system-ui, sans-serif"
    fontSize: "clamp(2.125rem, 1.2rem + 2.8vw, 3.5rem)"
    fontWeight: 800
    lineHeight: 1.05
    letterSpacing: "-0.02em"
  lead:
    fontFamily: "Galley Sans, system-ui, sans-serif"
    fontSize: "1.1875rem"
    fontWeight: 500
    lineHeight: 1.5
  title:
    fontFamily: "Galley Sans, system-ui, sans-serif"
    fontSize: "1.0625rem"
    fontWeight: 600
    lineHeight: 1.4
  body:
    fontFamily: "Galley Sans, system-ui, sans-serif"
    fontSize: "17px"
    fontWeight: 400
    lineHeight: 1.6
  label:
    fontFamily: "Galley Sans, system-ui, sans-serif"
    fontSize: "0.875rem"
    fontWeight: 600
    lineHeight: 1
  mono-command:
    fontFamily: "Galley Mono, ui-monospace, SFMono-Regular, Menlo, Consolas, monospace"
    fontSize: "1.0625rem"
    fontWeight: 500
    lineHeight: 1
  mono-code:
    fontFamily: "Galley Mono, ui-monospace, SFMono-Regular, Menlo, Consolas, monospace"
    fontSize: "0.875rem"
    fontWeight: 500
    lineHeight: 1.7
rounded:
  inline-code: "5px"
  key: "7px"
  control: "10px"
  panel: "12px"
  pill: "999px"
spacing:
  gutter: "2rem"
  gutter-phone: "1.25rem"
  wrap: "75rem"
  section: "7.5rem"
  section-phone: "4.5rem"
  control-height: "3.5rem"
components:
  command-bar:
    backgroundColor: "{colors.navy-ink}"
    textColor: "{colors.paper}"
    typography: "{typography.mono-command}"
    rounded: "{rounded.panel}"
    height: "3.5rem"
    padding: "0.375rem 0.375rem 0.375rem 1.25rem"
  copy-key:
    backgroundColor: "{colors.command-key}"
    textColor: "{colors.paper}"
    rounded: "{rounded.key}"
    size: "2.75rem"
    padding: "0"
  copy-key-hover:
    backgroundColor: "{colors.ribbon-red}"
    textColor: "{colors.paper}"
  button-primary:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.navy-ink}"
    rounded: "{rounded.panel}"
    height: "3.5rem"
    padding: "0 1.5rem"
  button-primary-hover:
    backgroundColor: "{colors.navy-ink}"
    textColor: "{colors.paper}"
  version-pill:
    backgroundColor: "{colors.pale-blue-field}"
    textColor: "{colors.action-blue-deep}"
    rounded: "{rounded.pill}"
    padding: "0.25rem 0.45rem"
  icon-button:
    textColor: "{colors.slate-ink}"
    rounded: "{rounded.key}"
    size: "2rem"
    padding: "0.375rem"
  code-frame-bar:
    backgroundColor: "{colors.hairline}"
    height: "2.875rem"
  code-frame-tab:
    backgroundColor: "{colors.pale-blue-field}"
    textColor: "{colors.navy-ink}"
    typography: "{typography.mono-code}"
    rounded: "{rounded.key}"
    padding: "0.5rem 0.875rem"
  code-frame:
    backgroundColor: "{colors.pale-blue-field}"
    textColor: "{colors.navy-ink}"
    typography: "{typography.mono-code}"
    rounded: "{rounded.panel}"
    padding: "1.25rem 1.5rem"
---

# Design System: Galley

> Redesign of 2026-12-29. The landing and the 404 changed; the docs keep the earlier look and share
> only the header, the footer, the text fonts and the code frame. `.impeccable/design.json` was not
> regenerated and still describes the version of 2026-12-10.

## Overview

**Creative North Star: "The logo, made of real pages"**

The logo is three plates on a 2:1 slope, stepping up to the right, with a red ribbon. The hero draws
that same stack at full width with real captures of Galley's engine. Around it: one full field of the
logo's sky blue, very large wide headings, and sections that change ground as the page goes.

The landing has these grounds, in order: sky field (hero), paper (file to canvas,
scripts, features, benchmarks), pale blue (quick start), paper (platforms), sky field (end). In dark the
field is `field-night` and the papers are the night grounds. Light is the default; dark is the
visitor's choice, saved as `galley-theme`, never following the system.

Between two grounds of nearly the same tone (quick start in both themes, scripts in dark) the colour
fades inside the section's padding. Between clearly different grounds the cut stays hard.

## Files

- `landing-assets/site.css`: base shared with the docs (text fonts, tokens, header, footer, code frame,
  Copy key, tooltips, the lettering in the header).
- `landing-assets/landing.css`: everything that is only on the landing and the 404, under `.landing`.
  It redefines tokens (`--ink`, `--link`, `--accent`) inside the header, the hero, the end and the 404
  so links, focus and tooltips follow the colour field.

## Typography

- **Archivo Display** (Archivo, width 118, weight 800, Latin subset, `fonts/OFL-Archivo.txt`): headings
  and the platforms line. One weight only. Never for running text.
- **Galley Sans** (IBM Plex Sans, 400-700): everything else, feature titles included.
- **Galley Mono** (IBM Plex Mono 500): the command, code and the version number, nothing else.
- Two heading sizes besides the hero: 3.5rem max where the title opens a section with the text beside
  it, 2.5rem max where the title sits in the 23rem left column.

## Layout

A 75rem grid (`--side`). Two patterns: title left and text right above full-width content (file to
canvas, scripts, end), or title in a 23rem column with the content beside it (features, benchmarks
notice, quick start, platforms). 7.5rem of padding above and below each section, 4.5rem on phones.
Breakpoints: 64rem (the stack goes under the text, columns stack), 47.5rem and 23rem.

## Components

### Page stack (signature)
The row is skewed up 1:2 and each page down 1:2, like the plates. `--w` is the page width and `--step`
is 75% of it; the first page is in front. The list is in the HTML twice (second one `aria-hidden`) and
the track moves one whole list in 80s, in CSS only. Each list is exactly six steps wide, otherwise a
gap opens between the two. The stack must cover the window (`5 x --step + --w >= 100vw`) and must never
cover the version line: its top moves down on narrower screens. The ribbon sits in the margin of the
page with highlights and covers no text. The pause control (CSS checkbox) stays in the corner; the row
also pauses under a fine pointer and does not move under `prefers-reduced-motion`.

### File to canvas
Five steps in one strip, from the palest blue to the logo's navy, same colours in both themes.

### Scripts gallery
The six captures, whole and front-facing. In light, a hairline and the page shadow separate the white
sheets from the white ground; in dark they need neither. Never cropped: the last line of a page is part of
the evidence.

### Lettering
The logo's "Galley" drawing, inline SVG. In the header it is one colour and the text "Galley" stays for
screen readers. At the end of the page it is full width in the logo's colours: the letters stand on the
edge of the field and the ribbon of the "y" hangs over the footer. In the footer it is small, in the
logo's colours, beside the symbol.

### Theme change
The logo crosses the screen. Five parallel fronts on the plates' slope leave the corner of the theme
button and reach the opposite one: ahead of the first is the old theme, behind the last the new one,
and between them pass the three blue plates and the ribbon. The sun or moon turns in. About a second,
same on the landing, the docs and the 404. It is a View Transition drawn in `site.css`; `copy.js` only
starts it. Without the API, or under `prefers-reduced-motion`, the theme changes at once.

### Buttons and command bar
12px radius, 3.5rem tall. White button on the field, turning navy on hover; an outlined one for the
secondary link. The navy command bar keeps its Copy key, whose hover is ribbon red.

### Benchmarks
Without `results.json`, a notice between two hairlines. With it, measured claims as text on pale blue
blocks, the note with device, date and methodology, and the video.

### Code frame, header controls, footer
As in the docs (`site.css`). The logo sits on a white tile in the landing header, because its front
plate has the colour of the field.

### Docs
Unchanged by the redesign: one 46rem reading column on paper, Galley Sans headings (h1 2.375rem, 1.875rem
on phones; h2 1.625rem). Code blocks sit on the pale blue field in light and on the navy command surface
in dark. Token colours are Shiki's GitHub Light Default and GitHub Dark Default (three light tokens
darkened), each at least 4.5:1 on its ground.

## Do

- Let real pages rendered by Galley be the imagery (800x1280 WebP, 400w variants, declared sizes).
- Keep AA contrast: navy ink on the sky field, white on `field-night`; white text only from `#0175c2`
  down in the blues.
- Keep every page working without JavaScript, and every loop with a visible pause.
- Keep light as the default and dark as an explicit choice saved in the browser.

## Don't

- State or imply performance (fast, lightweight, N times faster), numbers, charts or comparisons until
  the benchmark results exist.
- Use mockups, device frames, illustrations, stock or generated imagery.
- Add any script beyond `copy.js` and the theme snippet, or highlight code in the browser.
- Use white text on the sky field, or the sky field behind long text.
