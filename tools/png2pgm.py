#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Переводит PNG в полутоновый PGM — тот вид, в каком кадр приходит с камеры.

    python3 tools/png2pgm.py снимок.png кадр.pgm

Нужен только для проверок: tools/qr-decode-test.c читает PGM, потому что
разбирать PNG в проверочной обвязке незачем — этим занят сам питон,
и код разбора у него уже есть (tools/qr-decode.py).
"""

import importlib.util
import os
import sys


def load_decoder():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "qr-decode.py")
    spec = importlib.util.spec_from_file_location("qr_decode", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def main():
    if len(sys.argv) < 3:
        print("укажите входной PNG и выходной PGM")
        return 2

    decoder = load_decoder()
    width, height, luminance = decoder.read_png(sys.argv[1])

    with open(sys.argv[2], "wb") as out:
        out.write(("P5\n%d %d\n255\n" % (width, height)).encode("ascii"))

        row = bytearray(width)
        for y in range(height):
            for x in range(width):
                row[x] = luminance(x, y)
            out.write(bytes(row))

    print("%s: %dx%d" % (sys.argv[2], width, height))
    return 0


if __name__ == "__main__":
    sys.exit(main())
