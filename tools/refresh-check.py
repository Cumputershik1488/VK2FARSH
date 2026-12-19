#!/usr/bin/env python3
"""Проверка продления входа — того же, что делает src/Core/Api/VKAuth.m.

Продление держится на трёх вещах, и ошибиться можно в каждой.

Первая — параметры. Обменный токен выдаётся только если попросить его
полем `create_common_token`; без него сервер отвечает пустым списком,
и продлевать потом нечем. Ровно это у нас и было: запрос уходил вовсе
без параметров.

Вторая — разбор ответа `auth.refreshTokens`. Он необычный: не один токен,
а списки «успехов» и «ошибок» — метод умеет продлевать сразу несколько
аккаунтов.

Третья — чего в запросе быть НЕ должно. У `auth.refreshTokens`
настоящего приложения нет ни access_token, ни device_id. Мы слали
протухший токен, и сервер отвечал 1117 «Access token has expired»,
не взглянув на обменный: вход слетал ровно через три часа (дамп
vkmp3dmp1.har). Проверка раньше смотрела только на обязательные поля —
лишнее она пропускала.

Здесь всё проверяется по дампам: и настоящего приложения, и нашего.

    python3 tools/refresh-check.py [дамп.har ...]
"""

import base64
import json
import sys

# Поля, без которых запросы не работают, — те же, что в VKAuth.m.
EXCHANGE_MUST = ["create_common_token", "v"]
REFRESH_MUST = ["exchange_tokens", "initiator", "client_id", "client_secret", "v"]

# А этих быть не должно (см. callSyncWithoutToken: в VKApi.h).
REFRESH_MUST_NOT = ["access_token", "device_id"]


def body(entry):
    content = entry["response"]["content"]
    text = content.get("text", "")

    if content.get("encoding") == "base64":
        try:
            text = base64.b64decode(text).decode("utf-8", "replace")
        except ValueError:
            return ""

    return text


def params(entry):
    post = entry["request"].get("postData") or {}
    return dict((p.get("name"), p.get("value") or "") for p in post.get("params", []))


def expired(message):
    """То же, что isExpiredTokenError: в VKApi.m."""
    return "expired" in (message or "").lower()


def token_from(answer):
    """То же, что разбор ответа в renewAccessToken."""
    success = (answer.get("response") or {}).get("success") or []
    if not success:
        return None

    first = success[0]
    if first.get("banned"):
        return None

    return ((first.get("access_token") or {}).get("token"),
            (first.get("access_token") or {}).get("expires_in"))


def main(paths):
    seen_exchange = 0
    seen_refresh = 0
    troubles = []
    notes = []

    for path in paths:
        try:
            with open(path, encoding="utf-8") as source:
                har = json.load(source)
        except (OSError, ValueError) as trouble:
            print("%s: %s" % (path, trouble))
            continue

        for entry in har["log"]["entries"]:
            url = entry["request"]["url"]
            sent = params(entry)

            if "auth.getExchangeToken" in url:
                seen_exchange += 1

                for name in EXCHANGE_MUST:
                    if name not in sent:
                        troubles.append("getExchangeToken без %s" % name)

                try:
                    answer = json.loads(body(entry))
                except ValueError:
                    troubles.append("getExchangeToken: ответ не разобрался")
                    continue

                tokens = (answer.get("response") or {}).get("users_exchange_tokens") or []
                if not tokens or not tokens[0].get("common_token"):
                    troubles.append("getExchangeToken: обменного токена нет в ответе")
                else:
                    notes.append("обменный токен выдан при v=%s, create_common_token=%s"
                                 % (sent.get("v"), sent.get("create_common_token")))

            if "auth.refreshTokens" in url:
                seen_refresh += 1

                for name in REFRESH_MUST:
                    if name not in sent:
                        troubles.append("refreshTokens без %s" % name)

                for name in REFRESH_MUST_NOT:
                    if name in sent:
                        troubles.append("refreshTokens с %s — сервер проверит его "
                                        "раньше обменного" % name)

                if sent.get("initiator") != "expired_token":
                    troubles.append("refreshTokens с initiator=%s" % sent.get("initiator"))

                try:
                    answer = json.loads(body(entry))
                except ValueError:
                    troubles.append("refreshTokens: ответ не разобрался")
                    continue

                failure = answer.get("error") or {}
                if failure:
                    troubles.append("refreshTokens: ошибка %s «%s»"
                                    % (failure.get("error_code"), failure.get("error_msg")))
                    continue

                if (answer.get("response") or {}).get("errors"):
                    troubles.append("refreshTokens: сервер вернул ошибки")

                found = token_from(answer)
                if not found or not found[0]:
                    troubles.append("refreshTokens: токена в ответе не нашлось")
                else:
                    notes.append("новый токен разобрался, живёт %d мин"
                                 % ((found[1] or 0) // 60))

            # Тексты ошибок 5 — на них держится различение бед.
            text = body(entry)
            if '"error_code":5' in text.replace(" ", ""):
                try:
                    message = json.loads(text)["error"]["error_msg"]
                except (ValueError, KeyError):
                    continue

                # Продлеваемся на любую пятую (см. VKApi.m), а текст — для
                # журнала: по нему видно, какая именно пришла.
                notes.append("ошибка 5 «%s» (%s) → продлеваем" %
                             (message, "по сроку" if expired(message) else "иная причина"))

    if seen_exchange == 0 and seen_refresh == 0:
        print("в дампах нет ни getExchangeToken, ни refreshTokens")
        return 0

    print("запросов: getExchangeToken %d, refreshTokens %d" % (seen_exchange, seen_refresh))
    print()

    for note in notes:
        print("  " + note)

    if troubles:
        print()
        print("расхождения с настоящим приложением:")
        for trouble in troubles:
            print("  " + trouble)
        return 1

    print()
    print("наши параметры и разбор сходятся с дампом")
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s дамп.har [дамп.har ...]\n"
                 "дамп — запись трафика клиента ВКонтакте (HAR), см. tools/README.md"
                 % sys.argv[0])
    sys.exit(main(sys.argv[1:]))
