#!/usr/bin/env python3
"""Проверка разбора вложений — того же, что делает src/Models/VKAttachment.m.

Вложений у ВКонтакте два десятка видов, и у каждого картинка лежит
по-своему: у фотографии это `sizes`, у видео — `image`, у обложки
подборки — `photo_600`, у товара — `thumb_photo`. Ошибка в одной ветке
видна только тогда, когда такая запись попадётся в ленте, — то есть
случайно и не сразу.

Здесь тот же порядок поиска, что в anyImageIn:forWidth:into:, прогоняется
по настоящим ответам из дампа Charles: сколько каких вложений, у скольких
нашлась картинка, у скольких — название. Пустая колонка «картинка»
у вида, который показывается крупно, означает поломку.

    python3 tools/attachments-check.py [дамп.har ...]
"""

import base64
import collections
import json
import sys

# Виды, у которых картинка обязана найтись всегда: без неё показывать
# нечего. У видео и ссылки её может не быть по делу — запись с
# ограничением, ссылка без обложки, — такие честно показываются строкой.
PICTURE_KINDS = {
    "photo", "sticker", "story", "narrative", "article",
    "album", "photo_album", "pretty_cards", "market", "market_album",
    "video_message",
}

# Ключи со строкой-адресом, по которым ищется картинка. Порядок тот же,
# что в разборе.
DIRECT_KEYS = ["photo_1200", "photo_800", "photo_604", "photo_600", "photo_586",
               "photo_300", "photo_270", "photo_200", "photo_135", "photo_130",
               "thumb_256", "thumb_photo", "src_big", "src", "url"]

LIST_KEYS = ["image", "images", "photo_sizes"]
NESTED_KEYS = ["photo", "thumb", "cover", "image", "preview", "first_frame"]

IMAGE_MARKS = [".jpg", ".jpeg", ".png", ".gif", ".webp",
               "userphoto", "userapi", "okcdn", "getvideopreview"]


def looks_like_image(address):
    lower = address.lower()
    return any(mark in lower for mark in IMAGE_MARKS)


def any_image(body, depth=0):
    """Тот же поиск картинки, что в VKAttachment."""
    if not isinstance(body, dict) or depth > 3:
        return None

    sizes = body.get("sizes")
    if isinstance(sizes, list) and sizes:
        for size in sizes:
            # Адрес называется то url, то src — см. разбор.
            if isinstance(size, dict) and (size.get("url") or size.get("src")):
                return size.get("url") or size.get("src")

    for key in LIST_KEYS:
        images = body.get(key)
        if not isinstance(images, list):
            continue
        for image in images:
            if isinstance(image, dict) and (image.get("url") or image.get("src")):
                return image.get("url") or image.get("src")

    for key in DIRECT_KEYS:
        value = body.get(key)
        if isinstance(value, str) and value.startswith("http"):
            if key == "url" and not looks_like_image(value):
                continue
            return value

    for key in NESTED_KEYS:
        found = any_image(body.get(key), depth + 1)
        if found:
            return found

    return None


def title_of(kind, body):
    for key in ("title", "name", "text", "artist", "question", "description"):
        value = body.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()

    if kind in ("audio_message", "call", "money_transfer", "story"):
        return "(подпись задаётся нами)"

    return None


def responses(path):
    with open(path, encoding="utf-8") as handle:
        dump = json.load(handle)

    for entry in dump["log"]["entries"]:
        content = entry["response"]["content"]
        text = content.get("text", "")

        if content.get("encoding") == "base64":
            try:
                text = base64.b64decode(text).decode("utf-8", "replace")
            except Exception:
                continue

        try:
            yield json.loads(text)
        except Exception:
            continue


def walk(node, seen):
    if isinstance(node, dict):
        items = node.get("attachments")
        if isinstance(items, list):
            for item in items:
                if isinstance(item, dict) and isinstance(item.get("type"), str):
                    seen.append(item)

        for value in node.values():
            walk(value, seen)

    elif isinstance(node, list):
        for value in node[:300]:
            walk(value, seen)


def main(paths):
    found = []

    for path in paths:
        for answer in responses(path):
            walk(answer, found)

    stats = collections.defaultdict(lambda: {"всего": 0, "картинка": 0, "подпись": 0})
    broken = []

    for item in found:
        kind = item["type"]
        body = item.get(kind)
        if not isinstance(body, dict):
            body = {}

        row = stats[kind]
        row["всего"] += 1

        image = any_image(body)
        if image:
            row["картинка"] += 1
        elif kind in PICTURE_KINDS:
            broken.append((kind, sorted(body.keys())[:12]))

        if title_of(kind, body):
            row["подпись"] += 1

    print("%-16s %6s %9s %8s" % ("вид", "всего", "картинка", "подпись"))
    for kind in sorted(stats, key=lambda k: -stats[k]["всего"]):
        row = stats[kind]
        print("%-16s %6d %9d %8d" % (kind, row["всего"], row["картинка"], row["подпись"]))

    if broken:
        print("\nпоказываются крупно, но картинки не нашлось:")
        for kind, keys in broken[:10]:
            print("  %-14s ключи: %s" % (kind, ", ".join(keys)))
        return 1

    print("\nу всех видов, которые показываются крупно, картинка нашлась")
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s дамп.har [дамп.har ...]\n"
                 "дамп — запись трафика клиента ВКонтакте (HAR), см. tools/README.md"
                 % sys.argv[0])
    sys.exit(main(sys.argv[1:]))
