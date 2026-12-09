/// Gerador do site estático da documentação: guias de `doc/` em HTML com
/// âncoras iguais às do GitHub, manifesto, landing provisória e CNAME.
library;

export 'src/cli.dart' show runSite;
export 'src/build.dart' show RenderedGuide, buildSite, renderGuide, siteDomain;
export 'src/links.dart' show githubRepoUrl, pageUrl, rewriteHref;
export 'src/slug.dart' show githubSlug;
