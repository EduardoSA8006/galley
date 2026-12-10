---
name: Galley
description: Native EPUB reader for Flutter. Package site and docs, category standard at full craft.
colors:
  action-blue: "#0175c2"
  action-blue-deep: "#02569b"
  prompt-cyan: "#13b9fd"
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
    fontFamily: "Galley Sans, system-ui, -apple-system, Segoe UI, Roboto, sans-serif"
    fontSize: "clamp(2.375rem, 1.2rem + 4.2vw, 3.75rem)"
    fontWeight: 700
    lineHeight: 1.06
    letterSpacing: "-0.025em"
  headline:
    fontFamily: "Galley Sans, system-ui, sans-serif"
    fontSize: "clamp(1.75rem, 1.15rem + 1.6vw, 2.5rem)"
    fontWeight: 700
    lineHeight: 1.15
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
  wrap: "72rem"
  header-wrap: "75rem"
  section: "7rem"
  section-phone: "4.5rem"
  control-height: "3.375rem"
components:
  command-bar:
    backgroundColor: "{colors.navy-ink}"
    textColor: "{colors.paper}"
    typography: "{typography.mono-command}"
    rounded: "{rounded.control}"
    height: "3.375rem"
    padding: "0.375rem 0.375rem 0.375rem 1.125rem"
  copy-key:
    backgroundColor: "{colors.command-key}"
    textColor: "{colors.paper}"
    typography: "{typography.label}"
    rounded: "{rounded.key}"
    padding: "0.75rem 0.875rem"
  copy-key-hover:
    backgroundColor: "{colors.ribbon-red}"
    textColor: "{colors.paper}"
  button-primary:
    backgroundColor: "{colors.action-blue}"
    textColor: "{colors.paper}"
    rounded: "{rounded.control}"
    height: "3.375rem"
    padding: "0 1.375rem"
  button-primary-hover:
    backgroundColor: "{colors.action-blue-deep}"
    textColor: "{colors.paper}"
  version-pill:
    backgroundColor: "{colors.pale-blue-field}"
    textColor: "{colors.action-blue-deep}"
    rounded: "{rounded.pill}"
    padding: "0.25rem 0.45rem"
  pause-toggle:
    backgroundColor: "{colors.paper}"
    textColor: "{colors.slate-ink}"
    rounded: "{rounded.pill}"
    height: "2.25rem"
    padding: "0.5rem 0.875rem 0.5rem 0.75rem"
  page-sheet:
    backgroundColor: "{colors.paper}"
    rounded: "{rounded.control}"
    width: "14.5rem"
  notice:
    backgroundColor: "{colors.pale-blue-field}"
    textColor: "{colors.slate-ink}"
    rounded: "{rounded.panel}"
    padding: "1.375rem 1.75rem"
  code-panel:
    backgroundColor: "{colors.navy-ink}"
    textColor: "{colors.night-ink}"
    typography: "{typography.mono-code}"
    rounded: "{rounded.panel}"
    padding: "1.5rem 1.75rem"
---

# Design System: Galley

## Overview

**Creative North Star: "The Proof Sheet"**

The Galley site is the category standard for a package site (the riverpod.dev, flame-engine.org, vitejs.dev bar), played straight and finished carefully. The one thing it owns is evidence: the pages in the hero and the scripts gallery are real captures of Galley's own engine, set like printed sheets on white paper. Everything around them stays quiet so the pages and the code carry the argument.

The palette starts from the logo: Flutter blues on white with a pale blue field and blue-grey hairlines, navy ink, and the logo's red ribbon kept for one moment only (the Copy key's hover). Density is generous on desktop (7rem between sections, a 72rem grid) and tightens on the phone without changing character. Light and dark follow `prefers-color-scheme`; the dark scheme is deep navy, never grey or black. The landing, the 404 and every `/docs/` guide share one stylesheet base (`site.css`), so the docs read as the same site.

**Key Characteristics:**
- Real rendered pages are the hero's evidence; no mockups, illustrations or device frames.
- One dark element per screen region: the command bar and the code panel share the same navy surface.
- Hairline rules, not cards, organize content (features, platforms, claims).
- Static HTML and CSS; the only script is `copy.js`, and nothing depends on it.

## Colors

Logo blues on paper white, navy for ink and for the dark command surfaces, one red reserved for a single hover.

### Primary
- **Action Blue** (`action-blue`): the solid Documentation button, the second line of the hero headline (light scheme), focus outlines, and the 2px top rule of measured benchmark claims. It stays the same in dark for the button so white text keeps its contrast.
- **Deep Flutter Blue** (`action-blue-deep`): links on light ground, the version pill text, and the primary button's hover.

### Secondary
- **Prompt Cyan** (`prompt-cyan`): the `$` prompt in every command bar; in dark it becomes the accent (headline second line, focus outline, claim rules).
- **Night Link** (`night-link`): links in the dark scheme.

### Tertiary
- **Ribbon Red** (`ribbon-red`): the Copy key's hover background, and nothing else.

### Neutral
- **Paper** (`paper`): page ground and the pause toggle fill.
- **Pale Blue Field** (`pale-blue-field`): the quick-start band, the benchmarks notice, the version pill, table headers, inline code and alerts in the docs.
- **Hairline** (`hairline`): every 1px border and rule; also the border of the page sheets in light.
- **Navy Ink** (`navy-ink`): text, the 2px rules over feature items, and the command and code surfaces in light.
- **Slate Ink** (`slate-ink`): secondary text (intro, nav links, captions, descriptions under feature titles).
- **Command Key** (`command-key`): the Copy key's resting fill on the navy bar.
- **Code Scroll** (`code-scroll`): thin scrollbar thumb on scrolling code.
- **Night set** (`night-ground`, `night-field`, `night-hairline`, `night-ink`, `night-slate`, `night-command`, `night-command-line`, `night-command-key`, `night-selection`, `night-page-dark-line`): the dark scheme's ground, field, rules, text, command surfaces and selection. `night-page-dark-line` lifts the border of the dark-theme page so it does not vanish on navy.

### Named Rules
**The One Ribbon Rule.** Ribbon red appears only as the Copy key's hover. It is never a fill, a text colour or a decoration at rest.

**The Navy Not Black Rule.** Dark surfaces and the dark scheme are navy (`navy-ink`, `night-ground`, `night-command`). Shadows on light ground are navy-tinted, not blue and not pure black.

## Typography

**Display Font:** Galley Sans (IBM Plex Sans, Latin subset, 400–700, renamed under the OFL Reserved Font Name rule), with system-ui fallback
**Body Font:** Galley Sans
**Label/Mono Font:** Galley Mono (IBM Plex Mono 500, renamed), with ui-monospace fallback

**Character:** One sober grotesque does all the talking, tightened for headlines and left at normal tracking for text; the mono only appears where something is literally code.

### Hierarchy
- **Display** (700, `clamp(2.375rem, 1.2rem + 4.2vw, 3.75rem)`, 1.06, -0.025em): the hero headline only, centered, balanced, max 18em; its second sentence sits on its own line in the accent colour. 2.125rem at 320px.
- **Headline** (700, `clamp(1.75rem, 1.15rem + 1.6vw, 2.5rem)`, 1.15, -0.02em): section titles, left-aligned on the grid. The 404 title uses the same build at `clamp(2rem, 1.3rem + 2.4vw, 3rem)`; docs h1 is 2.375rem (1.875rem phone), docs h2 1.625rem.
- **Lead** (500, 1.1875rem, 1.5): the one-line statement under a section title and the text of measured claims.
- **Title** (600, 1.0625rem, 1.4): notice titles, footer headings (0.9375rem), feature and platform labels (600 at body size).
- **Body** (400, 17px, 1.6): running text; intro at `clamp(1.0625rem, .95rem + .45vw, 1.25rem)` max 34em; docs paragraphs max 36rem with `text-wrap: pretty`.
- **Label** (600, 0.875rem, 1): Copy key, pause toggle (0.8125rem), status line (400, 0.875rem).
- **Mono** (500): command bar 1.0625rem (0.9375rem phone, 0.8125rem at 320px); code panels 0.875rem/1.7 (0.8125rem phone); version pill 0.75rem; inline code 0.875em.

### Named Rules
**The Mono Means Code Rule.** Galley Mono is used only for the install command, code blocks, inline code and the version number. Never for labels, headings or decoration.

## Layout

A centered hero, then a left-aligned 72rem grid (`max(var(--gutter), (100% - 72rem) / 2)` side padding) for every section below the fold; the header sits on a slightly wider 75rem line. Sections are separated by 7rem (4.5rem under 47.5rem). Two-column sections (scripts, quick start) put a 19–22rem text column beside the evidence, with 4.5rem between; under 64rem they stack and the sticky heading of the scripts section becomes static. Features run four across (two under 64rem, one on phone); platforms three across (one on phone); the scripts gallery three across (two on phone). The quick-start band is the only full-bleed tinted region, bordered top and bottom by hairlines.

Breakpoints are 64rem, 47.5rem and 23rem (320px phones, where the command bar and the button must still sit on one line and the page row must show in the first viewport). Docs use a single 46rem reading column.

## Elevation & Depth

Flat by default. Depth exists only on the real page captures and the video: a soft navy-tinted shadow that deepens when a page is lifted. Everything else is separated by hairlines and the pale blue field. In dark the same shadows become black at higher opacity.

### Shadow Vocabulary
- **Page rest** (`box-shadow: 0 1.25rem 2.5rem rgb(15 27 42 / .1)`; dark `rgb(0 0 0 / .45)`): page sheets and the video frame.
- **Page lifted** (`box-shadow: 0 1.75rem 3.25rem rgb(15 27 42 / .16)`; dark `rgb(0 0 0 / .6)`): the hero page under the pointer, together with `translateY(-.75rem)`.

### Named Rules
**The Only Paper Floats Rule.** Shadows belong to rendered pages (and the video). Buttons, notices, code panels and cards never cast one.

## Shapes

Gently rounded, never pill-shaped except for small status-like chips. Controls and page sheets share a 10px radius, larger panels (code, notice, video) 12px, the Copy key 7px inside its 10px bar, inline code 5px, focus outlines 6px. The version badge and the pause toggle are full pills. Borders are always 1px hairlines; the heavier 2px rule is reserved for the top edge of feature items (ink) and measured claims (accent).

## Components

### Buttons
- **Shape:** 10px radius, 3.375rem tall (3.125rem phone, 2.875rem at 320px), matching the command bar height so they sit as a pair.
- **Primary:** Action Blue fill, white 600 text, 0 1.375rem padding.
- **Hover / Focus:** background eases to Deep Flutter Blue (0.2s, `cubic-bezier(.16, 1, .3, 1)`); focus is a 2px accent outline offset 3px.
- **Text link ("more"):** weight 600 link, used beside the button in the 404 and under the quick start.

### Command Bar with Copy (signature)
The dark navy bar holding `$ flutter pub add galley`: cyan prompt, white mono command (`user-select: all`), and a Copy key at the right end. The Copy key is `hidden` in the HTML and revealed by `copy.js`; without JS the bar closes on the command with 1rem right padding. Copy shows the "copied" label for two seconds and announces it through a polite live region. Hover turns the key ribbon red. The same bar appears in the hero and, smaller (0.9375rem), in the quick start.

### Version Pill
Mono 0.75rem in Deep Flutter Blue on the pale field with a hairline, full pill, next to the wordmark in the header. Decorative (`aria-hidden`), the version is stated in text in the status line.

### Navigation (Header)
Logo (28px) + bold "Galley" wordmark + version pill on the left; Documentation, pub.dev, GitHub and the language switch on the right in 500 weight Slate Ink, turning Navy Ink on hover, no underline. On phone the nav wraps to its own full-width line at 0.875rem (0.8125rem at 320px). The 404 header carries only the logo and name.

### Page Row / Carousel (signature)
Five real captures (Arabic, Latin with hyphenation, Japanese with ruby, dark theme, Hebrew) as 10px-radius sheets with a hairline border and the page shadow, staggered (2.5rem / 1.25rem / 0 offsets, the middle one 16.25rem wide and tallest, others 14.5rem; 9.5rem on phone). The row is 27rem tall (19rem phone), cut by the bottom and side masks in light; in dark only a short bottom fade, with the sides cut by the edge, so white pages are not washed grey. The track holds the list twice (second copy `aria-hidden`) and drifts left over 90s, linear, infinite, in CSS only. A visible "Pause pages" pill (CSS checkbox, drawn pause/play glyph) sits under it; the row also pauses under a fine pointer, where the pointed page lifts. Under reduced motion the row stands still and centered, the duplicate and the toggle are removed. The 404 uses the same row, static (`pages-still`), no hover lift.

### Benchmarks Box (pending / filled)
- **Pending** (no `results.json`): a 47.5rem-max notice on the pale field with a hairline and 12px radius, a 1.0625rem title and one Slate Ink sentence saying results are being measured.
- **Filled**: a regular section with measured claims as plain text in an auto-fit grid (min 16rem), each under a 2px accent rule at lead size, followed by a note naming the device, date and methodology link. A side-by-side video section (16:9, 12px radius, page shadow) exists only in this mode.

### Feature Items
Not cards: eight items in a grid, each under a 2px Navy Ink rule with 1.125rem above the text; the bold title runs into the Slate Ink description in one paragraph.

### Code Panel with Scroll Fade
Navy surface with a command-line border, 12px radius, mono 0.875rem/1.7 in Night Ink, 2-space tabs, thin scrollbar. Wrapped in `.code-scroll`, a 3rem gradient on the right edge shows while there is more code to the right and fades out at the end, driven by `scroll-timeline` (no JS; inactive when nothing scrolls). Focusable (`tabindex="0"`, labelled region). In the docs every block gets a Copy key in the top-right corner from `copy.js`; wide blocks move the code below the key.

### Footer
Hairline top, logo + name + tagline on the left, three link columns (Documentation, Package, Source) with 600 headings and Slate Ink links that underline on hover. Columns go to two on phone.

### 404
Same header and identity; the message in English and Portuguese side by side with equal weight, aligned through a subgrid (titles bottom-aligned), split by a hairline (stacked with a top hairline on phone); each has the primary button and a docs link; the static page row below.

## Do's and Don'ts

### Do:
- **Do** let real pages rendered by Galley be the imagery, shown as sheets with the page shadow; captures are 800×1280 WebP with 400w variants and declared sizes.
- **Do** keep the navy command bar and the code panel as the only dark surfaces in light mode.
- **Do** separate content with hairlines (`hairline`) and 2px top rules instead of boxes.
- **Do** make every motion CSS-only, give it a visible pause where it loops, and remove it under `prefers-reduced-motion`.
- **Do** keep every page working without JavaScript; Copy keys stay hidden until `copy.js` reveals them.
- **Do** use the same `site.css` base (fonts, tokens, header, footer, Copy key) for landing, 404 and docs.

### Don't:
- **Don't** state or imply performance (fast, lightweight, N× faster), numbers, charts or comparisons until the benchmark results exist; the benchmarks box stays in its pending mode.
- **Don't** use mockups, device frames, illustrations, stock or generated imagery.
- **Don't** add any script beyond `copy.js`, and never make content depend on it.
- **Don't** use ribbon red anywhere but the Copy key's hover.
- **Don't** cast shadows from anything but rendered pages and the video, and don't tint them blue.
- **Don't** use feature-card heroes, stat rows, or Galley Mono outside code, command and version.
