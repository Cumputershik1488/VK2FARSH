/*
 *  qr-selftest.c
 *  Проверка построителя QR-кодов на большой машине.
 *
 *      cc -o /tmp/qr tools/qr-selftest.c src/Core/Util/vk_qr.c -Isrc/Core/Util
 *      /tmp/qr "https://id.vk.ru/auth_code?auth_code=…"
 *
 *  Зачем это отдельно. Неверно построенный QR-код выглядит точно так же,
 *  как верный: те же квадраты по углам, та же рябь посередине. Разница
 *  видна только сканеру — и обнаруживается она в худший момент, когда
 *  человек уже стоит с двумя телефонами в руках.
 *
 *  Поэтому тот же самый файл, что идёт в приложение, собирается здесь
 *  обычным компилятором и печатает две вещи: картинку для глаза
 *  и строку JSON для настоящего сканера (tools/qr-check.html).
 */

#include <stdio.h>
#include <string.h>

#include "vk_qr.h"

int main(int argc, char **argv) {
    const char *text = argc > 1 ? argv[1]
        : "https://id.vk.ru/auth_code?auth_code=c1f03a4c1f33d2120405b0d502257d81&action=login";
    vk_qr_t code;
    int row, column;

    if (!vk_qr_encode((const unsigned char *)text, (int)strlen(text), &code)) {
        fprintf(stderr, "не закодировалось: %d байт\n", (int)strlen(text));
        return 1;
    }

    fprintf(stderr, "длина %d байт, сторона %d модулей\n", (int)strlen(text), code.size);

    /* Картинка для глаза: два знака на модуль, иначе код выходит вдвое
     * выше, чем шире, и на глаз кажется неправильным. */
    for (row = 0; row < code.size; row++) {
        for (column = 0; column < code.size; column++) {
            fputs(vk_qr_module(&code, row, column) ? "██" : "  ", stderr);
        }
        fputc('\n', stderr);
    }

    /* Строка для сканера. */
    printf("{\"text\":\"");
    for (column = 0; text[column] != 0; column++) {
        if (text[column] == '"' || text[column] == '\\') putchar('\\');
        putchar(text[column]);
    }
    printf("\",\"size\":%d,\"rows\":[", code.size);

    for (row = 0; row < code.size; row++) {
        printf("%s\"", row > 0 ? "," : "");
        for (column = 0; column < code.size; column++) {
            putchar(vk_qr_module(&code, row, column) ? '1' : '0');
        }
        putchar('"');
    }
    printf("]}\n");

    return 0;
}
