#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Значки приложения и экраны запуска — рисуются, а не лежат в связке.

    python3 tools/gen-icons.py Resources

Почему так. Картинок нужно два десятка: восемь размеров значка и девять
экранов запуска, причём каждый — ровно того размера, который iOS ждёт от
конкретного устройства. Держать их в репозитории означает править двадцать
файлов всякий раз, когда меняется хоть оттенок; здесь всё это одна функция.

За основу взят значок нашего клиента под Windows Phone 8.1 (AppIcon.png):
синий квадрат и белые буквы. Переделано под VK2U и под эпоху: на iOS 5–6
значки были не плоскими, а как будто стеклянными — отсюда вертикальный
градиент, блик по верхней половине, светлая кромка сверху, тень снизу
и мягкая тень под буквами. Это и есть тот самый скевоморфизм; плоский
квадрат рядом с родными значками той системы выглядит чужим.

Внешних библиотек нет намеренно: PIL в WSL приходится ставить отдельно,
а нам нужны заливка, эллипс и многоугольник. PNG пишется руками,
zlib есть в самом питоне.

Буквы тоже рисуются, а не набираются шрифтом: шрифт у каждой системы свой,
а значок должен выглядеть одинаково везде. Каждая буква — это несколько
фигур, которые складываются и вычитаются в маске (см. Mask), а маска потом
кладётся на подложку с нужным цветом и прозрачностью.

Сглаживание — надрисовкой: всё рисуется втрое крупнее и усредняется.
"""

import os
import struct
import sys
import zlib

# --- цвета -------------------------------------------------------------------
#
# Синий — тот же, что у значка под Windows Phone и у заголовка приложения
# (VKTheme, ступень Blue350). Светлый и тёмный — его края для градиента.

BLUE = (0x47, 0x74, 0xA8)
BLUE_LIGHT = (0x6A, 0x9A, 0xCF)
BLUE_DARK = (0x32, 0x54, 0x7C)
WHITE = (0xFF, 0xFF, 0xFF)


SOURCE_ICON = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                           "Resources", "art", "wordmark.png")


def read_png(path):
    """
    Чтение PNG без сторонних библиотек — ради одной картинки.

    Нужно оно затем, что буква «VK» на значке взята из значка нашего же
    клиента под Windows Phone, а не нарисована заново: нарисованная от руки
    получается похожей на что угодно, кроме исходной.

    Поддержан ровно тот вид, в котором лежит исходник: восемь бит на канал,
    RGBA, без чересстрочности. Всё остальное — отказ, а не молчаливая каша.
    """
    with open(path, "rb") as handle:
        data = handle.read()

    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise SystemExit("%s — это не PNG" % path)

    width = height = 0
    bits = colour = interlace = 0
    pixels = b""

    position = 8
    while position < len(data):
        length = struct.unpack(">I", data[position:position + 4])[0]
        tag = data[position + 4:position + 8]
        body = data[position + 8:position + 8 + length]
        position += 12 + length

        if tag == b"IHDR":
            width, height, bits, colour, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif tag == b"IDAT":
            pixels += body
        elif tag == b"IEND":
            break

    if bits != 8 or colour not in (2, 6) or interlace != 0:
        raise SystemExit("%s: ожидались 8 бит RGB(A) без чересстрочности" % path)

    channels = 4 if colour == 6 else 3
    stride = width * channels
    raw = zlib.decompress(pixels)

    out = bytearray(height * stride)
    previous = bytearray(stride)

    # Снятие построчных фильтров — то, чем PNG и отличается от голого zlib.
    for y in range(height):
        start = y * (stride + 1)
        kind = raw[start]
        line = bytearray(raw[start + 1:start + 1 + stride])

        for x in range(stride):
            left = line[x - channels] if x >= channels else 0
            up = previous[x]
            corner = previous[x - channels] if x >= channels else 0

            if kind == 1:
                line[x] = (line[x] + left) & 0xFF
            elif kind == 2:
                line[x] = (line[x] + up) & 0xFF
            elif kind == 3:
                line[x] = (line[x] + (left + up) // 2) & 0xFF
            elif kind == 4:
                estimate = left + up - corner
                dl = abs(estimate - left)
                du = abs(estimate - up)
                dc = abs(estimate - corner)

                if dl <= du and dl <= dc:
                    nearest = left
                elif du <= dc:
                    nearest = up
                else:
                    nearest = corner

                line[x] = (line[x] + nearest) & 0xFF

        out[y * stride:(y + 1) * stride] = line
        previous = line

    return width, height, channels, bytes(out)


def read_glyph(path):
    """
    Белая надпись с исходного значка — как покрытие 0…255.

    Белым на нём нарисована только надпись, фон синий, поэтому отделяются
    они простым порогом по яркости. Возвращается ещё и рамка надписи:
    по ней её потом кладут на место, не гадая с полями исходника.
    """
    width, height, channels, data = read_png(path)
    mask = bytearray(width * height)

    x0, y0, x1, y1 = width, height, 0, 0

    for y in range(height):
        row = y * width * channels

        for x in range(width):
            index = row + x * channels
            r, g, b = data[index], data[index + 1], data[index + 2]
            alpha = data[index + 3] if channels == 4 else 255

            # Белое — это надпись; синий фон до порога не дотягивает.
            value = min(r, g, b)
            coverage = 0 if value < 140 else int((value - 140) / 115.0 * 255)

            coverage = min(255, coverage) * alpha // 255
            mask[y * width + x] = coverage

            if coverage > 96:
                x0, y0 = min(x0, x), min(y0, y)
                x1, y1 = max(x1, x), max(y1, y)

    if x1 <= x0 or y1 <= y0:
        raise SystemExit("%s: надписи не нашлось" % path)

    return width, height, mask, (x0, y0, x1 + 1, y1 + 1)


class Mask(object):
    """Покрытие 0…1 на пиксель: в ней собираются буквы до укладки на холст."""

    def __init__(self, width, height):
        self.width = width
        self.height = height
        self.data = bytearray(width * height)

    def _span(self, y, x0, x1, value):
        if y < 0 or y >= self.height:
            return
        x0 = max(0, int(x0))
        x1 = min(self.width, int(x1))
        if x1 <= x0:
            return
        start = y * self.width + x0
        self.data[start:start + (x1 - x0)] = bytes([value]) * (x1 - x0)

    def rect(self, x0, y0, x1, y1, value=255):
        for y in range(max(0, int(y0 * self.height)),
                       min(self.height, int(y1 * self.height) + 1)):
            self._span(y, x0 * self.width, x1 * self.width, value)

    def ellipse(self, cx, cy, rx, ry, value=255):
        cx, cy = cx * self.width, cy * self.height
        rx, ry = rx * self.width, ry * self.height

        for y in range(max(0, int(cy - ry)), min(self.height, int(cy + ry) + 1)):
            dy = (y + 0.5 - cy) / ry
            if abs(dy) > 1:
                continue
            half = rx * (1 - dy * dy) ** 0.5
            self._span(y, cx - half, cx + half, value)

    def polygon(self, points, value=255):
        pts = [(x * self.width, y * self.height) for x, y in points]
        ys = [p[1] for p in pts]

        for y in range(max(0, int(min(ys))), min(self.height, int(max(ys)) + 1)):
            center = y + 0.5
            crossings = []

            for i in range(len(pts)):
                x0, y0 = pts[i]
                x1, y1 = pts[(i + 1) % len(pts)]
                if (y0 <= center < y1) or (y1 <= center < y0):
                    crossings.append(x0 + (center - y0) * (x1 - x0) / (y1 - y0))

            crossings.sort()
            for i in range(0, len(crossings) - 1, 2):
                self._span(y, crossings[i], crossings[i + 1], value)

    def stamp(self, glyph, x, y, w, h):
        """
        Положить готовый глиф (см. read_glyph) в прямоугольник маски.

        Размер берётся по рамке самой надписи, поэтому поля исходного
        значка ни на что не влияют: надпись занимает ровно то место,
        которое ей отвели здесь.
        """
        source_w, source_h, data, box = glyph
        bx0, by0, bx1, by1 = box

        span_x = bx1 - bx0
        span_y = by1 - by0

        left = int(x * self.width)
        top = int(y * self.height)
        right = int((x + w) * self.width)
        bottom = int((y + h) * self.height)

        if right <= left or bottom <= top:
            return

        for py in range(max(0, top), min(self.height, bottom)):
            sy = by0 + (py - top) * span_y // (bottom - top)
            if sy < 0 or sy >= source_h:
                continue

            row = sy * source_w
            target = py * self.width

            for px in range(max(0, left), min(self.width, right)):
                sx = bx0 + (px - left) * span_x // (right - left)
                if sx < 0 or sx >= source_w:
                    continue

                value = data[row + sx]
                if value > self.data[target + px]:
                    self.data[target + px] = value

    def shifted(self, dx, dy):
        """Копия со сдвигом — из неё делается тень под буквами."""
        out = Mask(self.width, self.height)
        sx = int(dx * self.width)
        sy = int(dy * self.height)

        for y in range(self.height):
            source = y - sy
            if source < 0 or source >= self.height:
                continue

            row = self.data[source * self.width:(source + 1) * self.width]
            if sx > 0:
                row = bytearray(sx) + row[:-sx]
            elif sx < 0:
                row = row[-sx:] + bytearray(-sx)

            out.data[y * self.width:(y + 1) * self.width] = row

        return out


class Canvas(object):
    """Холст RGB. Координаты фигур — в долях стороны, от 0 до 1."""

    def __init__(self, width, height, scale=3):
        self.scale = scale
        self.width = width * scale
        self.height = height * scale
        self.out_width = width
        self.out_height = height
        self.pixels = bytearray(self.width * self.height * 3)

    def fill(self, color):
        row = bytes(color) * self.width
        for y in range(self.height):
            start = y * self.width * 3
            self.pixels[start:start + len(row)] = row

    def _span(self, y, x0, x1, color):
        if y < 0 or y >= self.height:
            return
        x0 = max(0, int(x0))
        x1 = min(self.width, int(x1))
        if x1 <= x0:
            return
        start = (y * self.width + x0) * 3
        self.pixels[start:start + (x1 - x0) * 3] = bytes(color) * (x1 - x0)

    def rounded_rect(self, x0, y0, x1, y1, radius, color):
        px0, px1 = x0 * self.width, x1 * self.width
        py0, py1 = y0 * self.height, y1 * self.height
        r = radius * min(self.width, self.height)

        for y in range(max(0, int(py0)), min(self.height, int(py1) + 1)):
            center = y + 0.5
            inset = 0.0

            if center < py0 + r:
                dy = (py0 + r) - center
                inset = r - (max(0.0, r * r - dy * dy)) ** 0.5
            elif center > py1 - r:
                dy = center - (py1 - r)
                inset = r - (max(0.0, r * r - dy * dy)) ** 0.5

            self._span(y, px0 + inset, px1 - inset, color)

    def rounded_gradient(self, radius, top, bottom):
        """
        Подложка значка: скругление плюс вертикальный переход цвета.

        Отступ у края считается от всего квадрата, а не от строки, которую
        рисуем: строка высотой в пиксель «сама по себе» скруглена с обеих
        сторон, и от этого по бокам значка оставались белые полосы.
        """
        r = radius * min(self.width, self.height)

        for y in range(self.height):
            share = y / float(self.height - 1)
            color = tuple(int(top[i] + (bottom[i] - top[i]) * share) for i in range(3))

            center = y + 0.5
            inset = 0.0

            if center < r:
                dy = r - center
                inset = r - (max(0.0, r * r - dy * dy)) ** 0.5
            elif center > self.height - r:
                dy = center - (self.height - r)
                inset = r - (max(0.0, r * r - dy * dy)) ** 0.5

            self._span(y, inset, self.width - inset, color)

    def blend_mask(self, mask, color, alpha=1.0):
        """Уложить маску на холст: где покрытие, там цвет с прозрачностью."""
        for y in range(self.height):
            row = y * self.width

            for x in range(self.width):
                coverage = mask.data[row + x]
                if coverage == 0:
                    continue

                weight = alpha * coverage / 255.0
                index = (row + x) * 3

                for i in range(3):
                    было = self.pixels[index + i]
                    self.pixels[index + i] = int(было + (color[i] - было) * weight)

    def downsample(self):
        """Усреднение надрисовки — то самое сглаживание."""
        s = self.scale
        if s == 1:
            return bytes(self.pixels)

        out = bytearray(self.out_width * self.out_height * 3)
        area = s * s

        for y in range(self.out_height):
            for x in range(self.out_width):
                r = g = b = 0
                for dy in range(s):
                    base = ((y * s + dy) * self.width + x * s) * 3
                    for dx in range(s):
                        r += self.pixels[base + dx * 3]
                        g += self.pixels[base + dx * 3 + 1]
                        b += self.pixels[base + dx * 3 + 2]

                index = (y * self.out_width + x) * 3
                out[index] = r // area
                out[index + 1] = g // area
                out[index + 2] = b // area

        return bytes(out)

    def write(self, path):
        write_png(path, self.out_width, self.out_height, self.downsample())


def write_png(path, width, height, rgb):
    raw = bytearray()
    stride = width * 3

    for y in range(height):
        raw.append(0)
        raw.extend(rgb[y * stride:(y + 1) * stride])

    def chunk(tag, data):
        body = tag + data
        return (struct.pack(">I", len(data)) + body
                + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF))

    head = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)

    with open(path, "wb") as handle:
        handle.write(b"\x89PNG\r\n\x1a\n")
        handle.write(chunk(b"IHDR", head))
        handle.write(chunk(b"IDAT", zlib.compress(bytes(raw), 9)))
        handle.write(chunk(b"IEND", b""))


# --- буквы -------------------------------------------------------------------
#
# Каждая рисуется в своём квадрате 0…1 и потом переносится на место.
# Толщина штриха у всех одна — 0.26 ширины буквы: тоньше на 57 точках
# буквы начинают сливаться с фоном.


def place(points, x, y, w, h):
    return [(x + px * w, y + py * h) for px, py in points]


def band(mask, x, y, w, h, ax, ay, bx, by, thickness):
    """
    Толстая наклонная черта из точки A в точку B — то, из чего собраны
    буквы. Толщина отмеряется поперёк черты, иначе диагональ выходит
    тоньше стойки, и буква выглядит надломленной.
    """
    x1, y1 = ax * w, ay * h
    x2, y2 = bx * w, by * h

    dx, dy = x2 - x1, y2 - y1
    length = (dx * dx + dy * dy) ** 0.5
    if length < 1e-6:
        return

    # Единичная нормаль к черте, умноженная на половину толщины.
    nx = -dy / length * thickness * w / 2.0
    ny = dx / length * thickness * w / 2.0

    mask.polygon([(x + (x1 + nx) / w * w, y + (y1 + ny) / h * h),
                  (x + (x2 + nx) / w * w, y + (y2 + ny) / h * h),
                  (x + (x2 - nx) / w * w, y + (y2 - ny) / h * h),
                  (x + (x1 - nx) / w * w, y + (y1 - ny) / h * h)])


THICK = 0.34      # толщина штриха в долях ширины буквы: под стать «VK»


def letter_v(mask, x, y, w, h):
    band(mask, x, y, w, h, 0.13, 0.02, 0.50, 0.93, THICK)
    band(mask, x, y, w, h, 0.87, 0.02, 0.50, 0.93, THICK)


def letter_k(mask, x, y, w, h):
    mask.rect(x, y, x + w * THICK, y + h)                     # стойка

    # Лучи начинаются внутри стойки, а не у её края: иначе на мелком
    # значке между ними и стойкой видна щель, и «K» распадается.
    band(mask, x, y, w, h, 0.10, 0.56, 0.92, 0.05, THICK)     # верхний луч
    band(mask, x, y, w, h, 0.10, 0.50, 0.95, 0.98, THICK)     # нижний луч


def letter_two(mask, x, y, w, h):
    # Верхняя дуга — кольцо, у которого срезана нижняя половина.
    mask.ellipse(x + w * 0.50, y + h * 0.30, w * 0.50, h * 0.30)
    mask.ellipse(x + w * 0.50, y + h * 0.30, w * (0.50 - THICK), h * (0.30 - THICK * 0.55), 0)
    mask.rect(x, y + h * 0.32, x + w, y + h, 0)

    band(mask, x, y, w, h, 0.85, 0.30, 0.20, 0.86, THICK)     # косая
    mask.rect(x, y + h * (1.0 - THICK * 0.62), x + w, y + h)  # низ


def letter_u(mask, x, y, w, h):
    mask.rect(x, y, x + w * THICK, y + h * 0.72)                       # левая стойка
    mask.rect(x + w * (1.0 - THICK), y, x + w, y + h * 0.72)           # правая стойка

    mask.ellipse(x + w * 0.50, y + h * 0.70, w * 0.50, h * 0.30)       # дно
    mask.ellipse(x + w * 0.50, y + h * 0.70, w * (0.50 - THICK),
                 h * (0.30 - THICK * 0.55), 0)                          # вырез в дне
    mask.rect(x + w * THICK, y, x + w * (1.0 - THICK), y + h * 0.66, 0) # просвет


def draw_wordmark(canvas, glyph):
    """
    Надпись: «VK» — та самая, с исходного значка, «2U» — под ней.

    Нарисовать «VK» заново не выходит: у логотипа ВКонтакте своя,
    легко узнаваемая форма — сомкнутые V и K со скруглёнными концами, —
    и любая самодельная замена читается как чужая буква. Поэтому она
    берётся картинкой, а дорисовывается только «2U».
    """
    mask = Mask(canvas.width, canvas.height)

    mask.stamp(glyph, 0.195, 0.155, 0.61, 0.375)

    height = 0.245
    width = 0.165
    gap = 0.04

    left = 0.5 - width - gap / 2.0
    top = 0.60

    letter_two(mask, left, top, width, height)
    letter_u(mask, left + width + gap, top, width, height)

    # Тень под буквами — тот же силуэт, сдвинутый вниз: на стеклянных
    # значках той эпохи надпись всегда чуть приподнята над подложкой.
    canvas.blend_mask(mask.shifted(0.0, 0.012), (0x1C, 0x33, 0x4E), 0.35)
    canvas.blend_mask(mask, WHITE, 1.0)


def draw_gloss(canvas):
    """Блик: светлая линза по верхней половине и светлая кромка сверху."""
    gloss = Mask(canvas.width, canvas.height)

    # Линза — эллипс, широкий и плоский, с центром выше значка: видно
    # только его нижний край, и он повторяет форму стекла.
    gloss.ellipse(0.5, -0.24, 0.82, 0.74)
    gloss.rect(0.0, 0.47, 1.0, 1.0, 0)

    canvas.blend_mask(gloss, WHITE, 0.22)

    shade = Mask(canvas.width, canvas.height)
    shade.rect(0.12, 0.945, 0.88, 0.965)
    canvas.blend_mask(shade, (0x16, 0x2A, 0x40), 0.25)


def make_icon(path, size, glyph):
    # Скругление рисуем сами и просим систему не скруглять повторно
    # (UIPrerenderedIcon в Info.plist): иначе поверх нашего блика ляжет
    # ещё и системный, и рисунок выцветает.
    scale = 3 if size <= 120 else 2

    canvas = Canvas(size, size, scale)

    # Скругление не рисуем: iOS накладывает свою маску на любой значок,
    # и нарисованные нами углы дали бы белую кайму по краю.
    canvas.rounded_gradient(0.0, BLUE_LIGHT, BLUE_DARK)

    draw_gloss(canvas)
    draw_wordmark(canvas, glyph)

    canvas.write(path)


def make_launch(path, width, height, glyph):
    # Экран запуска — та же синева и та же надпись посередине. Надрисовка
    # только на мелких: на 1242×2208 она означает холст в тридцать
    # мегапикселей и минуту ожидания.
    canvas = Canvas(width, height, 2 if width * height <= 700000 else 1)
    canvas.fill(BLUE)

    mask = Mask(canvas.width, canvas.height)

    side = min(canvas.width, canvas.height)

    glyph_w = side * 0.34 / canvas.width
    glyph_h = side * 0.21 / canvas.height

    mask.stamp(glyph, 0.5 - glyph_w / 2.0, 0.40, glyph_w, glyph_h)

    letter_height = side * 0.10 / canvas.height
    letter_width = side * 0.068 / canvas.width
    gap = letter_width * 0.28

    left = 0.5 - letter_width - gap / 2.0
    top = 0.40 + glyph_h * 1.25

    letter_two(mask, left, top, letter_width, letter_height)
    letter_u(mask, left + letter_width + gap, top, letter_width, letter_height)

    canvas.blend_mask(mask, WHITE, 1.0)
    canvas.write(path)


ICONS = [57, 72, 76, 114, 120, 144, 152, 180]

LAUNCH = [
    ("Default.png", 320, 480),
    ("Default@2x.png", 640, 960),
    ("Default-568h@2x.png", 640, 1136),
    ("Default-667h@2x.png", 750, 1334),
    ("Default-736h@3x.png", 1242, 2208),
    ("Default-Portrait~ipad.png", 768, 1024),
    ("Default-Portrait@2x~ipad.png", 1536, 2048),
    ("Default-Landscape~ipad.png", 1024, 768),
    ("Default-Landscape@2x~ipad.png", 2048, 1536),
]


def main():
    target = sys.argv[1] if len(sys.argv) > 1 else "Resources"
    only = sys.argv[2] if len(sys.argv) > 2 else None

    if not os.path.isdir(target):
        raise SystemExit("нет папки %s" % target)

    # Надпись «VK» берётся с исходного значка один раз на весь прогон:
    # разбор PNG руками не быстрый, а картинка одна и та же.
    glyph = read_glyph(SOURCE_ICON)

    for size in ICONS:
        if only == "launch":
            break
        path = os.path.join(target, "Icon-%d.png" % size)
        make_icon(path, size, glyph)
        print("  значок %d×%d" % (size, size))

    for name, width, height in LAUNCH:
        if only == "icons":
            break
        path = os.path.join(target, name)
        make_launch(path, width, height, glyph)
        print("  экран запуска %s" % name)


if __name__ == "__main__":
    main()
