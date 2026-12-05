import re, sys
from fontTools.ttLib import TTFont
from fontTools.varLib.instancer import instantiateVariableFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.boundsPen import BoundsPen

# 사용: make_wordmark.py <글꼴.ttf> <심볼.svg> <출력 폴더> [굵기] [자간 em]
font_path, symbol_svg, out = sys.argv[1], sys.argv[2], sys.argv[3]
weight = float(sys.argv[4]) if len(sys.argv) > 4 else 600
tracking_em = float(sys.argv[5]) if len(sys.argv) > 5 else -0.011
src_font = TTFont(font_path)
axes = {a.axisTag: a for a in src_font["fvar"].axes} if "fvar" in src_font else {}
location = {"wght": weight}
if "wdth" in axes:
    location["wdth"] = 100
font = instantiateVariableFont(src_font, location)
upm = font["head"].unitsPerEm
cmap = font.getBestCmap()
gs = font.getGlyphSet()
hmtx = font["hmtx"]
text = "tiptoe"
tracking = tracking_em * upm

# 글자 윤곽을 이어 붙인다 (폰트 좌표: y 위쪽이 +)
x = 0
parts = []
bp = BoundsPen(gs)
for i, ch in enumerate(text):
    name = cmap[ord(ch)]
    pen = SVGPathPen(gs)
    gs[name].draw(pen)
    d = pen.getCommands()
    parts.append((x, d))
    # bounds
    b = BoundsPen(gs); gs[name].draw(b)
    if b.bounds:
        x0, y0, x1, y1 = b.bounds
        bp_bounds = (x + x0, y0, x + x1, y1)
        if i == 0: minx, miny, maxx, maxy = bp_bounds
        else:
            minx, miny = min(minx, bp_bounds[0]), min(miny, bp_bounds[1])
            maxx, maxy = max(maxx, bp_bounds[2]), max(maxy, bp_bounds[3])
    x += hmtx[name][0] + (tracking if i < len(text) - 1 else 0)

def word_group(fill, ox=0, oy=0, scale=1.0):
    # 폰트 y축을 뒤집고 잉크 영역의 왼쪽 위가 (ox, oy)에 오게 한다
    g = [f'<g fill="{fill}" transform="translate({ox - minx*scale:.2f} {oy + maxy*scale:.2f}) scale({scale:.5f} {-scale:.5f})">']
    for dx, d in parts:
        g.append(f'<path transform="translate({dx:.1f} 0)" d="{d}"/>')
    g.append('</g>')
    return "".join(g)

W, H = maxx - minx, maxy - miny
pad = 0
def wordmark(fill, name):
    svg = f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W:.0f} {H:.0f}" width="{W:.0f}" height="{H:.0f}" role="img" aria-label="tiptoe">{word_group(fill)}</svg>\n'
    open(f"{out}/{name}", "w").write(svg)

wordmark("#302149", "tiptoe-wordmark.svg")
wordmark("#FFFFFF", "tiptoe-wordmark-white.svg")

# 심볼 (원본 좌표)
src = open(symbol_svg).read()
paths = re.findall(r'<path d="([^"]+)" fill="url\(#(foot|step)\)"/>', src)
foot = [p for p, k in paths if k == "foot"][0]
step = [p for p, k in paths if k == "step"][0]
nums = [float(n) for n in re.findall(r"-?\d+\.?\d*", foot + " " + step)]
sx0, sx1, sy0, sy1 = min(nums[0::2]), max(nums[0::2]), min(nums[1::2]), max(nums[1::2])
sw, sh = sx1 - sx0, sy1 - sy0

def lockup(word_fill, light, name):
    # 심볼 높이 = 글자 잉크 높이의 1.25배, 글자 잉크 영역 세로 가운데에 맞춤
    target_h = H * 1.25
    s = target_h / sh
    gap = H * 0.22
    total_w = sw * s + gap + W
    total_h = max(target_h, H)
    sym_y = (total_h - target_h) / 2
    word_y = (total_h - H) / 2
    stops_foot = '<stop offset="0" stop-color="#A882ED"/><stop offset="0.52" stop-color="#9163D3"/><stop offset="1" stop-color="#A567DF"/>' if light else '<stop offset="0" stop-color="#C3A4F5"/><stop offset="0.52" stop-color="#A882ED"/><stop offset="1" stop-color="#B98AEB"/>'
    stops_step = '<stop offset="0" stop-color="#D3ABF4"/><stop offset="0.7" stop-color="#BA86E9"/><stop offset="1" stop-color="#D8B5EF" stop-opacity="0"/>' if light else '<stop offset="0" stop-color="#8E6CC4"/><stop offset="0.7" stop-color="#7A56B5"/><stop offset="1" stop-color="#6B4AA3" stop-opacity="0"/>'
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {total_w:.0f} {total_h:.0f}" width="{total_w:.0f}" height="{total_h:.0f}" role="img" aria-label="Tiptoe">'
           f'<defs><linearGradient id="foot" x1="0" y1="0" x2="0.9" y2="1">{stops_foot}</linearGradient>'
           f'<linearGradient id="step" x1="0" y1="0.2" x2="1" y2="0.7">{stops_step}</linearGradient></defs>'
           f'<g transform="translate({-sx0*s:.2f} {sym_y - sy0*s:.2f}) scale({s:.5f})"><path d="{foot}" fill="url(#foot)"/><path d="{step}" fill="url(#step)"/></g>'
           f'{word_group(word_fill, ox=sw*s + gap, oy=word_y)}</svg>\n')
    open(f"{out}/{name}", "w").write(svg)

lockup("#302149", True, "tiptoe-lockup.svg")
lockup("#FFFFFF", False, "tiptoe-lockup-dark.svg")
print("upm", upm, "word", round(W), round(H))
