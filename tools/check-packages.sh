#!/bin/bash
# Быстрая сверка обеих сборок: кто есть кто и чем подписан.
for f in packages/VK2U.ipa packages/VK2U-debug.ipa; do
  [ -f "$f" ] || continue
  echo "== $f"
  python3 tools/check-macho.py "$f" | grep -E "подпись|граница" | head -2
  unzip -p "$f" 'Payload/VK2U.app/Info.plist' | grep -a -A1 CFBundleIdentifier | tail -1
  unzip -p "$f" 'Payload/VK2U.app/Info.plist' | grep -a -A1 CFBundleDisplayName | tail -1
done
