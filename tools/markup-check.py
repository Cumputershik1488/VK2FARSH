#!/usr/bin/env python3
"""Проверка разбора разметки в текстах — того же, что делает
VKFormatPlainText в src/Core/Util/VKFormat.m.

В текстах ВКонтакте встречается разметка в квадратных скобках, и видов
её оказалось два:

    [id310674350|Илья]                          — две части, подпись вторая
    [#alias|vk.cc/d1NmrA|https://vk.cc/d1NmrA]  — три, и адрес последний

Вторую мы не знали. Правило «взять всё после первой палки» выдавало
из неё «vk.cc/d1NmrA|https://vk.cc/d1NmrA» — адрес, палка и снова адрес,
слипшиеся в одну строку; в ленте это выглядело как «vk.cc/d1NmrAlhttps://
vk.cc/d1NmrA», потому что палка на экране неотличима от буквы «l».

Здесь то же правило прогоняется по настоящим текстам из дампов:
что было, что стало и не осталось ли в выводе палок и скобок.

    python3 tools/markup-check.py [дамп.har ...]
"""

import base64
import json
import sys


def plain(text):
    """То же, что VKFormatPlainText в VKFormat.m."""
    if not text or "[" not in text:
        return text

    result = []
    position = 0

    while position < len(text):
        open_at = text.find("[", position)

        if open_at < 0:
            result.append(text[position:])
            break

        result.append(text[position:open_at])
        close_at = text.find("]", open_at + 1)

        if close_at < 0:
            result.append(text[open_at + 1:])
            break

        body = text[open_at + 1:close_at]
        parts = body.split("|")

        if len(parts) >= 3 and parts[0].startswith("#"):
            result.append(parts[-1])
        elif len(parts) >= 2:
            result.append(body[body.find("|") + 1:])
        else:
            result.append("[%s]" % body)

        position = close_at + 1

    return "".join(result)


def texts(path):
    """Все поля text из ответов дампа."""
    with open(path, encoding="utf-8") as source:
        har = json.load(source)

    def walk(node, found):
        if isinstance(node, dict):
            for key, value in node.items():
                if key == "text" and isinstance(value, str):
                    found.append(value)
                else:
                    walk(value, found)
        elif isinstance(node, list):
            for item in node:
                walk(item, found)

    for entry in har["log"]["entries"]:
        content = entry["response"]["content"]
        body = content.get("text", "")

        if content.get("encoding") == "base64":
            try:
                body = base64.b64decode(body).decode("utf-8", "replace")
            except ValueError:
                continue

        if "[" not in body:
            continue

        try:
            answer = json.loads(body)
        except ValueError:
            continue

        found = []
        walk(answer, found)

        for value in found:
            yield value


def main(paths):
    total = 0
    marked = 0
    aliases = 0
    leftovers = []
    samples = []

    for path in paths:
        try:
            for text in texts(path):
                total += 1
                if "[" not in text:
                    continue

                marked += 1
                clean = plain(text)

                if "[#alias" in text:
                    aliases += 1
                    if len(samples) < 5:
                        samples.append((text, clean))

                # Палка сама по себе ни о чём не говорит: она попадается
                # и в обычном тексте («Люблю тебя, моя принцесса | What's
                # Wrong Again»). А вот палка перед адресом или остаток
                # «[#» — это и есть неразобранная разметка.
                if "[#" in clean or "|http" in clean or "|vk." in clean:
                    leftovers.append((text, clean))
        except (OSError, ValueError) as trouble:
            print("%s: %s" % (path, trouble))

    if total == 0:
        print("текстов в дампах не нашлось")
        return 0

    print("текстов: %d, из них с разметкой: %d (трёхчастных: %d)"
          % (total, marked, aliases))

    for before, after in samples:
        print()
        print("  было:  %s" % before[:110].replace("\n", " "))
        print("  стало: %s" % after[:110].replace("\n", " "))

    if leftovers:
        print()
        print("в выводе осталась палка — разметку не разобрали:")
        for before, after in leftovers[:5]:
            print("  было:  %s" % before[:110].replace("\n", " "))
            print("  стало: %s" % after[:110].replace("\n", " "))
        return 1

    print()
    print("вся разметка разобралась, палок и скобок в выводе не осталось")
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s дамп.har [дамп.har ...]\n"
                 "дамп — запись трафика клиента ВКонтакте (HAR), см. tools/README.md"
                 % sys.argv[0])
    sys.exit(main(sys.argv[1:]))
