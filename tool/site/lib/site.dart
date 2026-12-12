/// Gerador do site estático da documentação: guias de `doc/` em HTML com
/// âncoras iguais às do GitHub, manifesto, landing provisória e CNAME, mais o
/// modelo e a validação do `results.json` da landing e o download da mídia do
/// vídeo (`site media`).
library;

export 'src/cli.dart' show runSite;
export 'src/code_frame.dart'
    show
        CodeFrameChrome,
        codeFrame,
        codeFrameSprite,
        frameCodeBlocks,
        languageName;
export 'src/highlight.dart'
    show
        CodeBlock,
        Highlighter,
        applyHighlights,
        extractBlocks,
        highlightHtml,
        highlightPages,
        nodeHighlighter,
        plainLanguages;
export 'src/build.dart' show RenderedGuide, buildSite, renderGuide, siteDomain;
export 'src/links.dart' show githubRepoUrl, pageUrl, rewriteHref;
export 'src/media.dart'
    show Downloader, defaultMaxMediaBytes, fetchMedia, httpDownloader;
export 'src/results.dart'
    show
        LandingClaim,
        LandingResults,
        LandingVideo,
        MediaRef,
        parseResults,
        readResults,
        resultsPath,
        videoMp4Path,
        videoWebmPath;
export 'src/slug.dart' show githubSlug;
