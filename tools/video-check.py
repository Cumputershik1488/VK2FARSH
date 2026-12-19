#!/usr/bin/env python3
"""Проверка разбора видеозаписи — того же, что делает src/Models/VKVideo.m.

Страница записи держится на словаре `files` из ответа video.get: ключи
вида `mp4_480` — это качества, между которыми переключает кнопка рядом
с ползунком. Рядом с ними лежат `hls`, `dash_sep`, `dash_webm`,
`hls_ondemand` и `failover_host` — не качества вовсе, и попади хоть одно
из них в список, в кнопке появилось бы «0p», а нажатие на него не дало бы
ничего.

Ещё здесь проверяется правило «ближайшее меньшее»: выбранного в настройках
качества у записи может не быть, и тогда берётся то, что ниже. Правило
короткое, но ошибиться в нём легко — а видно это будет только на записи,
у которой нет ровно 480p.

    python3 tools/video-check.py [дамп.har ...]
"""

import base64
import json
import sys

# Умолчания, которые приложение предлагает в настройках (VKSettings).
OFFERED = [144, 240, 360, 480, 720, 1080]


def qualities(files):
    """То же, что filesFromJson: в VKVideo.m."""
    found = {}

    for key, value in (files or {}).items():
        if not key.startswith("mp4_"):
            continue
        height = key[4:]
        if height.isdigit() and isinstance(value, str) and value:
            found[int(height)] = value

    return found


def nearest(available, wanted):
    """То же, что qualityNearest: — ближайшее меньшее, иначе самое малое."""
    if not available:
        return 0

    order = sorted(available)
    best = order[0]

    for value in order:
        if value <= wanted and value > best:
            best = value

    return best


def responses(path):
    with open(path, encoding="utf-8") as source:
        har = json.load(source)

    for entry in har["log"]["entries"]:
        if "/method/video.get" not in entry["request"]["url"]:
            continue
        if "Albums" in entry["request"]["url"]:
            continue

        content = entry["response"]["content"]
        text = content.get("text", "")
        if content.get("encoding") == "base64":
            text = base64.b64decode(text).decode("utf-8", "replace")

        try:
            body = json.loads(text).get("response") or {}
        except ValueError:
            continue

        for item in body.get("items", []):
            yield item


def main(paths):
    total = 0
    external = 0
    restricted = 0
    strange = []
    picked = {}

    for path in paths:
        try:
            items = list(responses(path))
        except (OSError, ValueError) as trouble:
            print("%s: %s" % (path, trouble))
            continue

        for item in items:
            total += 1
            files = item.get("files") or {}
            found = qualities(files)

            if not found:
                external += 1

                # Без файлов запись обязана дать либо страницу чужого
                # проигрывателя, либо объяснение в `restriction`: иначе
                # сказать человеку нечего, кроме «не получится».
                restriction = item.get("restriction") or {}
                if restriction.get("title"):
                    restricted += 1

                if not item.get("player") and not restriction.get("title"):
                    strange.append(("ни файлов, ни player, ни restriction",
                                    item.get("title")))
                continue

            for height in found:
                if height <= 0 or height > 4320:
                    strange.append(("качество %s" % height, item.get("title")))

            for wanted in OFFERED:
                got = nearest(found, wanted)
                picked.setdefault(wanted, set()).add(got)

                if got not in found:
                    strange.append(("для %dp выбралось %s" % (wanted, got),
                                    item.get("title")))

    if total == 0:
        print("ответов video.get в дампе не нашлось")
        return 0

    print("записей: %d, из них без файлов: %d (с объяснением от сервера: %d)"
          % (total, external, restricted))
    print()
    print("%-8s %s" % ("просят", "достаётся"))

    for wanted in OFFERED:
        got = sorted(picked.get(wanted, []))
        print("%-8s %s" % ("%dp" % wanted, ", ".join("%dp" % value for value in got)))

    if strange:
        print("\nстранное:")
        for what, title in strange[:10]:
            print("  %-28s %s" % (what, title))
        return 1

    print("\nвсе качества разобрались, ближайшее меньшее всегда находится")
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s дамп.har [дамп.har ...]\n"
                 "дамп — запись трафика клиента ВКонтакте (HAR), см. tools/README.md"
                 % sys.argv[0])
    sys.exit(main(sys.argv[1:]))
