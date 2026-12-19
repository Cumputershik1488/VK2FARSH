#!/usr/bin/env python3
"""Проверка разбора HLS — того же, что делает src/Core/Media/VKHls.m.

Зачем отдельный скрипт. Собрать звук из плейлиста можно только на живом
потоке: ни один из шагов — расшифровка AES, разбор транспортного потока,
выемка кадров из порций PES — не проверяется глазами по коду, а ошибка
в любом даёт «похожие на музыку» байты, которые проигрыватель молча
не открывает. Ровно это и случилось на устройстве.

Здесь тот же порядок действий, что в VKHls.m, повторён построчно, а вдобавок
полученный поток проверяется на связность: кадры MP3 и AAC идут встык,
и если разбор сбился хоть на байт, цепочка рвётся на первом же кадре.

    python3 tools/hls-check.py <адрес плейлиста>
    python3 tools/hls-check.py            # проверочные потоки Apple
"""

import sys
import urllib.request
import urllib.parse

try:
    from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
    HAVE_CRYPTO = True
except ImportError:
    HAVE_CRYPTO = False

APPLE_PLAIN = ("https://devstreaming-cdn.apple.com/videos/streaming/examples/"
               "bipbop_4x3/gear0/prog_index.m3u8")
APPLE_CRYPTO = ("https://devstreaming-cdn.apple.com/videos/streaming/examples/"
                "bipbop_16x9/gear1/prog_index.m3u8")


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "VKAndroidApp/8.183"})
    with urllib.request.urlopen(request, timeout=20) as answer:
        return answer.read()


def attribute(name, line):
    """ИМЯ=значение или ИМЯ="значение" — как в VKHls attribute:from:."""
    found = line.find(name + "=")
    if found < 0:
        return None

    rest = line[found + len(name) + 1:]
    if rest.startswith('"'):
        rest = rest[1:]
        end = rest.find('"')
        return rest[:end] if end >= 0 else rest

    end = rest.find(",")
    return rest[:end] if end >= 0 else rest


def decrypt(data, key, iv):
    if not HAVE_CRYPTO:
        raise SystemExit("нет пакета cryptography: pip3 install cryptography")

    worker = Cipher(algorithms.AES(key), modes.CBC(iv)).decryptor()
    plain = worker.update(data) + worker.finalize()

    pad = plain[-1] if plain else 0
    if 1 <= pad <= 16 and plain[-pad:] == bytes([pad]) * pad:
        plain = plain[:-pad]

    return plain


def collect(url, limit=12):
    """Скачать куски плейлиста и склеить — шаг 1–3 из VKHls.h."""
    text = fetch(url).decode("utf-8", "replace")
    if not text.startswith("#EXTM3U"):
        raise SystemExit("это не плейлист")

    key = None
    vector = None
    encrypted = False
    sequence = 0
    taken = 0
    collected = bytearray()
    keys = {}

    for raw in text.split("\n"):
        line = raw.strip()
        if not line:
            continue

        if line.startswith("#EXT-X-MEDIA-SEQUENCE:"):
            sequence = int(line[22:])
            continue

        if line.startswith("#EXT-X-KEY:"):
            method = attribute("METHOD", line) or ""
            encrypted = "AES-128" in method
            key = vector = None

            if not encrypted:
                continue

            address = urllib.parse.urljoin(url, attribute("URI", line))
            if address not in keys:
                keys[address] = fetch(address)
            key = keys[address]

            raw_iv = attribute("IV", line)
            vector = bytes.fromhex(raw_iv[2:]) if raw_iv else None
            continue

        if line.startswith("#"):
            continue

        if taken >= limit:
            break

        segment = fetch(urllib.parse.urljoin(url, line))

        if encrypted and key:
            iv = vector if vector else (sequence + taken).to_bytes(16, "big")
            segment = decrypt(segment, key, iv)

        collected += segment
        taken += 1

    return bytes(collected), taken, encrypted


def elementary(transport):
    """Звук из MPEG-TS — тот же разбор, что в elementaryStreamFromTransport:."""
    if len(transport) < 188 or transport[0] != 0x47:
        return None

    audio = bytearray()
    audio_pid = -1

    for offset in range(0, len(transport) - 187, 188):
        packet = transport[offset:offset + 188]
        if packet[0] != 0x47:
            continue

        start = bool(packet[1] & 0x40)
        pid = ((packet[1] & 0x1F) << 8) | packet[2]
        adaptation = (packet[3] >> 4) & 0x03

        payload = 4
        if adaptation & 0x02:
            payload += 1 + packet[4]
            if payload >= 188:
                continue
        if not (adaptation & 0x01):
            continue

        data = packet[payload:]

        if start and len(data) > 9 and data[0:3] == b"\x00\x00\x01":
            stream = data[3]
            if 0xC0 <= stream <= 0xDF:
                if audio_pid < 0:
                    audio_pid = pid
                if pid != audio_pid:
                    continue

                header = 9 + data[8]
                if header >= len(data):
                    continue

                audio += data[header:]
            continue

        if audio_pid >= 0 and pid == audio_pid:
            audio += data

    return bytes(audio) if audio else None


MP3_RATES = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
MP3_FREQ = [44100, 48000, 32000, 0]


def mp3_frame_length(header):
    if header[0] != 0xFF or (header[1] & 0xE0) != 0xE0:
        return 0
    if (header[1] >> 1) & 0x03 != 0x01:      # только Layer III
        return 0

    version = (header[1] >> 3) & 0x03
    bitrate = MP3_RATES[(header[2] >> 4) & 0x0F]
    frequency = MP3_FREQ[(header[2] >> 2) & 0x03]
    padding = (header[2] >> 1) & 0x01

    if not bitrate or not frequency:
        return 0
    if version == 0x02:                       # MPEG-2: частота вдвое ниже
        frequency //= 2

    return (144 * bitrate * 1000) // frequency + padding


def adts_frame_length(header):
    if header[0] != 0xFF or (header[1] & 0xF0) != 0xF0:
        return 0
    return ((header[3] & 0x03) << 11) | (header[4] << 3) | (header[5] >> 5)


def check_chain(stream):
    """Кадры должны идти встык от начала до конца: это и есть доказательство,
    что разбор не сбился. Сбой на байт — и следующий заголовок не найдётся."""
    offset = 0
    kind = None
    frames = 0

    while offset + 8 < len(stream):
        # Теги ID3 попадаются не только в начале: у потоков без контейнера
        # каждый кусок начинается своим тегом с меткой времени.
        if stream[offset:offset + 3] == b"ID3":
            size = stream[offset + 6:offset + 10]
            offset += 10 + ((size[0] << 21) | (size[1] << 14) | (size[2] << 7) | size[3])
            continue

        header = stream[offset:offset + 8]

        size = adts_frame_length(header)
        if size > 7:
            kind = kind or "AAC (ADTS)"
        else:
            size = mp3_frame_length(header)
            if size > 4:
                kind = kind or "MP3"

        if size < 7:
            return kind, frames, offset, False

        offset += size
        frames += 1

    return kind, frames, offset, True


def examine(url):
    print("== %s" % url)
    transport, taken, encrypted = collect(url)
    print("   кусков: %d, %s, всего %d КБ"
          % (taken, "зашифрованы" if encrypted else "открытые", len(transport) // 1024))

    stream = elementary(transport)
    if stream is None:
        print("   контейнера нет — куски уже готовый звук")
        stream = transport

    kind, frames, reached, whole = check_chain(stream)
    print("   звук: %d КБ, формат %s, кадров %d" % (len(stream) // 1024, kind, frames))

    if whole and frames > 10:
        print("   ЦЕПОЧКА ЦЕЛА — разбор верен")
        return True

    print("   ЦЕПОЧКА РВЁТСЯ на %d байте из %d" % (reached, len(stream)))
    return False


if __name__ == "__main__":
    targets = sys.argv[1:] or [APPLE_PLAIN, APPLE_CRYPTO]
    ok = all([examine(one) for one in targets])
    sys.exit(0 if ok else 1)
