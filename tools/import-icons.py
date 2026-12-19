#!/usr/bin/env python3
"""Перенос значков из VK_4_12 — клиента под Windows Phone 8.1.

Значки там белые глифы на прозрачном фоне (обычное дело для Windows
Phone), в четырёх плотностях. Берём самую крупную (1080p) и кладём
в Resources/icons под нашими именами: VKIcons использует их как маску
и красит в нужный цвет на месте, поэтому одного файла хватает и для
светлого значка на синей шторке, и для серого под записью.

Свои, нарисованные кодом, остаются для тех имён, которых в наборе нет
(«назад», «обновить», значки Android и Apple).

    python3 tools/import-icons.py [путь к VK_4_12]
"""

import os
import shutil
import struct
import sys

# наше имя → файл в наборе (без «-1080p.png»)
ICONS = {
    "menu":        "Menu32px",
    "search":      "Search32px",
    "more":        "MoreHorizontal32px",
    "news":        "MainMenu/News32px",
    "bell":        "MainMenu/Notifications32px",
    "envelope":    "MainMenu/Messages32px",
    "people":      "MainMenu/Friends32px",
    "group":       "MainMenu/Communities32px",
    "camera":      "MainMenu/Photos32px",
    "film":        "MainMenu/Videos32px",
    "note":        "MainMenu/Audios32px",
    "gear":        "MainMenu/Settings32px",
    "person":      "User32px",
    "doc":         "AttachmentsDocument",
    "link":        "AttachmentsLink",
    "poll":        "AttachmentsPoll",
    "place":       "AttachmentPlace",
    "attach":      "Attach32px",
    "send":        "Send32px",
    "mic":         "VoiceMessage32px",
    "smile":       "Smile32px",
    "comment":     "newscomments",
    "repost":      "newsshare",
    "like":        "newslikes",
    "play":        "Play36px",
    "pause":       "Pause36px",
    "plus":        "Add32px",
    "check":       "Check32px",
    "close":       "Close32px",
    "edit":        "Edit32px",
    "gift":        "Gift32px",
    "bookmark":    "MainMenu/Bookmarks32px",
    "games":       "MainMenu/Games32px",
    "videoplay":   "VideoBigPlay",
    "online":      "onlinemark",
    "onlinemobile": "onlinemobilemark",

    # Плеер — из той же папки, что и остальной набор нового оформления.
    "player_play":     "New/MusicTransportPlay",
    "player_pause":    "New/MusicTransportPause",
    "player_next":     "New/MusicTransportNext",
    "player_previous": "New/MusicTransportPrev",
    "player_shuffle":  "New/MusicControlsShuffle",
    "player_repeat":   "New/MusicControlsRepeat",
    "player_lyrics":   "New/MusicControlsSongText",
    "player_add":      "New/MusicControlsAdd",
    "player_cached":   "New/MusicCached",
}


def size_of(path):
    with open(path, "rb") as handle:
        head = handle.read(26)
    return struct.unpack(">II", head[16:24])


def main(source):
    resources = os.path.join(source, "VKClient.Common", "resources")
    target = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                          "Resources", "icons")

    if not os.path.isdir(resources):
        raise SystemExit("не нашёл %s" % resources)

    os.makedirs(target, exist_ok=True)

    taken = 0
    missing = []

    for name, origin in sorted(ICONS.items()):
        found = None

        for suffix in ("-1080p.png", "-WXGA.png", "-720p.png", ".png"):
            candidate = os.path.join(resources, origin.replace("/", os.sep) + suffix)
            if os.path.exists(candidate):
                found = candidate
                break

        if found is None:
            missing.append(name)
            continue

        destination = os.path.join(target, name + ".png")
        shutil.copyfile(found, destination)

        width, height = size_of(destination)
        print("  %-14s <- %-28s %dx%d" % (name, os.path.basename(found), width, height))
        taken += 1

    print("перенесено: %d" % taken)
    if missing:
        print("не нашлось (останутся нарисованные): %s" % ", ".join(missing))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s папка-распакованного-клиента-для-WP" % sys.argv[0])
    main(sys.argv[1])
