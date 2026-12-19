#!/usr/bin/env python3
"""Проверка экрана «Ответы» — того же, что делают VKNotification.m и VKLinkRouter.m.

Две вещи, и обе ломались на живом экране.

Первая — разметка заголовков. Новые уведомления приходят в вики-разметке:
тройной апостроф — «жирным», в квадратных скобках — ссылка:

    '''[id731402640|Ярослав Амяго]''' подписался на ваши обновления

Скобки разворачивались и раньше, а апострофы оставались — на экране было
«'''3''' новых события». Здесь каждый заголовок из дампа прогоняется через
то же правило, и после него не должно остаться ни апострофов, ни скобок.

Вторая — куда вести по нажатию. Адрес пишет сам сервер (`action.url`);
у сгруппированных его нет, но бывает номер сообщества. Здесь для каждого
уведомления считается, что откроется: запись, страница, браузер — или
ничего. «Ничего» — ровно то, на что жаловались.

    python3 tools/notifications-check.py [дамп.har ...]
"""

import base64
import json
import re
import sys
from urllib.parse import parse_qs, unquote, urlparse


def plain(text):
    """То же, что VKNotificationPlain: снять ''' и развернуть [цель|подпись]."""
    text = (text or "").replace("'''", "")

    def unwrap(match):
        body = match.group(1)
        parts = body.split("|")
        if len(parts) >= 3 and parts[0].startswith("#"):
            return parts[-1]
        if "|" in body:
            return body[body.index("|") + 1:]
        return "[%s]" % body

    return re.sub(r"\[([^\]]*)\]", unwrap, text)


def parse_object(text, prefix):
    match = re.match(r"^%s(-?\d+)_(\d+)" % prefix, text)
    if not match or int(match.group(1)) == 0:
        return None
    return int(match.group(1)), int(match.group(2))


def page(text):
    match = re.match(r"^id(\d+)$", text)
    if match:
        return int(match.group(1))
    match = re.match(r"^(club|public|event)(\d+)$", text)
    if match:
        return -int(match.group(2))
    return None


def route(address):
    """То же, что openAddress:from: в VKLinkRouter.m."""
    if not address:
        return "ничего"

    url = urlparse(address)
    host = (url.hostname or "").lower()
    if not (host in ("vk.ru", "vk.com") or host.endswith(".vk.ru") or host.endswith(".vk.com")):
        return "браузер (не vk)"

    candidates = []
    for key, values in parse_qs(url.query).items():
        if key in ("w", "z", "scroll_to"):
            candidates += [unquote(v) for v in values]
    first = [p for p in url.path.split("/") if p][:1]
    candidates += first

    for candidate in candidates:
        post = parse_object(candidate, "wall")
        if post:
            return "запись %d_%d" % post
        if candidate == "friends":
            return "друзья"
        number = page(candidate)
        if number:
            return "страница %d" % number

    return "браузер"


def body(entry):
    content = entry["response"].get("content") or {}
    text = content.get("text") or ""
    if content.get("encoding") == "base64":
        text = base64.b64decode(text).decode("utf-8", "replace")
    return text


def notifications(answer):
    response = answer.get("response") or {}
    inner = response.get("notifications", response)
    items = inner.get("items") or [] if isinstance(inner, dict) else []

    if items and isinstance(items[0], dict) and "notifications" in items[0]:
        return [n for day in items for n in day.get("notifications") or []]
    return items


def address_of(item):
    """То же, что разбор action в VKNotification.m."""
    action = item.get("action") or {}
    if action.get("url"):
        return action["url"]
    group = (action.get("context") or {}).get("group_id")
    return "https://vk.ru/club%s" % group if group else None


def main(paths):
    total = 0
    troubles = []
    kinds = {}

    for path in paths:
        try:
            with open(path, encoding="utf-8") as source:
                har = json.load(source)
        except (OSError, ValueError) as trouble:
            print("%s: %s" % (path, trouble))
            continue

        for entry in har["log"]["entries"]:
            sent = json.dumps(entry["request"].get("postData") or {})
            if "otifications" not in entry["request"]["url"] + sent:
                continue

            try:
                answer = json.loads(body(entry))
            except ValueError:
                continue

            for item in notifications(answer):
                header = item.get("header")
                if isinstance(header, dict):
                    header = header.get("text")
                if not header:
                    continue

                total += 1
                shown = plain(header)

                if "'''" in shown or re.search(r"\[[^\]]*\|[^\]]*\]", shown):
                    troubles.append("разметка осталась: %s" % shown)

                where = route(address_of(item))
                kind = where.split(" ")[0]
                kinds[kind] = kinds.get(kind, 0) + 1

                print("  %-24s %s" % (where[:24], shown[:80]))

    if total == 0:
        print("в дампах нет уведомлений нового вида")
        return 0

    print()
    print("уведомлений %d; по нажатию: %s" % (total, ", ".join(
        "%s %d" % (k, v) for k, v in sorted(kinds.items()))))

    if troubles:
        print()
        for trouble in troubles:
            print("  " + trouble)
        return 1

    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s дамп.har [дамп.har ...]\n"
                 "дамп — запись трафика клиента ВКонтакте (HAR), см. tools/README.md"
                 % sys.argv[0])
    sys.exit(main(sys.argv[1:]))
