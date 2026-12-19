#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Проверка входа по QR-коду — с большой машины, без телефона.

    python3 tools/qr-probe.py            только запросы
    python3 tools/qr-probe.py --wait     ещё и QR-код с ожиданием входа

Повторяет ровно то, что делает приложение (src/Core/Api/VKAuth.m):

    1. POST /oauth/get_anonym_token   — анонимный токен;
    2. POST /method/auth.getAuthCode  — сервер заводит код и отдаёт ссылку;
    3. POST /method/auth.getAuthCodeStatus — опрос до подтверждения.

С ключом --wait скрипт печатает QR-код прямо в окно терминала (тем же
построителем, что стоит в приложении, — src/Core/Util/vk_qr.c) и ждёт:
наведите на него камеру в приложении ВКонтакте, где вы уже вошли. Если вход
подтвердится, значит, работает вся цепочка разом — и запросы, и ссылка,
и построитель кода.

Зачем это нужно было. В дампе настоящего приложения виден другой порядок:
приложение зовёт auth.setAuthCodeStatus с кодом, которого сервер ему
не выдавал. Повторить это не вышло — на придуманный код сервер отвечает
«Internal server error: Session does not exist, 4». Код заводит сервер,
и делает это auth.getAuthCode: метод, которого в дампе нет вовсе, потому
что приложение позвало его до начала записи.

Токен доступа, если он придёт, печатается обрезанным: целиком он в журнале
терминала не нужен.
"""

import argparse
import http.cookiejar
import json
import os
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.parse
import urllib.request

HOST = "https://api.vk.ru"
APP_ID = "2274003"
CLIENT_SECRET = "hHbZxrka2uZ6jB1inYsH"
API_VERSION = "5.131"

USER_AGENT = ("VKAndroidApp/8.183-54468 (Android 11; SDK 30; arm64-v8a; "
              "Xiaomi; Mi-4c; ru; 1920x1080)")

# Тот же вид, что у приложения: шестнадцать знаков, двоеточие, ещё тридцать два.
DEVICE_ID = secrets.token_hex(8) + ":" + secrets.token_hex(16)

# Cookie сервер ставит сам при выдаче анонимного токена; приложение хранит
# их так же — по ним он узнаёт анонимную сессию.
JAR = http.cookiejar.CookieJar()
OPENER = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(JAR))


def post(path, fields, bearer=None):
    body = urllib.parse.urlencode(fields).encode("utf-8")

    request = urllib.request.Request(HOST + path, data=body)
    request.add_header("User-Agent", USER_AGENT)
    request.add_header("Content-Type", "application/x-www-form-urlencoded;charset=UTF-8")
    request.add_header("Accept", "application/json")
    request.add_header("X-VK-Android-Client", "new")

    if bearer:
        request.add_header("Authorization", "Bearer " + bearer)

    with OPENER.open(request, timeout=30) as answer:
        return json.loads(answer.read().decode("utf-8"))


def common():
    return {
        "api_id": APP_ID,
        "device_id": DEVICE_ID,
        "v": API_VERSION,
        "https": "1",
        "lang": "ru",
    }


def complain(answer):
    error = answer.get("error", {})
    print("НЕ ВЫШЛО: ошибка %s — %s"
          % (error.get("error_code"), error.get("error_msg")))

    if error.get("error_code") == 4:
        print("   Это «неверная подпись»: значит, сервер перестал принимать "
              "запросы без поля sig, и вход по QR-коду придётся переделывать.")


def show_qr(text):
    """Печатает QR-код прямоугольниками — тем же построителем, что в приложении."""
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    binary = os.path.join(tempfile.gettempdir(), "vkqr")

    build = subprocess.run(
        ["cc", "-O2", "-o", binary,
         os.path.join(root, "tools", "qr-selftest.c"),
         os.path.join(root, "src", "Core", "Util", "vk_qr.c"),
         "-I" + os.path.join(root, "src", "Core", "Util")],
        capture_output=True)

    if build.returncode != 0:
        print("(не собрался построитель QR — откройте ссылку любым другим способом)")
        return

    # Картинка идёт в поток ошибок, строка для сканера — в обычный.
    shown = subprocess.run([binary, text], capture_output=True)
    sys.stderr.write(shown.stderr.decode("utf-8", "replace"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--wait", action="store_true",
                        help="показать QR-код и ждать подтверждения")
    options = parser.parse_args()

    print("Опознаватель устройства: %s" % DEVICE_ID)

    # --- 1. анонимный токен ---

    answer = post("/oauth/get_anonym_token", {
        "device_id": DEVICE_ID,
        "v": API_VERSION,
        "client_secret": CLIENT_SECRET,
        "https": "1",
        "lang": "ru",
        "app_id": APP_ID,
        "client_id": APP_ID,
    })

    token = answer.get("token")
    if not token:
        print("НЕ ВЫШЛО: сервер не выдал анонимный токен")
        print(json.dumps(answer, ensure_ascii=False, indent=1))
        return 1

    print("1. Анонимный токен получен: %s… (%d знаков)" % (token[:24], len(token)))
    print("   cookie от сервера: %s" % ", ".join(c.name for c in JAR))

    # --- 2. код входа ---

    answer = post("/method/auth.getAuthCode", common(), bearer=token)

    if "error" in answer:
        complain(answer)
        return 1

    code = answer["response"]

    print("2. Код заведён сервером — запрос принят без подписи sig.")
    print("   код для человека: %s" % code.get("auth_code"))
    print("   ключ для опроса:  %s" % code.get("auth_hash"))
    print("   ссылка для QR:    %s" % code.get("auth_url"))
    print("   срок:             %s" % code.get("expires_in"))

    # --- 3. опрос ---

    fields = common()
    fields["auth_code"] = code["auth_hash"]

    answer = post("/method/auth.getAuthCodeStatus", fields, bearer=token)

    if "error" in answer:
        complain(answer)
        return 1

    print("3. Опрос состояния работает, сейчас: %s"
          % json.dumps(answer.get("response"), ensure_ascii=False))

    if not options.wait:
        print()
        print("Чтобы проверить и сам QR-код, запустите с ключом --wait.")
        return 0

    # --- 4. ожидание подтверждения ---

    print()
    show_qr(code["auth_url"])
    print("Наведите на этот код камеру в приложении ВКонтакте, где вы уже вошли.")
    print("Жду подтверждения (Ctrl+C — прервать)…")

    deadline = float(code.get("expires_in") or 0)

    while True:
        time.sleep(3)

        answer = post("/method/auth.getAuthCodeStatus", fields, bearer=token)

        if "error" in answer:
            complain(answer)
            return 1

        state = answer.get("response", {})

        if state.get("access_token"):
            print()
            print("ПОДТВЕРЖДЕНО. Страница %s, токен %s…"
                  % (state.get("user_id"), state["access_token"][:24]))
            print("Значит, работает вся цепочка: и запросы, и ссылка, и QR-код.")
            return 0

        print("   состояние %s…" % state.get("status"))

        if deadline and time.time() > deadline:
            print("Срок кода вышел — запустите ещё раз.")
            return 1


if __name__ == "__main__":
    sys.exit(main())
