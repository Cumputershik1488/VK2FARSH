#!/usr/bin/env python3
"""Проверка веток комментариев — того же, что делают VKComment.m
и VKPostPageViewController.m.

Ответы на комментарий ВКонтакте складывает в его `thread`: сколько их
всего (`count`) и первые из них (`items`, по `thread_items_count`).
У ответа — `reply_to_comment` и `parents_stack` с номером корня.

Здесь по дампу проверяется:

  * все ответы из `thread.items` принадлежат своему корню
    (`parents_stack` начинается с его номера) — иначе ветка на экране
    окажется под чужим комментарием;
  * глубже одной ступени веток нет — раскладка на экране рассчитана
    ровно на одну;
  * строки таблицы складываются как на экране: комментарий, его ответы,
    «Показать ещё N ответов», если показаны не все.

    python3 tools/comments-check.py [дамп.har ...]
"""

import base64
import json
import sys


def body(entry):
    content = entry["response"].get("content") or {}
    text = content.get("text") or ""
    if content.get("encoding") == "base64":
        text = base64.b64decode(text).decode("utf-8", "replace")
    return text


def comment_lists(node):
    """Все списки комментариев в ответе: и `items` от wall.getComments,
    и списки внутри execute."""
    if isinstance(node, list):
        if node and isinstance(node[0], dict) and "from_id" in node[0] and "post_id" in node[0]:
            yield node
        for value in node:
            for found in comment_lists(value):
                yield found
    elif isinstance(node, dict):
        for value in node.values():
            for found in comment_lists(value):
                yield found


def parse(item, depth):
    """То же, что commentFromJson:peers:depth: в VKComment.m."""
    thread = item.get("thread") or {}
    count = thread.get("count") or 0

    if item.get("deleted") and count == 0:
        return None

    replies = []
    for reply in thread.get("items") or []:
        parsed = parse(reply, depth + 1)
        if parsed is not None:
            replies.append(parsed)

    return {"id": item.get("id"), "depth": depth, "count": count,
            "replies": replies, "raw": item}


def rows(comments):
    """То же, что rebuildRows в VKPostPageViewController.m."""
    out = []
    for comment in comments:
        out.append(("комментарий", comment))
        out.extend(("ответ", reply) for reply in comment["replies"])
        hidden = comment["count"] - len(comment["replies"])
        if hidden > 0:
            out.append(("ещё %d" % hidden, comment))
    return out


def main(paths):
    troubles = []
    threads = 0
    replies = 0
    more = 0
    total_rows = 0

    for path in paths:
        try:
            with open(path, encoding="utf-8") as source:
                har = json.load(source)
        except (OSError, ValueError) as trouble:
            print("%s: %s" % (path, trouble))
            continue

        for entry in har["log"]["entries"]:
            sent = json.dumps(entry["request"].get("postData") or {})
            if "Comments" not in entry["request"]["url"] + sent:
                continue

            try:
                answer = json.loads(body(entry))
            except ValueError:
                continue

            for items in comment_lists(answer.get("response")):
                comments = [c for c in (parse(i, 0) for i in items) if c is not None]

                for comment in comments:
                    if comment["count"] > 0:
                        threads += 1

                    for reply in comment["replies"]:
                        replies += 1
                        stack = reply["raw"].get("parents_stack") or []

                        if not stack or stack[0] != comment["id"]:
                            troubles.append("ответ %s не из ветки %s (parents_stack %s)"
                                            % (reply["id"], comment["id"], stack))
                        if reply["replies"]:
                            troubles.append("у ответа %s своя ветка — глубже одной ступени"
                                            % reply["id"])

                    if len(comment["replies"]) > comment["count"]:
                        troubles.append("у %s ответов больше, чем count" % comment["id"])

                laid = rows(comments)
                total_rows += len(laid)
                more += sum(1 for kind, _ in laid if kind.startswith("ещё"))

    print("веток %d, ответов из thread.items %d, строк «Показать ещё» %d, строк всего %d"
          % (threads, replies, more, total_rows))

    if troubles:
        print()
        for trouble in troubles:
            print("  " + trouble)
        return 1

    print("ветки складываются как на экране")
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("запуск: python3 %s дамп.har [дамп.har ...]\n"
                 "дамп — запись трафика клиента ВКонтакте (HAR), см. tools/README.md"
                 % sys.argv[0])
    sys.exit(main(sys.argv[1:]))
