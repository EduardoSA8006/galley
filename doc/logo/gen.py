"""Gera a logo do Galley e todas as versões dela, em SVG e PNG.

Uso: python3 doc/logo/gen.py
Precisa de fonttools, brotli e skia-pathops (pip) e do comando rsvg-convert.

O símbolo são três placas (páginas) com inclinação 2:1, empilhadas e
encostadas, com a fita na borda da capa. O nome é desenhado aqui, sem fonte,
com as peças do símbolo. Cor chapada, sem degradê nem máscara.

Saída, ao lado deste arquivo:
- galley-logo.svg, galley-logo-256.png, galley-logo-1024.png e
  galley-social-preview.png: nomes fixos, usados pelo site e pelos READMEs;
- so-logo/, so-letras/, completa/, empilhada/ e icone/: as versões, cada uma
  com svg/ e png/. Estas pastas são apagadas e refeitas a cada execução.
"""
import math, os, shutil, subprocess, tempfile
import pathops
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.svgLib.path import parse_path
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont

AQUI = os.path.dirname(os.path.abspath(__file__))
FONTE_DO_SITE = f"{AQUI}/../../tool/site/landing/landing-assets/fonts/galley-sans.woff2"
MARGEM = 24        # em volta das versões transparentes com nome
RESPIRO = 40       # a mais em volta, nas versões com fundo

# ---------------------------------------------------------------- cores
def paleta(p0, p1, p2, fita, texto):
    return dict(p0=p0, p1=p1, p2=p2, fita=fita, texto=texto)

COR = paleta("#13B9FD", "#0175C2", "#02569B", "#E53935", "#02569B")
ESCURO = paleta("#9ADFFE", "#13B9FD", "#0175C2", "#FF5A4F", "#FFFFFF")
PRETA = paleta(*["#111111"] * 5)
BRANCA = paleta(*["#FFFFFF"] * 5)

# nome do arquivo -> (cores, fundo); sem fundo = transparente
VERSOES = {
    "transparente": (COR, None),
    "transparente-para-fundo-escuro": (ESCURO, None),
    "fundo-branco": (COR, "#FFFFFF"),
    "fundo-preto": (ESCURO, "#000000"),
    "uma-cor-preta": (PRETA, None),
    "uma-cor-branca": (BRANCA, None),
}

# ---------------------------------------------------------------- geometria
def numero(v):
    return f"{v:.2f}".rstrip("0").rstrip(".")

def arredondado(pts, raios):
    """Polígono com cantos em arco tangente."""
    segs, q = [], len(pts)
    for i in range(q):
        p0, p1, p2, r = pts[i - 1], pts[i], pts[(i + 1) % q], raios[i]
        l1, l2 = math.dist(p0, p1), math.dist(p2, p1)
        u1 = ((p0[0] - p1[0]) / l1, (p0[1] - p1[1]) / l1)
        u2 = ((p2[0] - p1[0]) / l2, (p2[1] - p1[1]) / l2)
        ang = math.acos(max(-1, min(1, u1[0] * u2[0] + u1[1] * u2[1])))
        t = r / math.tan(ang / 2)
        segs.append(((p1[0] + u1[0] * t, p1[1] + u1[1] * t),
                     (p1[0] + u2[0] * t, p1[1] + u2[1] * t),
                     r, 0 if u1[0] * u2[1] - u1[1] * u2[0] > 0 else 1))
    d = f"M{segs[0][1][0]:.3f},{segs[0][1][1]:.3f}"
    for i in range(1, q + 1):
        a, b, r, s = segs[i % q]
        d += f" L{a[0]:.3f},{a[1]:.3f}"
        if r:
            d += f" A{r:.3f},{r:.3f} 0 0 {s} {b[0]:.3f},{b[1]:.3f}"
    return d + " Z"

def forma(pts, raios=None):
    p = pathops.Path()
    parse_path(arredondado(pts, raios or [0] * len(pts)), p.getPen())
    return p

def retangulo(x0, y0, x1, y1, raios):
    raios = raios if isinstance(raios, list) else [raios] * 4
    return forma([(x0, y0), (x1, y0), (x1, y1), (x0, y1)], raios)

def menos(a, b):
    return pathops.op(a, b, pathops.PathOp.DIFFERENCE, fix_winding=True)

def comum(a, b):
    return pathops.op(a, b, pathops.PathOp.INTERSECTION, fix_winding=True)

def uniao(a, b):
    return pathops.op(a, b, pathops.PathOp.UNION, fix_winding=True)

def engordar(f, g):
    p = pathops.Path(f)
    p.stroke(2 * g, pathops.LineCap.BUTT_CAP, pathops.LineJoin.MITER_JOIN, 10)
    p.convertConicsToQuads()  # o SVG não tem cônicas
    return uniao(p, f)

def caminho(f, escala, x, y):
    p = SVGPathPen(None, ntos=numero)
    f.draw(TransformPen(p, (escala, 0, 0, escala, x, y)))
    return p.getCommands()

# ---------------------------------------------------------------- símbolo
def placas():
    """[(papel da cor, forma)] na ordem de desenho: de trás para a frente."""
    larg, alt, passo, f = 124, 116, 46, 46
    def placa(k):
        x, y = 18 + k * passo, 66 - k * passo / 2
        return [(x, y), (x + larg, y + larg / 2), (x + larg, y + larg / 2 + alt), (x, y + alt)]
    x1 = 18 + larg
    x0 = x1 - f
    y = lambda x: 66 + (x - 18) / 2
    pe = y(x1) + alt + 4
    fita = forma([(x0, y(x0)), (x1, y(x1)), (x1, pe + f / 2), (x0 + f / 2, pe), (x0, pe + f / 2)])
    # a capa acaba no meio da fita, por baixo dela: com as duas bordas no mesmo
    # lugar, o azul vazaria num fio ao lado do vermelho
    capa = menos(forma(placa(0), [12] * 4), retangulo(x1 - f / 2, 0, x1 + 20, 300, 0))
    return [(f"p{k}", forma(placa(k), [12] * 4)) for k in (2, 1)] + [("p0", capa), ("fita", fita)]

def ajustar(pecas, uma_cor):
    """Com cores, cada peça passa um pouco por baixo da seguinte, para não abrir
    um fio claro na emenda. Em uma cor, abre um vão: não há tom que as separe."""
    saida = []
    for i, (papel, f) in enumerate(pecas):
        for _, seguinte in pecas[i + 1:]:
            if uma_cor:
                f = menos(f, engordar(seguinte, 8))
            else:
                f = uniao(f, comum(engordar(f, 1.5), seguinte))
        saida.append((papel, f))
    return saida

def simbolo(c, x=0, y=0, lado=256, margem=12):
    """O símbolo centrado num quadrado de lado x lado."""
    pecas = ajustar(placas(), c["p0"] == c["fita"])
    caixas = [f.bounds for _, f in pecas]
    x0, y0 = min(b[0] for b in caixas), min(b[1] for b in caixas)
    x1, y1 = max(b[2] for b in caixas), max(b[3] for b in caixas)
    e = (lado - 2 * margem) / max(x1 - x0, y1 - y0)
    tx, ty = x + lado / 2 - e * (x0 + x1) / 2, y + lado / 2 - e * (y0 + y1) / 2
    return "".join(f'<path fill="{c[papel]}" d="{caminho(f, e, tx, ty)}"/>' for papel, f in pecas)

# ---------------------------------------------------------------- nome
class Letreiro:
    """"Galley" desenhado com as peças do símbolo: os dois "l" têm o corte das
    placas e sobem em degrau; a perna do "y" termina como a fita.

    Para ajustar a escrita, mude os números e rode o script.
    """
    def __init__(self,
                 grossura=32,   # largura das hastes verticais
                 barra=25,      # altura dos traços horizontais
                 minuscula=112, # altura de a, e, y
                 maiuscula=154, # altura do G
                 redondo=44,    # raio das curvas grandes
                 canto=8,       # raio dos cantos pequenos
                 degrau=18,     # quanto o segundo "l" sobe (0 = iguais)
                 corte=0.5,     # inclinação dos cortes (0,5 = a das placas)
                 fita=56,       # quanto a perna do "y" desce
                 espaco=1.0):   # espaço entre as letras (1 = normal)
        s, h, X, C, R, r = grossura, barra, minuscula, maiuscula, redondo, canto
        w, W, m = 112, 134, (X - 3 * h) / 2
        # G: a boca é um corte inclinado, paralelo ao topo das placas
        G = menos(retangulo(0, -C, W, 0, [56, 34, r + 2, 56]),
                  retangulo(s, -C + h + 4, W - s, -h - 4, [28, r, r - 2, 28]))
        b0, d = -C + 80, corte * (s + 38)
        G = menos(G, forma([(W - s - 18, b0 - 34), (W + 20, b0 - 34 + d), (W + 20, b0 + 12), (W - s - 18, b0 + 12)]))
        G = uniao(G, retangulo(s + 30, b0, W, b0 + h + 3, [r - 2, r + 2, 0, r - 2]))
        G = uniao(G, retangulo(W - s, b0 + 12, W, 0, [0, 0, r + 2, 0]))
        # "a" e "e" são a mesma peça: o "a" é o "e" girado 180 graus
        olho = [(s, -X + h), (w - s, -X + h), (w - s, -X + h + m), (s, -X + h + m)]
        y1, y2 = -X + 2 * h + m, -h
        boca = [(s, y1), (w + 12, y1), (w + 12, y2 + corte * 38), (w - 26, y2), (s, y2)]
        gira = lambda ps: [(w - x, -X - y) for x, y in ps]
        q = min(r, m / 2 - 0.5) - 1
        e = menos(retangulo(0, -X, w, 0, [R, R, r + 2, R]), forma(olho, [q] * 4))
        e = menos(e, forma(boca, [q, 0, 0, 2, q]))
        a = menos(retangulo(0, -X, w, 0, [r + 2, R, r, R - 6]), forma(gira(olho), [q] * 4))
        a = menos(a, forma(gira(boca), [q, 0, 0, 2, q]))
        haste = lambda alt: forma([(0, -alt), (s + 2, -alt + (s + 2) * corte), (s + 2, 0), (0, 0)], [r + 2, r, r, r])
        # y: um "u" com a haste direita separada, que é a fita
        u = menos(retangulo(0, -X, w, 0, [r + 2, 0, 0, R]), retangulo(s, -X - 10, w - s, -h - 3, [0, 0, r, 20]))
        u = menos(u, retangulo(w - s + 1.5, -X - 5, w + 5, 5, 0))
        u = menos(u, retangulo(w - s - 0.1, -X - 5, w + 5, -h - 5, 0))
        perna = forma([(w - s, -X), (w, -X), (w, fita), (w - s / 2, fita - s / 2), (w - s, fita)], [r - 2, r + 2, 0, 0, 0])
        letras = [("G", "texto", G, W, 0), ("a", "texto", a, w, 10),
                  ("l-1", "p0", haste(C + 2), s + 2, 12), ("l-2", "p1", haste(C + 2 + degrau), s + 2, 14),
                  ("e", "texto", e, w, 11), ("y", "texto", u, w, 11)]
        self.pecas, x = [], 0
        for nome, papel, f, larg, vao in letras:
            x += vao * espaco
            self.pecas.append((nome, papel, f, x))
            x += larg
        self.pecas.append(("fita", "fita", perna, x - w))
        self.larg, self.cap, self.alto, self.baixo = x, C, C + 2 + max(degrau, 0), fita

    def medidas(self, altura):
        """Largura, quanto sobe e quanto desce da linha de base."""
        return tuple(v * altura / self.cap for v in (self.larg, self.alto, self.baixo))

    def svg(self, x, base, altura, c, colorido=False):
        """colorido: os "l" recebem os azuis das placas e a perna do "y" fica
        vermelha, e cada letra é uma peça com `id`."""
        e = altura / self.cap
        if colorido and c["fita"] != c["texto"]:
            return "".join(f'<path id="{k}" fill="{c[papel]}" d="{caminho(f, e, x + gx * e, base)}"/>'
                           for k, papel, f, gx in self.pecas)
        y, perna = self.pecas[-2], self.pecas[-1]
        pecas = [(f, gx) for _, _, f, gx in self.pecas[:-2]] + [(uniao(y[2], perna[2]), y[3])]
        d = " ".join(caminho(f, e, x + gx * e, base) for f, gx in pecas)
        return f'<path fill="{c["texto"]}" d="{d}"/>'

NOME = Letreiro()

# ---------------------------------------------------------------- montagem: (desenho, largura, altura)
def so_logo(c):
    return simbolo(c), 256, 256

def so_letras(c):
    w, sobe, desce = NOME.medidas(150)
    return NOME.svg(MARGEM, MARGEM + sobe, 150, c, colorido=True), w + 2 * MARGEM, sobe + desce + 2 * MARGEM

def completa(c):
    w, _, _ = NOME.medidas(140)
    return simbolo(c) + NOME.svg(280, 180, 140, c), 280 + w + MARGEM, 256

def empilhada(c):
    w, sobe, desce = NOME.medidas(112)
    W, base = max(w, 256) + 2 * MARGEM, MARGEM + 256 + 18 + sobe
    return simbolo(c, (W - 256) / 2, MARGEM) + NOME.svg((W - w) / 2, base, 112, c), W, base + desce + MARGEM

def icone(c, fundo):
    return f'<rect width="256" height="256" rx="56" fill="{fundo}"/>' + simbolo(c, margem=42), 256, 256

MONTAGENS = {"so-logo": (so_logo, 1024), "so-letras": (so_letras, 2048),
             "completa": (completa, 2048), "empilhada": (empilhada, 1024)}

# ---------------------------------------------------------------- arquivos
def svg(peca, fundo=None):
    corpo, w, h = peca
    w, h, r = math.ceil(w), math.ceil(h), 0
    if fundo:
        r = RESPIRO
        corpo = f'<rect x="{-r}" y="{-r}" width="{w + 2 * r}" height="{h + 2 * r}" fill="{fundo}"/>' + corpo
    w, h = w + 2 * r, h + 2 * r
    return (f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="{-r} {-r} {w} {h}"'
            f' role="img" aria-label="Galley"><title>Galley</title>{corpo}</svg>\n')

def escrever(arquivo, texto):
    with open(arquivo, "w", encoding="utf-8") as f:
        f.write(texto)

def png(origem, destino, largura, fundo=None):
    # `-b`: sem ele, a altura quebrada deixa a última linha meio transparente
    cor = ["-b", fundo] if fundo else []
    subprocess.run(["rsvg-convert", "-w", str(largura), *cor, origem, "-o", destino], check=True)

def texto_da_fonte(texto, x, base, corpo, peso, cor):
    """Uma linha com a fonte da landing, já em curvas."""
    f = instantiateVariableFont(TTFont(FONTE_DO_SITE), {"wght": peso})
    glifos, mapa = f.getGlyphSet(), f.getBestCmap()
    e, p = corpo / f["head"].unitsPerEm, SVGPathPen(None, ntos=numero)
    for ch in texto:
        g = glifos[mapa[ord(ch)]]
        g.draw(TransformPen(p, (e, 0, 0, -e, x, base)))
        x += g.width * e
    return f'<path fill="{cor}" d="{p.getCommands()}"/>'

def previa_social():
    """A imagem de compartilhamento do link, 1280x640."""
    x = 548
    return ('<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="640" viewBox="0 0 1280 640">'
            '<defs><linearGradient id="f" x1="0" y1="0" x2="0" y2="1"><stop stop-color="#FFFFFF"/>'
            '<stop offset="1" stop-color="#E8F3FB"/></linearGradient></defs>'
            '<rect width="1280" height="640" fill="url(#f)"/>'
            + simbolo(COR, 120, 140, 360) + NOME.svg(x, 318, 132, COR)
            + texto_da_fonte("EPUB nativo para Flutter", x, 436, 42, 600, "#33424F")
            + texto_da_fonte("sem WebView · Dart puro · open source", x, 488, 31, 400, "#5B6B7A") + "</svg>\n")

def main():
    escrever(f"{AQUI}/galley-logo.svg", svg(so_logo(COR)))
    for lado in (256, 1024):
        png(f"{AQUI}/galley-logo.svg", f"{AQUI}/galley-logo-{lado}.png", lado)
    with tempfile.TemporaryDirectory() as tmp:
        escrever(f"{tmp}/previa.svg", previa_social())
        png(f"{tmp}/previa.svg", f"{AQUI}/galley-social-preview.png", 1280)

    for pasta in (*MONTAGENS, "icone"):
        shutil.rmtree(f"{AQUI}/{pasta}", ignore_errors=True)
        for sub in ("svg", "png"):
            os.makedirs(f"{AQUI}/{pasta}/{sub}")
    for pasta, (montar, largura) in MONTAGENS.items():
        for versao, (cores, fundo) in VERSOES.items():
            nome = f"galley-{pasta}-{versao}"
            escrever(f"{AQUI}/{pasta}/svg/{nome}.svg", svg(montar(cores), fundo))
            png(f"{AQUI}/{pasta}/svg/{nome}.svg", f"{AQUI}/{pasta}/png/{nome}.png", largura, fundo)
    for versao in ("fundo-branco", "fundo-preto"):
        nome = f"galley-icone-{versao}"
        escrever(f"{AQUI}/icone/svg/{nome}.svg", svg(icone(*VERSOES[versao])))
        for lado in (1024, 512, 192, 64, 32, 16):
            png(f"{AQUI}/icone/svg/{nome}.svg", f"{AQUI}/icone/png/{nome}-{lado}.png", lado)

if __name__ == "__main__":
    main()
