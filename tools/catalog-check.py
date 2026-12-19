#!/usr/bin/env python3
"""Проверка разбора каталога видео — того же, что делает
src/UI/VKVideoSectionViewController.m.

Здесь проверяется ровно то, на чём разбор уже один раз споткнулся:
как называются блоки раздела.

Своих заголовков у блоков в ответе нет ни у одного — `layout` это вид
раскладки (`{"name": "large_list"}`), а не имя. Имя есть только у раздела
целиком, и оно уже стоит в полосе сверху. Поэтому блок получает заголовок
только тогда, когда мы узнаём его адрес; всё прочее идёт без заголовка.

Раньше правило было записано так, что `rangeOfString:` спрашивали
у пустого адреса, а сообщение к nil возвращает обнулённый NSRange —
и «История просмотров» оказывалась заголовком каждого безымянного блока
в любой категории. Именно это здесь и ловится.

    python3 tools/catalog-check.py [дамп.har ...]
"""

import base64
import json
import sys

# Те же правила, что в titleOf: — и в том же порядке.
NAMES = [
    ("/history",   "История просмотра"),
    ("/bookmarks", "Смотреть позже"),
    ("/liked",     "Мне понравилось"),
    ("/albums",    "Мои плейлисты"),
    ("/uploaded",  "Загруженные"),
    ("/added",     "Добавленные"),
]


def title_of(block):
    """То же, что titleOf: в VKVideoSectionViewController.m."""
    layout = block.get("layout") or {}
    if layout.get("title"):
        return layout["title"]

    url = block.get("url") or ""
    if not url:
        return None

    for mark, name in NAMES:
        if mark in url:
            return name

    return None


def sections(path):
    with open(path, encoding="utf-8") as source:
        har = json.load(source)

    for entry in har["log"]["entries"]:
        if "/method/catalog.getSection" not in entry["request"]["url"]:
            continue

        content = entry["response"]["content"]
        text = content.get("text", "")
        if content.get("encoding") == "base64":
            text = base64.b64decode(text).decode("utf-8", "replace")

        try:
            body = json.loads(text).get("response") or {}
        except ValueError:
            continue

        section = body.get("section") or {}
        if section:
            yield section


def main(paths):
    total = 0
    named = 0
    blocks = 0
    titled_blocks = 0
    invented = []
    lines = []

    for path in paths:
        try:
            found = list(sections(path))
        except (OSError, ValueError) as trouble:
            print("%s: %s" % (path, trouble))
            continue

        for section in found:
            total += 1
            if section.get("title"):
                named += 1

            headers = []
            last = None

            for block in section.get("blocks", []):
                blocks += 1

                title = title_of(block)
                if title is None:
                    continue

                titled_blocks += 1

                # Заголовок у блока без адреса — та самая выдумка.
                if not (block.get("url") or "") and not (block.get("layout") or {}).get("title"):
                    invented.append((section.get("title"), title))

                if title != last and title != section.get("title"):
                    headers.append(title)
                    last = title

            lines.append((section.get("title") or "(без имени)",
                          len(section.get("blocks", [])), headers))

    if total == 0:
        print("ответов catalog.getSection в дампе не нашлось")
        return 0

    print("разделов: %d, из них названных сервером: %d" % (total, named))
    print("блоков: %d, из них с заголовком у нас: %d" % (blocks, titled_blocks))
    print()
    print("%-24s %7s  %s" % ("раздел", "блоков", "заголовки внутри"))

    for name, count, headers in lines:
        print("%-24s %7d  %s" % (name[:24], count,
                                 ", ".join(headers) if headers else "—"))

    if invented:
        print()
        print("заголовок взялся ниоткуда (у блока нет ни имени, ни адреса):")
        for section, title in invented[:10]:
            print("  раздел %-22s → «%s»" % (section, title))
        return 1

    print()
    print("ни одного придуманного заголовка: блок без адреса остаётся без имени")
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s дамп.har [дамп.har ...]\n"
                 "дамп — запись трафика клиента ВКонтакте (HAR), см. tools/README.md"
                 % sys.argv[0])
    sys.exit(main(sys.argv[1:]))
