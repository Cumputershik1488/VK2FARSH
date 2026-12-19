/*
 *  qr-decode-test.c
 *  Проверка читалки QR-кодов на большой машине.
 *
 *      cc -Wall -O2 -o /tmp/qrdec tools/qr-decode-test.c \
 *         src/Core/Util/vk_qr_decode.c -Isrc/Core/Util
 *      /tmp/qrdec кадр.pgm
 *
 *  Принимает полутоновый PGM (P5) — тот же вид данных, что приходит
 *  с камеры: байт яркости на точку. Переводит PNG в PGM скрипт
 *  tools/png2pgm.py.
 *
 *  Зачем отдельно: тот же самый файл, что идёт в приложение, здесь
 *  собирается обычным cc и проверяется на настоящих снимках экрана
 *  до того, как попадёт на телефон. Ошибка в разборе кода не видна
 *  глазом — код или читается, или нет.
 */

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "vk_qr_decode.h"

extern int vk_qr_decode_debug;

/* Пропускает пробелы и комментарии в заголовке PGM. */
static int next_value(FILE *file) {
    int value = 0, ch, seen = 0;

    for (;;) {
        ch = fgetc(file);
        if (ch == EOF) return seen ? value : -1;

        if (ch == '#') {
            while (ch != '\n' && ch != EOF) ch = fgetc(file);
            continue;
        }

        if (ch >= '0' && ch <= '9') {
            value = value * 10 + (ch - '0');
            seen = 1;
        } else if (seen) {
            return value;
        }
    }
}

int main(int argc, char **argv) {
    FILE *file;
    int width, height, maximum;
    unsigned char *pixels;
    char text[512];
    int length;

    if (argc < 2) {
        fprintf(stderr, "укажите файл .pgm\n");
        return 2;
    }

    if (argc > 2) vk_qr_decode_debug = 1;   /* второй довод — показать ход разбора */

    file = fopen(argv[1], "rb");
    if (file == NULL) {
        fprintf(stderr, "не открылся %s\n", argv[1]);
        return 2;
    }

    if (fgetc(file) != 'P' || fgetc(file) != '5') {
        fprintf(stderr, "нужен полутоновый PGM (P5)\n");
        fclose(file);
        return 2;
    }

    width = next_value(file);
    height = next_value(file);
    maximum = next_value(file);

    if (width <= 0 || height <= 0 || maximum != 255) {
        fprintf(stderr, "нечитаемый заголовок: %dx%d, макс %d\n", width, height, maximum);
        fclose(file);
        return 2;
    }

    pixels = (unsigned char *)malloc((size_t)width * height);
    if (pixels == NULL) {
        fclose(file);
        return 2;
    }

    if (fread(pixels, 1, (size_t)width * height, file) != (size_t)width * height) {
        fprintf(stderr, "кадр короче заголовка\n");
        free(pixels);
        fclose(file);
        return 2;
    }
    fclose(file);

    length = vk_qr_decode(pixels, width, height, width, text, (int)sizeof(text));
    free(pixels);

    if (length <= 0) {
        printf("НЕ ПРОЧИТАЛОСЬ\n");
        return 1;
    }

    printf("%s\n", text);
    return 0;
}
