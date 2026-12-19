#!/bin/bash
# Проверка связки: каждый хост, куда приложение реально ходит, должен
# удостоверяться корнями ИЗ НАШЕЙ ПАПКИ и никакими другими. Системное
# хранилище тут намеренно отключено (-CAfile), иначе проверка бессмысленна.
set -e
certs="$(cd "$(dirname "$0")/.." && pwd)/Resources/certs"
src=/usr/share/ca-certificates/mozilla
ls "$src" | grep -iE "digicert_global_root_ca|gts_root_r2" || true

bundle=$(mktemp)
for f in "$certs"/*.der; do openssl x509 -inform DER -in "$f" >> "$bundle"; done
echo "корней в связке: $(grep -c BEGIN "$bundle")"

for h in api.vk.ru oauth.vk.ru vk.ru cs9-14v4.vkuseraudio.net cs9-12v4.vkuseraudio.ru \
         psv4.userapi.com sun9-1.userapi.com sun7-1.vkuserphoto.ru vk.com m.vk.com \
         qr.vk.ru login.vk.ru vkvideo.ru vkuservideo.net cdn.vkuservideo.net \
         vkvd1.okcdn.ru iv.okcdn.ru ok.ru; do
  r=$(echo | timeout 12 openssl s_client -connect $h:443 -servername $h \
        -CAfile "$bundle" -verify_return_error 2>&1 | grep -E "^Verify return code|verify error|Connection refused|gethostby" | head -2 | tr '\n' ' ')
  printf "%-28s %s\n" "$h" "$r"
done
rm -f "$bundle"
