#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Читает QR-код с картинки PNG — без единой сторонней библиотеки.

    python3 tools/qr-decode.py код.png
    python3 tools/qr-decode.py снимок.png --box 137,27,417,307

Зачем своё. Обратная задача к src/Core/Util/vk_qr.c: тем построитель
проверяется на выходе (собрали код — прочитали сканером), а этим читается
чужой. Нужно это ровно в одном случае, зато важном: если ВКонтакте изменит
вид ссылки в QR-коде, его надо будет расшифровать и вписать новый шаблон
в настройки приложения (см. README, раздел про вход по QR-коду).

Ставить ради этого pyzbar с libzbar или node с jsQR не хочется: в проекте
нет ни одной сторонней зависимости, и заводить её в инструментах — значит
однажды обнаружить, что проверка не запускается на чистой машине.

Что умеет: версии 1–20, любой уровень коррекции, режимы «цифры»,
«буквы и цифры» и «байты» (то есть UTF-8). Исправляет ошибки кодом
Рида — Соломона — без этого не прочитать код с логотипом посередине,
а ВКонтакте рисует его именно так.

Чего не умеет: искать код на фотографии — ни поворота, ни перспективы,
ни неровного освещения. Ожидается ровная картинка с экрана: код на светлом
фоне, стороны параллельны краям. Если на снимке есть что-то ещё, вырежьте
код ключом --box.
"""

import argparse
import struct
import sys
import zlib

# --- чтение PNG -------------------------------------------------------------
#
# Разбирается вручную по той же причине, по какой tools/gen-icons.py его
# вручную пишет: zlib есть в самом питоне, а PIL — это уже зависимость.


def read_png(path):
    """Возвращает (ширина, высота, функция яркости)."""
    data = open(path, "rb").read()

    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("это не PNG")

    position = 8
    compressed = b""
    width = height = depth = colour = None

    while position < len(data):
        length, tag = struct.unpack(">I4s", data[position:position + 8])
        body = data[position + 8:position + 8 + length]

        if tag == b"IHDR":
            width, height, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", body)
            if depth != 8:
                raise ValueError("поддерживается только глубина 8 бит на канал")
            if interlace:
                raise ValueError("чересстрочный PNG не поддерживается")
        elif tag == b"IDAT":
            compressed += body
        elif tag == b"IEND":
            break

        position += 12 + length

    channels = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[colour]
    if colour == 3:
        raise ValueError("PNG с палитрой не поддерживается — пересохраните без неё")

    raw = zlib.decompress(compressed)
    stride = width * channels

    pixels = bytearray()
    previous = bytearray(stride)
    position = 0

    for _ in range(height):
        kind = raw[position]
        position += 1
        line = bytearray(raw[position:position + stride])
        position += stride

        if kind == 1:
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif kind == 2:
            for i in range(stride):
                line[i] = (line[i] + previous[i]) & 0xFF
        elif kind == 3:
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + previous[i]) >> 1)) & 0xFF
        elif kind == 4:
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = previous[i]
                c = previous[i - channels] if i >= channels else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                predictor = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + predictor) & 0xFF

        pixels += line
        previous = line

    def luminance(x, y):
        i = (y * width + x) * channels
        if channels <= 2:
            return pixels[i]
        return (pixels[i] * 299 + pixels[i + 1] * 587 + pixels[i + 2] * 114) // 1000

    return width, height, luminance


# --- разметка кода ----------------------------------------------------------

# Середины выравнивающих квадратов. Ими код отличается от простой сетки:
# по ним сканер правит искажения, а нам они нужны, чтобы не принять их
# за данные.
ALIGNMENT = {
    1: [], 2: [6, 18], 3: [6, 22], 4: [6, 26], 5: [6, 30], 6: [6, 34],
    7: [6, 22, 38], 8: [6, 24, 42], 9: [6, 26, 46], 10: [6, 28, 50],
    11: [6, 30, 54], 12: [6, 32, 58], 13: [6, 34, 62], 14: [6, 26, 46, 66],
    15: [6, 26, 48, 70], 16: [6, 26, 50, 74], 17: [6, 30, 54, 78],
    18: [6, 30, 56, 82], 19: [6, 30, 58, 86], 20: [6, 34, 62, 90],
}

TOTAL_CODEWORDS = {
    1: 26, 2: 44, 3: 70, 4: 100, 5: 134, 6: 172, 7: 196, 8: 242, 9: 292,
    10: 346, 11: 404, 12: 466, 13: 532, 14: 581, 15: 655, 16: 733, 17: 815,
    18: 901, 19: 991, 20: 1085,
}

ECC_NAMES = {0: "M", 1: "L", 2: "H", 3: "Q"}


def find_box(width, height, luminance, threshold=128):
    """
    Границы кода на картинке.

    Работает для снимка, где код лежит на светлом поле: берётся рамка тёмных
    точек. На тёмном фоне (снимок ночной темы целиком) так не выйдет — для
    этого есть ключ --box.
    """
    x0, y0, x1, y1 = width, height, -1, -1

    for y in range(height):
        for x in range(width):
            if luminance(x, y) < threshold:
                if x < x0: x0 = x
                if y < y0: y0 = y
                if x > x1: x1 = x
                if y > y1: y1 = y

    if x1 < 0:
        raise ValueError("на картинке нет тёмных точек")

    return x0, y0, x1, y1


def find_finders(width, height, luminance, threshold=128):
    """
    Ищет три поисковых квадрата — те самые «мишени» по углам.

    Каждый из них при взгляде вдоль строки даёт полосы в отношении
    1:1:3:1:1 — тёмная, светлая, втрое шире тёмная, светлая, тёмная.
    Такого сочетания в данных почти не бывает (штраф за него в построителе
    поставлен как раз затем, чтобы не бывало вовсе), поэтому находится
    оно надёжно.

    Так код отыскивается на любом фоне — в том числе на снимке ночной темы,
    где тёмного вокруг больше, чем в самом коде.
    """
    def runs_along(fixed, vertical):
        """Полосы одного цвета вдоль строки или столбца."""
        limit = height if vertical else width
        value = (lambda i: luminance(fixed, i)) if vertical else (lambda i: luminance(i, fixed))

        runs = []
        start = 0
        dark = value(0) < threshold

        for i in range(1, limit + 1):
            current = (value(i) < threshold) if i < limit else (not dark)
            if current != dark:
                runs.append((dark, start, i - start))
                start = i
                dark = current

        return runs

    def match(runs):
        """Ищет в полосах сочетание 1:1:3:1:1 и возвращает (середина, модуль)."""
        found = []

        for i in range(len(runs) - 4):
            window = runs[i:i + 5]
            if [r[0] for r in window] != [True, False, True, False, True]:
                continue

            widths = [r[2] for r in window]
            unit = sum(widths) / 7.0
            if unit < 1.0:
                continue

            # Допуск в половину модуля. Шире брать нельзя: на широком допуске
            # это сочетание находится и в данных, и мишеней «находится»
            # с десяток вместо трёх.
            if all(abs(w - e * unit) <= unit * 0.5
                   for w, e in zip(widths, [1, 1, 3, 1, 1])):
                found.append((window[2][1] + window[2][2] / 2.0, unit))

        return found

    candidates = []

    for y in range(0, height, 2):          # через строку — вдвое быстрее
        for centre, unit in match(runs_along(y, False)):
            # Проверка поперёк: настоящая мишень даёт то же сочетание
            # и по вертикали. Данные — почти никогда.
            column = int(round(centre))
            if column < 0 or column >= width:
                continue

            for vertical_centre, vertical_unit in match(runs_along(column, True)):
                if abs(vertical_centre - y) > unit * 2:
                    continue
                if abs(vertical_unit - unit) > unit * 0.5:
                    continue

                candidates.append((centre, vertical_centre,
                                   (unit + vertical_unit) / 2.0))
                break

    if not candidates:
        return []

    # Одна мишень даёт десяток попаданий на соседних строках — сводим их
    # в одну точку.
    groups = []
    for x, y, unit in candidates:
        for group in groups:
            gx = sum(g[0] for g in group) / len(group)
            gy = sum(g[1] for g in group) / len(group)
            if abs(gx - x) < unit * 2 and abs(gy - y) < unit * 2:
                group.append((x, y, unit))
                break
        else:
            groups.append([(x, y, unit)])

    finders = []
    for group in groups:
        if len(group) < 2:                 # случайное совпадение
            continue
        finders.append((sum(g[0] for g in group) / len(group),
                        sum(g[1] for g in group) / len(group),
                        sum(g[2] for g in group) / len(group)))

    return finders


def grid_from_finders(finders):
    """
    По трём мишеням — сетка: размер модуля, сторона кода и его границы.

    Поворот и перспектива не разбираются: снимок с экрана ровный, а ради
    фотографии пришлось бы писать совсем другой алгоритм.
    """
    if len(finders) < 3:
        return None

    # Три мишени стоят по углам прямоугольного треугольника. Значит, из трёх
    # попарных расстояний одно — гипотенуза, и не лежащая на ней точка
    # и есть левый верхний угол. Так угол находится без предположений
    # о том, где на картинке верх.
    def distance(a, b):
        return ((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2) ** 0.5

    best = None

    for i in range(len(finders)):
        for j in range(i + 1, len(finders)):
            for k in range(j + 1, len(finders)):
                triple = (finders[i], finders[j], finders[k])

                sides = [(distance(triple[0], triple[1]), 2),
                         (distance(triple[0], triple[2]), 1),
                         (distance(triple[1], triple[2]), 0)]
                sides.sort()

                legs = sides[0][0], sides[1][0]
                hypotenuse = sides[2][0]

                if legs[0] < 1.0:
                    continue

                # Катеты равны, гипотенуза — корень из двух: проверяем обе
                # приметы, иначе в тройку попадают случайные совпадения.
                if abs(legs[0] - legs[1]) > legs[1] * 0.2:
                    continue
                if abs(hypotenuse - legs[1] * (2 ** 0.5)) > legs[1] * 0.2:
                    continue

                error = abs(legs[0] - legs[1]) + abs(hypotenuse - legs[1] * (2 ** 0.5))
                if best is None or error < best[0]:
                    best = (error, triple, sides[2][1])

    if best is None:
        return None

    _, triple, corner = best
    top_left = triple[corner]
    others = [t for index, t in enumerate(triple) if index != corner]

    # Из двух оставшихся тот, что ближе по высоте, — правый верхний.
    if abs(others[0][1] - top_left[1]) <= abs(others[1][1] - top_left[1]):
        top_right, bottom_left = others[0], others[1]
    else:
        top_right, bottom_left = others[1], others[0]

    unit = (top_left[2] + top_right[2] + bottom_left[2]) / 3.0

    # Расстояние между центрами мишеней — это ровно (сторона − 7) модулей.
    span_x = top_right[0] - top_left[0]
    span_y = bottom_left[1] - top_left[1]
    span = (span_x + span_y) / 2.0

    size = int(round(span / unit)) + 7

    if size < 21 or (size - 21) % 4 != 0:
        size = min((s for s in range(21, 181, 4)), key=lambda s: abs(s - size))

    # А теперь — обратный ход, и он обязателен: шаг пересчитывается из того
    # же расстояния, но уже по окончательной стороне.
    #
    # Грубая оценка шага (по ширине полос в мишени) ошибается на доли точки,
    # и на сорока модулях это уезжает в половину модуля к дальнему краю —
    # дальняя половина кода читается неверно, а сведения о формате, которые
    # лежат рядом с мишенями, при этом читаются прекрасно. Отсюда и самая
    # обидная примета такой ошибки: «формат разобрался, данные — нет».
    if size > 7:
        unit = span / float(size - 7)

    # Центр мишени стоит ровно в трёх с половиной модулях от края кода.
    x0 = top_left[0] - unit * 3.5
    y0 = top_left[1] - unit * 3.5

    return x0, y0, unit, size


def read_matrix(luminance, box, threshold=128):
    """
    Снимает решётку модулей.

    Размер модуля определяется по левому верхнему поисковому квадрату: его
    ширина ровно семь модулей, и это единственное место кода, про которое
    известно наверняка.
    """
    x0, y0, x1, y1 = box
    width = x1 - x0 + 1
    height = y1 - y0 + 1

    # Ширина модуля берётся из верхней строки левого поискового квадрата:
    # там ровно семь тёмных модулей подряд, и это единственное место кода,
    # про которое известно наверняка.
    #
    # Мерить надо именно самый верх. Ниже, уже во второй строке модулей,
    # у квадрата идёт светлая середина, и сплошная полоса там длиной
    # в один модуль, а не в семь: на этом первая версия и спотыкалась.
    run = 0
    for probe in range(y0, min(y0 + 4, y1 + 1)):
        length = 0
        while x0 + length <= x1 and luminance(x0 + length, probe) < threshold:
            length += 1
        run = max(run, length)

    if run < 7:
        raise ValueError("не нашёлся поисковый квадрат (полоса %d точек)" % run)

    module = run / 7.0
    size = int(round(width / module))

    # Сторона кода — это 17 + 4×версия, то есть всегда 21, 25, 29…
    if size < 21 or (size - 21) % 4 != 0:
        # Бывает, что край снимка срезан на точку-другую: пробуем ближайший
        # допустимый размер.
        size = min((s for s in range(21, 101, 4)), key=lambda s: abs(s - size))

    version = (size - 17) // 4

    matrix = []
    for row in range(size):
        line = []
        for column in range(size):
            # Берём точку в середине модуля — так не важно, что края
            # размыты сглаживанием.
            px = int(x0 + (column + 0.5) * width / size)
            py = int(y0 + (row + 0.5) * height / size)
            px = min(max(px, 0), x1)
            py = min(max(py, 0), y1)
            line.append(1 if luminance(px, py) < threshold else 0)
        matrix.append(line)

    return matrix, size, version


def function_map(size, version):
    """Где лежат служебные модули: по ним данные не читаются."""
    reserved = [[False] * size for _ in range(size)]

    def fill(row, column, height, width):
        for r in range(row, row + height):
            for c in range(column, column + width):
                if 0 <= r < size and 0 <= c < size:
                    reserved[r][c] = True

    # Поисковые квадраты с отбивкой и полосами сведений о формате.
    fill(0, 0, 9, 9)
    fill(0, size - 8, 9, 8)
    fill(size - 8, 0, 8, 9)

    # Полосы синхронизации.
    for i in range(size):
        reserved[6][i] = True
        reserved[i][6] = True

    # Выравнивающие квадраты — везде, кроме углов с поисковыми.
    centers = ALIGNMENT.get(version, [])
    for row in centers:
        for column in centers:
            corner = ((row == 6 and column == 6)
                      or (row == 6 and column == size - 7)
                      or (row == size - 7 and column == 6))
            if not corner:
                fill(row - 2, column - 2, 5, 5)

    # Сведения о версии — с седьмой.
    if version >= 7:
        fill(0, size - 11, 6, 3)
        fill(size - 11, 0, 3, 6)

    return reserved


def read_format(matrix, size):
    """
    Сведения о формате: уровень коррекции и номер маски.

    Записаны дважды и защищены кодом BCH. Читаем обе копии и берём ту,
    у которой меньше расхождение с ближайшим правильным словом, — тот же
    приём, что у настоящих сканеров.
    """
    first = []
    for i in range(6):
        first.append(matrix[i][8])
    first.append(matrix[7][8])
    first.append(matrix[8][8])
    first.append(matrix[8][7])
    for i in range(9, 15):
        first.append(matrix[8][14 - i])

    second = []
    for i in range(8):
        second.append(matrix[8][size - 1 - i])
    for i in range(8, 15):
        second.append(matrix[size - 15 + i][8])

    def value(bits):
        result = 0
        for i, bit in enumerate(bits):
            result |= bit << i
        return result

    best = None

    for bits in (value(first), value(second)):
        for ecc in range(4):
            for mask in range(8):
                data = ecc << 3 | mask
                remainder = data
                for _ in range(10):
                    remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537)
                candidate = ((data << 10) | remainder) ^ 0x5412

                distance = bin(candidate ^ bits).count("1")
                if best is None or distance < best[0]:
                    best = (distance, ecc, mask)

    distance, ecc, mask = best
    if distance > 3:
        raise ValueError("сведения о формате не читаются")

    return ecc, mask, distance


def mask_bit(mask, row, column):
    if mask == 0: return (row + column) % 2 == 0
    if mask == 1: return row % 2 == 0
    if mask == 2: return column % 3 == 0
    if mask == 3: return (row + column) % 3 == 0
    if mask == 4: return (column // 3 + row // 2) % 2 == 0
    if mask == 5: return (row * column) % 2 + (row * column) % 3 == 0
    if mask == 6: return ((row * column) % 2 + (row * column) % 3) % 2 == 0
    return ((row + column) % 2 + (row * column) % 3) % 2 == 0


def read_codewords(matrix, size, version, mask):
    """Снимает байты змейкой — в том же порядке, в каком их клали."""
    reserved = function_map(size, version)

    bits = []
    right = size - 1
    while right >= 1:
        if right == 6:
            right = 5
        for vertical in range(size):
            for j in range(2):
                column = right - j
                upward = ((right + 1) & 2) == 0
                row = size - 1 - vertical if upward else vertical

                if reserved[row][column]:
                    continue

                bit = matrix[row][column]
                if mask_bit(mask, row, column):
                    bit ^= 1
                bits.append(bit)
        right -= 2

    codewords = []
    for i in range(0, len(bits) - 7, 8):
        value = 0
        for j in range(8):
            value = (value << 1) | bits[i + j]
        codewords.append(value)

    return codewords


# --- код Рида — Соломона ----------------------------------------------------

EXP = [0] * 512
LOG = [0] * 256

def _init_tables():
    x = 1
    for i in range(255):
        EXP[i] = x
        LOG[x] = i
        x <<= 1
        if x & 0x100:
            x ^= 0x11D
    for i in range(255, 512):
        EXP[i] = EXP[i - 255]

_init_tables()


def mul(a, b):
    if a == 0 or b == 0:
        return 0
    return EXP[LOG[a] + LOG[b]]


def div(a, b):
    if b == 0:
        raise ZeroDivisionError
    if a == 0:
        return 0
    return EXP[(LOG[a] - LOG[b]) % 255]


def poly_eval(poly, x):
    result = 0
    for coefficient in poly:
        result = mul(result, x) ^ coefficient
    return result


def correct(block, ec_count):
    """
    Исправляет ошибки в блоке. Возвращает исправленные данные или None.

    Без этого шага код с логотипом посередине не прочитать вовсе: логотип
    закрывает несколько десятков байт, и ровно на это коррекция и рассчитана.
    """
    syndromes = [poly_eval(block, EXP[i]) for i in range(ec_count)]

    if not any(syndromes):
        return block[:len(block) - ec_count]

    # Берлекэмп — Мэсси: ищем многочлен положений ошибок.
    #
    # Многочлены здесь записаны от старшего коэффициента к младшему,
    # поэтому складываются они по правому краю — за этим и нужны два
    # маленьких помощника ниже.
    def scale(poly, factor):
        return [mul(c, factor) for c in poly]

    def add(left, right):
        length = max(len(left), len(right))
        result = [0] * length
        for i, c in enumerate(left):
            result[length - len(left) + i] ^= c
        for i, c in enumerate(right):
            result[length - len(right) + i] ^= c
        return result

    locator = [1]
    old = [1]

    for i in range(ec_count):
        delta = syndromes[i]
        for j in range(1, len(locator)):
            delta ^= mul(locator[len(locator) - 1 - j], syndromes[i - j])

        old = old + [0]

        if delta != 0:
            if len(old) > len(locator):
                new = scale(old, delta)
                old = scale(locator, div(1, delta))
                locator = new

            # Прибавлять надо в обоих случаях, а не только когда длина
            # не поменялась: на этом первая версия и не работала —
            # многочлен положений получался почти верным, и ошибки
            # «исправлялись» в мусор.
            locator = add(locator, scale(old, delta))

    errors = len(locator) - 1
    if errors == 0 or errors * 2 > ec_count:
        return None

    # Поиск Чиена: корни Λ — это обратные значения α^i, где i — положение
    # ошибки, считая от конца блока. Здесь и дальше i остаётся степенью α,
    # а в номер слова превращается только при записи: перепутать эти два
    # числа — самая лёгкая ошибка во всём разборе.
    powers = []
    for i in range(len(block)):
        if poly_eval(locator, EXP[(255 - i) % 255]) == 0:
            powers.append(i)

    if len(powers) != errors:
        return None

    # Ω(x) = [S(x)·Λ(x)] mod x^e — многочлен величин ошибок.
    omega = [0] * ec_count
    for i in range(ec_count):
        value = 0
        for j in range(len(locator)):
            if i - j >= 0:
                value ^= mul(locator[len(locator) - 1 - j], syndromes[i - j])
        omega[ec_count - 1 - i] = value

    # Производная Λ в поле характеристики два: остаются только нечётные
    # степени, и получившийся многочлен считается от x².
    derivative = []
    for index, coefficient in enumerate(locator):
        if (len(locator) - 1 - index) % 2 == 1:
            derivative.append(coefficient)

    if not derivative:
        return None

    result = list(block)

    for power in powers:
        x = EXP[power % 255]
        inverse = EXP[(255 - power) % 255]

        numerator = poly_eval(omega, inverse)
        denominator = poly_eval(derivative, mul(inverse, inverse))

        if denominator == 0:
            return None

        # Корни образующего многочлена начинаются с α⁰, поэтому величина
        # домножается на само X.
        magnitude = mul(x, div(numerator, denominator))

        index = len(block) - 1 - power
        if index < 0:
            return None

        result[index] ^= magnitude

    # Проверяем: после правки остатков быть не должно.
    if any(poly_eval(result, EXP[i]) for i in range(ec_count)):
        return None

    return result[:len(result) - ec_count]


def deinterleave(codewords, blocks, ec_count):
    """Разбирает чередование обратно: сначала данные блоков, потом коррекция."""
    total = len(codewords)
    data_total = total - blocks * ec_count

    if data_total < blocks:
        return None

    short = data_total // blocks
    longer = data_total % blocks          # столько блоков длиннее на одно слово

    sizes = [short + (1 if i >= blocks - longer else 0) for i in range(blocks)]

    data = [[] for _ in range(blocks)]
    position = 0

    for i in range(max(sizes)):
        for b in range(blocks):
            if i < sizes[b]:
                data[b].append(codewords[position])
                position += 1

    ec = [[] for _ in range(blocks)]
    for i in range(ec_count):
        for b in range(blocks):
            if position >= total:
                return None
            ec[b].append(codewords[position])
            position += 1

    return [data[b] + ec[b] for b in range(blocks)]


ALPHANUMERIC = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:"


def parse_bits(data, version):
    """Разбор потока: указатель режима, длина, содержимое."""
    bits = []
    for byte in data:
        for i in range(7, -1, -1):
            bits.append((byte >> i) & 1)

    def take(count):
        nonlocal bits
        if len(bits) < count:
            raise ValueError("поток кончился")
        value = 0
        for _ in range(count):
            value = (value << 1) | bits.pop(0)
        return value

    out = bytearray()
    text = ""

    while len(bits) >= 4:
        mode = take(4)

        if mode == 0:                      # конец
            break

        if mode == 4:                      # байты
            length = take(8 if version < 10 else 16)
            for _ in range(length):
                out.append(take(8))

        elif mode == 1:                    # цифры
            length = take(10 if version < 10 else 12)
            while length >= 3:
                text += "%03d" % take(10)
                length -= 3
            if length == 2:
                text += "%02d" % take(7)
            elif length == 1:
                text += "%d" % take(4)

        elif mode == 2:                    # буквы и цифры
            length = take(9 if version < 10 else 11)
            while length >= 2:
                pair = take(11)
                text += ALPHANUMERIC[pair // 45] + ALPHANUMERIC[pair % 45]
                length -= 2
            if length == 1:
                text += ALPHANUMERIC[take(6)]

        elif mode == 7:                    # ECI — просто пропускаем указатель
            first = take(8)
            if first & 0x80:
                take(8 if first & 0x40 else 16)

        else:
            break

    if out:
        return out.decode("utf-8", "replace")
    return text


def sample_grid(luminance, width, height, x0, y0, unit, size, threshold=128):
    """Снимает решётку по найденной сетке, беря точку в середине модуля."""
    matrix = []

    for row in range(size):
        line = []
        for column in range(size):
            px = min(max(int(round(x0 + (column + 0.5) * unit)), 0), width - 1)
            py = min(max(int(round(y0 + (row + 0.5) * unit)), 0), height - 1)
            line.append(1 if luminance(px, py) < threshold else 0)
        matrix.append(line)

    return matrix


def grid_score(matrix, size):
    """
    Насколько снятая решётка похожа на QR-код.

    Смотрим на то, что в любом коде одинаково: три мишени по углам и полосы
    синхронизации между ними — чередование через модуль. Если сетка съехала
    хоть на полмодуля, полосы перестают чередоваться, и это видно сразу.

    Пригодность этой оценки в том, что она не зависит от данных: подогнать
    по ней сетку можно, ещё ничего не прочитав.
    """
    good = 0
    total = 0

    for i in range(8, size - 8):
        total += 2
        if matrix[6][i] == (1 if i % 2 == 0 else 0):
            good += 1
        if matrix[i][6] == (1 if i % 2 == 0 else 0):
            good += 1

    for row0, column0 in ((0, 0), (0, size - 7), (size - 7, 0)):
        for dr in range(7):
            for dc in range(7):
                expected = 1 if (dr in (0, 6) or dc in (0, 6)
                                 or (2 <= dr <= 4 and 2 <= dc <= 4)) else 0
                total += 1
                if matrix[row0 + dr][column0 + dc] == expected:
                    good += 1

    return good / float(total) if total else 0.0


def fit_grid(luminance, width, height, x0, y0, unit, size):
    """
    Подгоняет начало и шаг решётки.

    Мишени дают шаг с точностью до сотых, но на сорока модулях даже сотая
    накапливается в половину модуля к дальнему краю — и дальний край
    читается неверно. Поэтому вокруг найденного значения перебирается
    небольшая окрестность, и берётся то, при котором служебные части кода
    совпадают с положенными точнее всего.
    """
    best = None

    for unit_shift in (-0.06, -0.04, -0.02, -0.01, 0.0, 0.01, 0.02, 0.04, 0.06):
        candidate_unit = unit + unit_shift
        if candidate_unit <= 0.5:
            continue

        for dx in (-0.5, -0.25, 0.0, 0.25, 0.5):
            for dy in (-0.5, -0.25, 0.0, 0.25, 0.5):
                cx = x0 + dx * candidate_unit
                cy = y0 + dy * candidate_unit

                matrix = sample_grid(luminance, width, height,
                                     cx, cy, candidate_unit, size)
                score = grid_score(matrix, size)

                if best is None or score > best[0]:
                    best = (score, matrix, cx, cy, candidate_unit)

    return best


def decode(path, box=None, verbose=True):
    width, height, luminance = read_png(path)

    matrix = None

    if box is None:
        # Сначала по мишеням: так код находится и на тёмном фоне, и когда
        # вокруг него на снимке есть что-то ещё.
        grid = grid_from_finders(find_finders(width, height, luminance))

        if grid is not None:
            x0, y0, unit, size = grid
            version = (size - 17) // 4

            score, matrix, x0, y0, unit = fit_grid(luminance, width, height,
                                                   x0, y0, unit, size)

            if verbose:
                print("мишени найдены: модуль %.2f точки, служебные части "
                      "совпали на %.0f%%" % (unit, score * 100))

            if score < 0.9:
                matrix = None          # сетка не села — пробуем по рамке

        if matrix is None:
            box = find_box(width, height, luminance)

    if matrix is None:
        matrix, size, version = read_matrix(luminance, box)

    if verbose:
        print("картинка %dx%d, код %dx%d модулей — версия %d"
              % (width, height, size, size, version))

    ecc, mask, distance = read_format(matrix, size)

    if verbose:
        print("уровень коррекции %s, маска %d%s"
              % (ECC_NAMES[ecc], mask,
                 "" if distance == 0 else " (в сведениях о формате %d ошибок)" % distance))

    codewords = read_codewords(matrix, size, version, mask)
    total = TOTAL_CODEWORDS.get(version, len(codewords))
    codewords = codewords[:total]

    # Разбиение на блоки в стандарте задано таблицей на четыре сотни строк.
    # Вместо неё перебираем правдоподобные разбиения — но выбираем не первое
    # сошедшееся, а лучшее.
    #
    # Так приходится делать потому, что неверное разбиение тоже иногда
    # «сходится»: коррекция находит какое-то решение, и на выходе получается
    # строка из случайных байт. Отличить её от настоящей просто — настоящая
    # состоит из читаемых знаков, — и это единственная проверка, которая
    # здесь и нужна.
    best = None

    for blocks in range(1, 21):
        for ec_count in range(7, 31):
            if blocks * ec_count >= total:
                continue
            if (total - blocks * ec_count) < blocks:
                continue

            split = deinterleave(codewords, blocks, ec_count)
            if split is None:
                continue

            corrected = []
            for block in split:
                fixed = correct(block, ec_count)
                if fixed is None:
                    break
                corrected += fixed
            else:
                try:
                    text = parse_bits(corrected, version)
                except ValueError:
                    continue

                if not text:
                    continue

                readable = sum(1 for ch in text
                               if ch == "\n" or ch == "\t" or 0x20 <= ord(ch) < 0xFFFD)
                score = readable / float(len(text))

                if best is None or score > best[0]:
                    best = (score, text, blocks, ec_count)

    if best is None:
        raise ValueError("код не разобрался — проверьте вырезку (--box)")

    score, text, blocks, ec_count = best

    if score < 0.9:
        raise ValueError("разобралось только в мусор — видимо, код снят неровно")

    if verbose:
        print("разбиение: %d блок(ов) по %d слов коррекции" % (blocks, ec_count))

    return text


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("image")
    parser.add_argument("--box", help="x0,y0,x1,y1 — вырезка с кодом")
    parser.add_argument("--quiet", action="store_true")
    options = parser.parse_args()

    box = None
    if options.box:
        box = tuple(int(v) for v in options.box.split(","))

    try:
        text = decode(options.image, box, verbose=not options.quiet)
    except Exception as error:
        print("НЕ ПРОЧИТАЛОСЬ: %s" % error)
        return 1

    if not options.quiet:
        print()
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
