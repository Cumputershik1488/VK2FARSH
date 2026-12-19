#!/bin/bash
# Кто подписал сертификаты раздающих серверов: если корень не из тех, что
# лежат в Resources/certs, наш TLS честно рвёт соединение — и музыка молчит,
# а видео «не скачивается».
for h in "$@"; do
  echo "== $h"
  echo | timeout 12 openssl s_client -connect $h:443 -servername $h -showcerts 2>/dev/null \
    | grep -E "^ [0-9] (s|i):"
done
