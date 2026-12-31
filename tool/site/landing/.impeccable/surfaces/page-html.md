---
version: 1
slug: "page-html"
primary_target: "page.html"
related_targets: []
---

# Landing do Galley (`/` en, `/pt-BR/` pt-BR)

Scope: the package landing page, one template for both languages. Mode: Persuade.
Audience: Flutter developers evaluating EPUB reader packages, mostly on a desktop browser during
development, some on a phone. Job: understand what Galley is and why it differs in seconds.
Action: `flutter pub add galley` (copy) or open the documentation. Proof: real pages rendered by
Galley (`landing-assets/showcase`), the real quick start, the honest status line. Constraints: no
performance claims or figures until `results.json` exists; works without JS (only `copy.js` and
the theme snippet in `<head>`; without JS the page is light and the Copy and theme buttons stay
hidden); light by default, dark by the visitor's choice (header button, `data-theme="dark"`,
saved in `localStorage` as `galley-theme`, never following the system); code coloured by Shiki at
build time in an IDE-tab frame; inline SVG icons; no heavy mandatory web font.

## Direction contract

> Superseded in style by the redesign of 2026-12-29 (see `DESIGN.md`). Kept as the record of the first
> version.

THESIS: The category standard for a package site, played straight at full craft (user's choice,
bar: riverpod.dev, flame-engine.org, vitejs.dev). The one idea it owns: the pages Galley painted
are the hero's evidence, not a mockup or an illustration. It refuses feature-card heroes, stat
rows and device mockups.

OWN-WORLD: White ground with a pale blue field (#F3F8FC) and hairlines (#DCE7F0), navy ink
(#0F1B2A); Flutter blues from the logo (#0175C2 action, #02569B links, #13B9FD prompt), the
ribbon red #C62828 only as the command bar Copy button's hover. Dark scheme: deep navy ground, same blues
lifted for contrast. IBM Plex Sans (user's choice over Geist; served renamed "Galley Sans",
subset, 400–700) for all text, IBM Plex Mono ("Galley Mono") only for the command, code and the
version. Components: dark command bar, solid blue button, pill version badge, rounded page
sheets with a soft blue shadow.

STORY: The visitor reads what Galley is (native EPUB reader for Flutter, pure Dart, no WebView),
sees five real pages it rendered (Arabic, Latin with hyphenation, Japanese with ruby, dark
theme, Hebrew), and copies the install command or opens the docs.

FIRST VIEWPORT: Top bar: logo, "Galley", version pill left; Documentation, pub.dev, GitHub,
language switch and the theme button (moon/sun) right, as icons with tooltips. Centered two-line headline at about 60px desktop / 38px phone, the
second sentence in action blue; one-line intro below. Primary action centered under the intro:
the dark command bar `$ flutter pub add galley` with a Copy icon, beside a blue Documentation button.
Status line under it (version, publisher, Beta, BSD-3-Clause). Below, a row of five real
rendered pages, staggered, the middle one tallest, running past the fold and fading out. On a
phone the row becomes a horizontal strip cut by the screen edge. Signature interaction (CSS
only, off under reduced motion): pointing at a page lifts it and its shadow deepens while the
row holds still.

FORM: the standing exit (canon card), chosen by the user in round 2; not a rolled form.
seed:0ec97c592b5a56a7

FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
