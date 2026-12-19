#!/bin/bash
# Докладывает в связку корни, которыми удостоверяются раздающие серверы VK.
# Берём их из системного хранилища Ubuntu (набор Mozilla) и переводим
# в DER: разбирать PEM в приложении — лишний код, d2i_X509 читает DER сразу.
set -e
out="$(cd "$(dirname "$0")/.." && pwd)/Resources/certs"
src=/usr/share/ca-certificates/mozilla

pick() {
  local file="$1" name="$2"
  if [ ! -f "$src/$file" ]; then echo "НЕТ: $file"; return; fi
  openssl x509 -in "$src/$file" -outform DER -out "$out/$name.der"
  echo "ок: $name  <-  $(openssl x509 -in "$src/$file" -noout -subject)"
}

pick GlobalSign_ECC_Root_CA_-_R5.crt globalsign_ecc_root_r5
pick GlobalSign_Root_CA_-_R3.crt     globalsign_root_r3
pick GlobalSign_Root_R46.crt         globalsign_root_r46
pick GlobalSign_Root_E46.crt         globalsign_root_e46
pick GTS_Root_R1.crt                 gts_root_r1
pick GTS_Root_R2.crt                 gts_root_r2
pick GTS_Root_R3.crt                 gts_root_r3
pick GTS_Root_R4.crt                 gts_root_r4
pick DigiCert_Global_Root_CA.crt     digicert_global_root
pick DigiCert_Global_Root_G2.crt     digicert_global_root_g2
pick DigiCert_Global_Root_G3.crt     digicert_global_root_g3
pick Certum_Trusted_Network_CA.crt   certum_trusted_network
# Видео раздаётся с *.okcdn.ru, и он удостоверяется эллиптическим корнем
# HARICA — не тем, что стоит на фотографиях. Без него «не скачалось».
pick HARICA_TLS_ECC_Root_CA_2021.crt harica_tls_ecc_root_2021

echo "--- всего в связке:"
ls -1 "$out" | wc -l
