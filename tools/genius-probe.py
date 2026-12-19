#!/usr/bin/env python3
"""Проба обложек на Genius — то, чем занимается src/Core/Media/VKCovers.m.

ВКонтакте отдаёт обложку только у тех записей, что лежат в альбоме; у
остального — ничего, и список музыки выглядит серым. Обложку в этом случае
ищем по исполнителю и названию на Genius: у него на каждую песню есть
картинка, а поиск отвечает без входа — с тем же ключом, что и приложение
Genius для Android (виден в дампе vkk1.har).

    python3 tools/genius-probe.py "Sting" "Englishman In New York"
"""

import json
import sys
import urllib.parse
import urllib.request

TOKEN = "ZTejoT_ojOEasIkT9WrMBhBQOz6eYKK5QULCMECmOhvwqjRZ6WbpamFe3geHnvp3"
AGENT = "Genius/5.20.2 (Android; Android 13; Google Pixel 4 XL)"


def search(query):
    # Путь и заголовки — ровно те, что в дампе: api.genius.com отвечает
    # отказом 403, если не назваться приложением для Android.
    url = ("https://api.genius.com/search/songs?q=" + urllib.parse.quote(query)
           + "&from_background=0&page=1")
    request = urllib.request.Request(url, headers={
        "Authorization": "Bearer " + TOKEN,
        "User-Agent": AGENT,
        "X-Genius-Android-Version": "5.20.2",
        "X-Genius-Logged-Out": "true",
        "X-Genius-App-Background-Request": "0",
    })

    with urllib.request.urlopen(request, timeout=20) as answer:
        return json.load(answer)


def main(artist, title):
    data = search("%s %s" % (artist, title))

    # /search/songs отвечает разделами, /search — сразу совпадениями.
    answer = data["response"]
    hits = answer.get("hits")
    if hits is None:
        hits = []
        for section in answer.get("sections", []):
            hits += section.get("hits", [])

    print("совпадений: %d" % len(hits))

    for hit in hits[:3]:
        song = hit["result"]
        print("  %s" % song.get("full_title"))
        print("    квадрат: %s" % song.get("song_art_image_thumbnail_url"))
        print("    большая: %s" % song.get("song_art_image_url"))


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "Sting",
         sys.argv[2] if len(sys.argv) > 2 else "Englishman In New York")
