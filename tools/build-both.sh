#!/bin/bash
#
# Две сборки за один заход: обычная и отладочная.
#
#     bash tools/build-both.sh
#
# Обычная — то, что ставится на телефон для работы. Отладочная отличается
# двумя вещами: в «О приложении» у неё есть раздел «Отладка» с адресом
# прокси (см. VKSettings.proxyHost), и называется она «VK2U Debug»
# с отдельным идентификатором, чтобы стоять на устройстве рядом с обычной
# и не затирать ни её саму, ни её настройки с журналом.
#
# Собирается всё дважды, потому что различие компиляционное (-DVK2U_DEBUG):
# одним двоичным файлом тут не обойтись. Имя и идентификатор подменяются
# на время сборки прямо в Info.plist и control, а потом возвращаются —
# в репозитории остаётся обычная версия.
#
# Номер сборки у обеих один: второй заход просит Makefile не поднимать его
# (VK2U_NO_BUMP=1). Иначе выходило, что из одного захода получаются две
# разные версии, и номера обычной сборки растут через один.
#
set -e

cd "$(dirname "$0")/.."

STAGING=${THEOS_STAGING_DIR:-/tmp/theos-vk2u/_}
export THEOS_STAGING_DIR="$STAGING"

PLIST=Resources/Info.plist
CONTROL=control
RIGHTS=entitlements.plist

restore() {
    [ -f "$PLIST.release" ] && mv "$PLIST.release" "$PLIST"
    [ -f "$CONTROL.release" ] && mv "$CONTROL.release" "$CONTROL"
    [ -f "$RIGHTS.release" ] && mv "$RIGHTS.release" "$RIGHTS"
    true
}
trap restore EXIT

echo "== обычная сборка =="
make ipa FINALPACKAGE=1 | tail -2

mv packages/VK2U.ipa packages/VK2U-release.ipa
cp "$PLIST" "$PLIST.release"
cp "$CONTROL" "$CONTROL.release"
cp "$RIGHTS" "$RIGHTS.release"

echo
echo "== отладочная сборка =="

# Имя и идентификатор — другие, иначе система примет её за ту же самую
# и заменит обычную вместе с настройками.
sed -i 's|<string>ru.computershik.vk2u</string>|<string>ru.computershik.vk2u.debug</string>|' "$PLIST"
sed -i 's|<string>VK2U</string>|<string>VK2U Debug</string>|' "$PLIST"
sed -i 's|^Package: ru.computershik.vk2u$|Package: ru.computershik.vk2u.debug|' "$CONTROL"
sed -i 's|^Name: VK2U$|Name: VK2U Debug|' "$CONTROL"

# Права подписываются вместе со связкой: идентификатор в них должен
# совпадать с Info.plist, иначе система не отдаёт приложению его же
# связку ключей — и вход слетает при каждом запуске.
sed -i 's|ru.computershik.vk2u<|ru.computershik.vk2u.debug<|g' "$RIGHTS"

# CFBundleExecutable подменять нельзя: он должен совпадать с именем файла
# внутри связки, а его задаёт APPLICATION_NAME в Makefile.
sed -i 's|<key>CFBundleExecutable</key>\n\t<string>VK2U Debug</string>|<key>CFBundleExecutable</key>\n\t<string>VK2U</string>|' "$PLIST"
python3 - "$PLIST" <<'PY'
import io, sys

path = sys.argv[1]
text = io.open(path, encoding="utf-8").read()

# Обратно чиним то, что sed заменил без разбора: исполняемый файл
# внутри связки по-прежнему VK2U.
text = text.replace("<key>CFBundleExecutable</key>\n\t<string>VK2U Debug</string>",
                    "<key>CFBundleExecutable</key>\n\t<string>VK2U</string>")

io.open(path, "w", encoding="utf-8").write(text)
PY

make clean >/dev/null
make ipa FINALPACKAGE=1 DEBUG_FLAGS=-DVK2U_DEBUG=1 \
     BUNDLE_ID=ru.computershik.vk2u.debug VK2U_NO_BUMP=1 | tail -2

mv packages/VK2U.ipa packages/VK2U-debug.ipa

restore
trap - EXIT

mv packages/VK2U-release.ipa packages/VK2U.ipa

echo
echo "готово:"
ls -1 packages/*.ipa packages/*.deb 2>/dev/null | sed 's|^|  |'
