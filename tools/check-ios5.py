#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Ищет в исходниках то, чего нет на iOS 5.

    python3 tools/check-ios5.py

Зачем. Собирается приложение набором SDK 9.3, и компилятор охотно пропускает
всё, что появилось позже нижней границы: у него нет причин ругаться —
в заголовках эти методы есть. На устройстве же выходит одно из двух:

  * «unrecognized selector» при первом обращении — например, у подстрочной
    записи `dict[key]`, за которой стоит метод из iOS 6;
  * пустой экран без единой записи в журнале — например, у UICollectionView,
    класса которого на iOS 5 просто нет.

Проверка грубая, по тексту, и о том, чего она не видит, написано ниже
у каждого правила. Но всё, что она видит, — настоящие ошибки: ни одного
из перечисленных имён в рабочем коде быть не должно.

Возвращает 1, если что-то нашлось, — годится для проверки перед сборкой.
"""

import os
import re
import sys

# Имя → (с какой версии, чем заменить).
#
# Список не полон и полным быть не может: это не замена чтению документации,
# а страховка от того, что уже случалось.
FORBIDDEN = {
    "UICollectionView":       ("iOS 6", "сетка собирается руками из ячеек таблицы"),
    "UICollectionViewCell":   ("iOS 6", "то же"),
    "UIRefreshControl":       ("iOS 6", "протяжка для обновления своя, в VKListViewController"),
    "NSLayoutConstraint":     ("iOS 6", "раскладка на фреймах и autoresizingMask"),
    "UIAlertController":      ("iOS 8", "UIAlertView"),
    "UIActivityViewController": ("iOS 6", "своё окно с действиями"),
    "NSURLSession":           ("iOS 7", "свой HTTP поверх VKTls — см. VKHttp"),
    "NSUUID":                 ("iOS 6", "случайные байты через arc4random"),
    "NSByteCountFormatter":   ("iOS 6", "VKFormatBytes"),
    "UIStackView":            ("iOS 9", "фреймы"),
    "UIVisualEffectView":     ("iOS 8", "однотонная подложка"),
    "boundingRectWithSize":   ("iOS 7", "sizeWithFont:constrainedToSize:lineBreakMode:"),
    "stringByAddingPercentEncodingWithAllowedCharacters":
                              ("iOS 7", "CFURLCreateStringByAddingPercentEscapes, см. VKHttp"),
    "stringByRemovingPercentEncoding": ("iOS 7", "CFURLCreateStringByReplacingPercentEscapes"),
    "imageWithRenderingMode": ("iOS 7", "перерисовать значок нужным цветом, см. VKIcons"),
    # Именно свойство, а не любое упоминание слова: у нас есть свой сборщик
    # размеченного текста для CoreText (VKLinkedTextView), и его имя
    # проверка принимала за это свойство.
    ".attributedText":        ("iOS 6", "обычный текст; разметка рисуется сама"),
    "setAttributedText":      ("iOS 6", "обычный текст; разметка рисуется сама"),
    "NSTextAttachment":       ("iOS 7", "картинка отдельным видом"),
    "setAllowsEditing":       ("iOS 6", "не нужно"),
    "objectForKeyedSubscript": ("iOS 6", "objectForKey:"),
    "setObject:forKeyedSubscript": ("iOS 6", "setObject:forKey:"),
    "objectAtIndexedSubscript": ("iOS 6", "objectAtIndex:"),
}

# Литерал словаря. Под ним лежит dictionaryWithObjects:forKeys:count: —
# метод из iOS 6. Литералы массива (@[…]) и числа (@1) при этом можно:
# под ними методы, живущие с iOS 2.
DICTIONARY_LITERAL = re.compile(r"@\{")

# Подстрочная запись с объектным ключом: dict[@"ключ"] или array[@2].
#
# Обычное индексирование языка C (VKMonthsShort[month]) сюда не попадает
# намеренно — оно ни во что не превращается и работает везде. Поэтому
# ищется только та запись, объектность которой видна по самому тексту.
OBJECT_SUBSCRIPT = re.compile(r"\w\s*\[\s*@")

def check_file(path):
    problems = []

    with open(path, "r", encoding="utf-8") as handle:
        lines = handle.readlines()

    for number, line in enumerate(lines, 1):
        # Строка целиком в комментарии — там имена упоминаются как раз
        # затем, чтобы объяснить, почему их нет в коде.
        stripped = line.strip()
        if stripped.startswith(("//", "*", "/*", "#")):
            continue

        for name, (since, replacement) in FORBIDDEN.items():
            if name in line:
                problems.append((number, "%s — это %s; вместо него %s"
                                 % (name, since, replacement)))

        if DICTIONARY_LITERAL.search(line):
            problems.append((number, "литерал словаря @{…} — это iOS 6; "
                                     "соберите словарь методами"))

        if OBJECT_SUBSCRIPT.search(line):
            problems.append((number, "подстрочная запись с объектом — это iOS 6; "
                                     "objectForKey: или objectAtIndex:"))

    return problems


def main():
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "src")
    total = 0

    for folder, _, files in os.walk(root):
        for name in sorted(files):
            if not name.endswith((".m", ".h")):
                continue

            path = os.path.join(folder, name)
            problems = check_file(path)

            if not problems:
                continue

            relative = os.path.relpath(path, os.path.dirname(root))
            for number, text in problems:
                print("%s:%d: %s" % (relative, number, text))
                total += 1

    if total == 0:
        print("Ничего из будущего не нашлось — можно собирать.")
        return 0

    print()
    print("Всего находок: %d" % total)
    return 1


if __name__ == "__main__":
    sys.exit(main())
