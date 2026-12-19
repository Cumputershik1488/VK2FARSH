/*
 *  vk_qr.c
 *  Построение QR-кода: версии 1–10, режим «байты», коррекция M и L.
 *
 *  Порядок работы ровно тот, что описан в ISO/IEC 18004:
 *
 *    1. данные укладываются в поток бит: указатель режима, длина, сами
 *       байты, заполнитель;
 *    2. поток делится на блоки, к каждому считается код Рида — Соломона;
 *    3. блоки чередуются — сначала данные, потом коррекция;
 *    4. биты раскладываются по матрице змейкой справа налево;
 *    5. восемь масок примеряются по очереди, выбирается та, у которой
 *       меньше штраф.
 *
 *  Проверяется файл отдельно от приложения — tools/qr-selftest.c собирает
 *  его обычным gcc и печатает матрицу, которую потом читает настоящий
 *  сканер. Ошибка здесь не видна глазом: неверный код выглядит как верный
 *  и просто не читается.
 */

#include "vk_qr.h"

#include <string.h>

/* --- таблицы версий --------------------------------------------------------
 *
 * Всё, что зависит от версии и уровня коррекции, лежит здесь. Числа взяты
 * из таблиц 13–22 стандарта; проверить их легко сложением: количество слов
 * данных плюс количество слов коррекции обязано дать полное число слов
 * версии.
 */

typedef struct {
    int ec_per_block;   /* слов коррекции на блок */
    int g1_blocks;      /* блоков в первой группе */
    int g1_words;       /* слов данных в блоке первой группы */
    int g2_blocks;      /* блоков во второй группе (бывает ноль) */
    int g2_words;
} vk_qr_ecc_t;

/* Полное число слов (данные + коррекция) для версий 1–10. */
static const int VK_QR_TOTAL_WORDS[10] = {
    26, 44, 70, 100, 134, 172, 196, 242, 292, 346
};

/* Уровень M — примерно 15% восстановления. Берётся по умолчанию. */
static const vk_qr_ecc_t VK_QR_ECC_M[10] = {
    { 10, 1, 16, 0,  0 },
    { 16, 1, 28, 0,  0 },
    { 26, 1, 44, 0,  0 },
    { 18, 2, 32, 0,  0 },
    { 24, 2, 43, 0,  0 },
    { 16, 4, 27, 0,  0 },
    { 18, 4, 31, 0,  0 },
    { 22, 2, 38, 2, 39 },
    { 22, 3, 36, 2, 37 },
    { 26, 4, 43, 1, 44 }
};

/* Уровень L — около 7%. Нужен только для длинных ссылок. */
static const vk_qr_ecc_t VK_QR_ECC_L[10] = {
    {  7, 1,  19, 0,  0 },
    { 10, 1,  34, 0,  0 },
    { 15, 1,  55, 0,  0 },
    { 20, 1,  80, 0,  0 },
    { 26, 1, 108, 0,  0 },
    { 18, 2,  68, 0,  0 },
    { 20, 2,  78, 0,  0 },
    { 24, 2,  97, 0,  0 },
    { 30, 2, 116, 0,  0 },
    { 18, 2,  68, 2, 69 }
};

/* Середины выравнивающих квадратов. Ноль — конца списка. */
static const int VK_QR_ALIGN[10][4] = {
    { 0,  0,  0, 0 },
    { 6, 18,  0, 0 },
    { 6, 22,  0, 0 },
    { 6, 26,  0, 0 },
    { 6, 30,  0, 0 },
    { 6, 34,  0, 0 },
    { 6, 22, 38, 0 },
    { 6, 24, 42, 0 },
    { 6, 26, 46, 0 },
    { 6, 28, 50, 0 }
};

/* --- арифметика Галуа GF(256) ---------------------------------------------
 *
 * Код Рида — Соломона считается в поле из 256 элементов с образующим
 * многочленом x^8 + x^4 + x^3 + x^2 + 1 (0x11D). Умножение через таблицы
 * логарифмов — иначе на armv7 это заметно медленнее, чем нужно.
 */

static unsigned char vk_gf_exp[512];
static unsigned char vk_gf_log[256];
static int vk_gf_ready = 0;

static void vk_gf_init(void) {
    int i, x = 1;

    if (vk_gf_ready) return;

    for (i = 0; i < 255; i++) {
        vk_gf_exp[i] = (unsigned char)x;
        vk_gf_log[x] = (unsigned char)i;
        x <<= 1;
        if (x & 0x100) x ^= 0x11D;
    }
    for (i = 255; i < 512; i++) vk_gf_exp[i] = vk_gf_exp[i - 255];

    vk_gf_ready = 1;
}

static unsigned char vk_gf_mul(unsigned char a, unsigned char b) {
    if (a == 0 || b == 0) return 0;
    return vk_gf_exp[vk_gf_log[a] + vk_gf_log[b]];
}

/*
 * Образующий многочлен для n слов коррекции:
 *   (x - a^0)(x - a^1)…(x - a^(n-1))
 * Строится умножением по одному сомножителю за раз.
 */
static void vk_rs_generator(int degree, unsigned char *result) {
    int i, j;

    memset(result, 0, (size_t)degree);
    result[degree - 1] = 1;

    for (i = 0; i < degree; i++) {
        for (j = 0; j < degree - 1; j++) {
            result[j] = (unsigned char)(vk_gf_mul(result[j], vk_gf_exp[i]) ^ result[j + 1]);
        }
        result[degree - 1] = vk_gf_mul(result[degree - 1], vk_gf_exp[i]);
    }
}

/* Остаток от деления данных на образующий многочлен — это и есть коррекция. */
static void vk_rs_remainder(const unsigned char *data, int length,
                            const unsigned char *generator, int degree,
                            unsigned char *result) {
    int i, j;

    memset(result, 0, (size_t)degree);

    for (i = 0; i < length; i++) {
        unsigned char factor = (unsigned char)(data[i] ^ result[0]);

        memmove(result, result + 1, (size_t)(degree - 1));
        result[degree - 1] = 0;

        for (j = 0; j < degree; j++) {
            result[j] ^= vk_gf_mul(generator[j], factor);
        }
    }
}

/* --- матрица ---------------------------------------------------------------
 *
 * Служебные модули (поисковые квадраты, синхронизация, места под сведения
 * о формате и версии) отмечаются отдельно: по ним нельзя ни раскладывать
 * данные, ни накладывать маску.
 */

typedef struct {
    int size;
    unsigned char modules[VK_QR_MAX_SIDE * VK_QR_MAX_SIDE];
    unsigned char reserved[VK_QR_MAX_SIDE * VK_QR_MAX_SIDE];
} vk_qr_canvas_t;

static void vk_set(vk_qr_canvas_t *canvas, int row, int column, int dark, int service) {
    int index;

    if (row < 0 || column < 0 || row >= canvas->size || column >= canvas->size) return;

    index = row * canvas->size + column;
    canvas->modules[index] = (unsigned char)(dark ? 1 : 0);
    if (service) canvas->reserved[index] = 1;
}

static int vk_get(const vk_qr_canvas_t *canvas, int row, int column) {
    if (row < 0 || column < 0 || row >= canvas->size || column >= canvas->size) return 0;
    return canvas->modules[row * canvas->size + column];
}

static int vk_is_reserved(const vk_qr_canvas_t *canvas, int row, int column) {
    if (row < 0 || column < 0 || row >= canvas->size || column >= canvas->size) return 1;
    return canvas->reserved[row * canvas->size + column];
}

/* Поисковый квадрат 7×7 и белая рамка вокруг него. */
static void vk_draw_finder(vk_qr_canvas_t *canvas, int row, int column) {
    int dr, dc;

    for (dr = -1; dr <= 7; dr++) {
        for (dc = -1; dc <= 7; dc++) {
            int r = row + dr, c = column + dc;
            int inside = (dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6);
            int dark = 0;

            if (inside) {
                int edge = (dr == 0 || dr == 6 || dc == 0 || dc == 6);
                int core = (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4);
                dark = edge || core;
            }

            if (r >= 0 && c >= 0 && r < canvas->size && c < canvas->size) {
                vk_set(canvas, r, c, dark, 1);
            }
        }
    }
}

/* Выравнивающий квадрат 5×5. */
static void vk_draw_alignment(vk_qr_canvas_t *canvas, int row, int column) {
    int dr, dc;

    for (dr = -2; dr <= 2; dr++) {
        for (dc = -2; dc <= 2; dc++) {
            int edge = (dr == -2 || dr == 2 || dc == -2 || dc == 2);
            int core = (dr == 0 && dc == 0);
            vk_set(canvas, row + dr, column + dc, edge || core, 1);
        }
    }
}

static void vk_draw_function_patterns(vk_qr_canvas_t *canvas, int version) {
    int size = canvas->size;
    int i, j, k;
    const int *centers = VK_QR_ALIGN[version - 1];
    int count = 0;

    /* Поисковые квадраты по трём углам. */
    vk_draw_finder(canvas, 0, 0);
    vk_draw_finder(canvas, 0, size - 7);
    vk_draw_finder(canvas, size - 7, 0);

    /* Полосы синхронизации — шестая строка и шестой столбец. */
    for (i = 8; i < size - 8; i++) {
        vk_set(canvas, 6, i, (i % 2) == 0, 1);
        vk_set(canvas, i, 6, (i % 2) == 0, 1);
    }

    /* Выравнивающие квадраты — везде, кроме углов с поисковыми. */
    while (count < 4 && centers[count] != 0) count++;

    for (i = 0; i < count; i++) {
        for (j = 0; j < count; j++) {
            int r = centers[i], c = centers[j];
            int corner = (i == 0 && j == 0)
                      || (i == 0 && j == count - 1)
                      || (i == count - 1 && j == 0);
            if (!corner) vk_draw_alignment(canvas, r, c);
        }
    }

    /* Места под сведения о формате: их заполнит маска, но занять надо сразу,
     * иначе туда лягут данные. */
    for (i = 0; i <= 8; i++) {
        if (i != 6) {
            vk_set(canvas, 8, i, 0, 1);
            vk_set(canvas, i, 8, 0, 1);
        }
    }
    for (i = 0; i < 8; i++) {
        vk_set(canvas, 8, size - 1 - i, 0, 1);
        vk_set(canvas, size - 1 - i, 8, 0, 1);
    }

    /* Всегда чёрный модуль. */
    vk_set(canvas, size - 8, 8, 1, 1);

    /* Сведения о версии — начиная с седьмой. */
    if (version >= 7) {
        long rem = version;
        long bits;

        for (k = 0; k < 12; k++) {
            rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
        }
        bits = ((long)version << 12) | rem;

        for (k = 0; k < 18; k++) {
            int bit = (int)((bits >> k) & 1);
            int a = size - 11 + k % 3;
            int b = k / 3;
            vk_set(canvas, b, a, bit, 1);
            vk_set(canvas, a, b, bit, 1);
        }
    }
}

/* Сведения о формате: уровень коррекции и номер маски, защищённые кодом BCH. */
static void vk_draw_format(vk_qr_canvas_t *canvas, int ecc_is_m, int mask) {
    int size = canvas->size;
    int data = (ecc_is_m ? 0 : 1) << 3 | mask;   /* M = 00, L = 01 */
    int rem = data;
    int bits, i;

    for (i = 0; i < 10; i++) {
        rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    }
    bits = ((data << 10) | rem) ^ 0x5412;

    /* Первый отпечаток — вокруг левого верхнего квадрата. */
    for (i = 0; i <= 5; i++) vk_set(canvas, i, 8, (bits >> i) & 1, 1);
    vk_set(canvas, 7, 8, (bits >> 6) & 1, 1);
    vk_set(canvas, 8, 8, (bits >> 7) & 1, 1);
    vk_set(canvas, 8, 7, (bits >> 8) & 1, 1);
    for (i = 9; i < 15; i++) vk_set(canvas, 8, 14 - i, (bits >> i) & 1, 1);

    /* Второй — у двух других квадратов. */
    for (i = 0; i < 8; i++) vk_set(canvas, 8, size - 1 - i, (bits >> i) & 1, 1);
    for (i = 8; i < 15; i++) vk_set(canvas, size - 15 + i, 8, (bits >> i) & 1, 1);

    vk_set(canvas, size - 8, 8, 1, 1);
}

/* Раскладка бит змейкой: пары столбцов справа налево, направление
 * чередуется. Шестой столбец пропускается — он занят синхронизацией. */
static void vk_place_data(vk_qr_canvas_t *canvas, const unsigned char *data, int length) {
    int size = canvas->size;
    int bit = 0;
    int right, vertical, j;

    for (right = size - 1; right >= 1; right -= 2) {
        if (right == 6) right = 5;

        for (vertical = 0; vertical < size; vertical++) {
            for (j = 0; j < 2; j++) {
                int column = right - j;
                int upward = ((right + 1) & 2) == 0;
                int row = upward ? size - 1 - vertical : vertical;

                if (vk_is_reserved(canvas, row, column)) continue;
                if (bit >= length * 8) continue;

                vk_set(canvas, row, column,
                       (data[bit >> 3] >> (7 - (bit & 7))) & 1, 0);
                bit++;
            }
        }
    }
}

static int vk_mask_bit(int mask, int row, int column) {
    switch (mask) {
        case 0: return (row + column) % 2 == 0;
        case 1: return row % 2 == 0;
        case 2: return column % 3 == 0;
        case 3: return (row + column) % 3 == 0;
        case 4: return (column / 3 + row / 2) % 2 == 0;
        case 5: return (row * column) % 2 + (row * column) % 3 == 0;
        case 6: return ((row * column) % 2 + (row * column) % 3) % 2 == 0;
        case 7: return ((row + column) % 2 + (row * column) % 3) % 2 == 0;
        default: return 0;
    }
}

static void vk_apply_mask(vk_qr_canvas_t *canvas, int mask) {
    int row, column;

    for (row = 0; row < canvas->size; row++) {
        for (column = 0; column < canvas->size; column++) {
            if (vk_is_reserved(canvas, row, column)) continue;
            if (vk_mask_bit(mask, row, column)) {
                canvas->modules[row * canvas->size + column] ^= 1;
            }
        }
    }
}

/*
 * Штраф за рисунок. Четыре правила из стандарта: длинные однотонные полосы,
 * квадраты два на два, сочетания, похожие на поисковый квадрат, и перекос
 * между чёрным и белым. Выбирается маска с наименьшей суммой — не ради
 * красоты, а ради того, чтобы сканер не спутал рисунок со служебным.
 */
static int vk_penalty(const vk_qr_canvas_t *canvas) {
    int size = canvas->size;
    int score = 0;
    int row, column, i;
    int dark = 0;

    /* Правило 1: полосы длиной пять и больше. */
    for (i = 0; i < 2; i++) {
        for (row = 0; row < size; row++) {
            int run = 1;
            int previous = i == 0 ? vk_get(canvas, row, 0) : vk_get(canvas, 0, row);

            for (column = 1; column < size; column++) {
                int value = i == 0 ? vk_get(canvas, row, column) : vk_get(canvas, column, row);

                if (value == previous) {
                    run++;
                } else {
                    if (run >= 5) score += 3 + (run - 5);
                    run = 1;
                    previous = value;
                }
            }
            if (run >= 5) score += 3 + (run - 5);
        }
    }

    /* Правило 2: одноцветные квадраты два на два. */
    for (row = 0; row < size - 1; row++) {
        for (column = 0; column < size - 1; column++) {
            int value = vk_get(canvas, row, column);
            if (value == vk_get(canvas, row, column + 1) &&
                value == vk_get(canvas, row + 1, column) &&
                value == vk_get(canvas, row + 1, column + 1)) {
                score += 3;
            }
        }
    }

    /* Правило 3: сочетание 1:1:3:1:1 с широким полем — то же, из чего
     * состоит поисковый квадрат. Ищется в обе стороны и по обеим осям. */
    for (i = 0; i < 2; i++) {
        for (row = 0; row < size; row++) {
            for (column = 0; column + 10 < size; column++) {
                int window = 0, k;

                for (k = 0; k < 11; k++) {
                    int value = i == 0 ? vk_get(canvas, row, column + k)
                                       : vk_get(canvas, column + k, row);
                    window = (window << 1) | value;
                }

                if (window == 0x5D0 || window == 0x05D) score += 40;
            }
        }
    }

    /* Правило 4: перекос долей. Каждые пять процентов от половины — десять. */
    for (row = 0; row < size; row++) {
        for (column = 0; column < size; column++) {
            if (vk_get(canvas, row, column)) dark++;
        }
    }
    {
        int total = size * size;
        int percent = dark * 100 / total;
        int deviation = percent > 50 ? percent - 50 : 50 - percent;
        score += (deviation / 5) * 10;
    }

    return score;
}

/* --- сборка ---------------------------------------------------------------- */

static int vk_capacity_bytes(const vk_qr_ecc_t *ecc, int version, int total_words) {
    int data_words = total_words - ecc->ec_per_block * (ecc->g1_blocks + ecc->g2_blocks);
    int header = version >= 10 ? 4 + 16 : 4 + 8;

    return (data_words * 8 - header) / 8;
}

int vk_qr_module(const vk_qr_t *code, int row, int column) {
    if (code == 0) return 0;
    if (row < 0 || column < 0 || row >= code->size || column >= code->size) return 0;
    return code->modules[row * code->size + column];
}

int vk_qr_encode(const unsigned char *data, int length, vk_qr_t *out) {
    const vk_qr_ecc_t *ecc = 0;
    int version = 0, ecc_is_m = 1;
    int total_words, data_words, blocks;
    int i, j, bit;

    unsigned char stream[VK_QR_MAX_SIDE * VK_QR_MAX_SIDE / 8 + 8];
    unsigned char interleaved[400];
    unsigned char generator[32];
    unsigned char block_ec[64][32];

    vk_qr_canvas_t canvas;
    vk_qr_canvas_t best;   /* заполняется на первой же маске */
    int best_score = 0;
    int mask;

    if (data == 0 || out == 0 || length <= 0) return 0;

    vk_gf_init();

    /* Уровень M — пока влезает; дальше L. Так код остаётся читаемым
     * на поцарапанном экране, но длинную ссылку всё-таки принимает. */
    for (i = 0; i < 10 && ecc == 0; i++) {
        if (length <= vk_capacity_bytes(&VK_QR_ECC_M[i], i + 1, VK_QR_TOTAL_WORDS[i])) {
            ecc = &VK_QR_ECC_M[i];
            version = i + 1;
            ecc_is_m = 1;
        }
    }
    for (i = 0; i < 10 && ecc == 0; i++) {
        if (length <= vk_capacity_bytes(&VK_QR_ECC_L[i], i + 1, VK_QR_TOTAL_WORDS[i])) {
            ecc = &VK_QR_ECC_L[i];
            version = i + 1;
            ecc_is_m = 0;
        }
    }

    if (ecc == 0) return 0;   /* длиннее, чем умеет версия 10 */

    total_words = VK_QR_TOTAL_WORDS[version - 1];
    blocks = ecc->g1_blocks + ecc->g2_blocks;
    data_words = total_words - ecc->ec_per_block * blocks;

    /* --- поток бит --- */

    memset(stream, 0, sizeof(stream));
    bit = 0;

    /* Указатель режима «байты» — 0100. */
    {
        int header_bits = version >= 10 ? 16 : 8;
        int value;

        for (i = 3; i >= 0; i--) {
            value = (0x4 >> i) & 1;
            if (value) stream[bit >> 3] |= (unsigned char)(0x80 >> (bit & 7));
            bit++;
        }

        for (i = header_bits - 1; i >= 0; i--) {
            value = (length >> i) & 1;
            if (value) stream[bit >> 3] |= (unsigned char)(0x80 >> (bit & 7));
            bit++;
        }
    }

    for (i = 0; i < length; i++) {
        for (j = 7; j >= 0; j--) {
            if ((data[i] >> j) & 1) stream[bit >> 3] |= (unsigned char)(0x80 >> (bit & 7));
            bit++;
        }
    }

    /* Признак конца — до четырёх нулей, сколько поместится. Дальше поток
     * дополняется до целых слов чередованием 11101100 и 00010001: так
     * велит стандарт, и сканер по ним понимает, что данные кончились. */
    for (i = 0; i < 4 && bit < data_words * 8; i++) bit++;
    while ((bit & 7) != 0) bit++;

    i = 0;
    while (bit < data_words * 8) {
        unsigned char pad = (i++ % 2) == 0 ? 0xEC : 0x11;
        for (j = 7; j >= 0; j--) {
            if ((pad >> j) & 1) stream[bit >> 3] |= (unsigned char)(0x80 >> (bit & 7));
            bit++;
        }
    }

    /* --- коррекция по блокам --- */

    vk_rs_generator(ecc->ec_per_block, generator);

    {
        int offset = 0;

        for (i = 0; i < blocks; i++) {
            int words = i < ecc->g1_blocks ? ecc->g1_words : ecc->g2_words;
            vk_rs_remainder(stream + offset, words, generator, ecc->ec_per_block, block_ec[i]);
            offset += words;
        }

        /* --- чередование --- */

        {
            int longest = ecc->g2_blocks > 0 ? ecc->g2_words : ecc->g1_words;
            int position = 0;

            for (j = 0; j < longest; j++) {
                int block_offset = 0;

                for (i = 0; i < blocks; i++) {
                    int words = i < ecc->g1_blocks ? ecc->g1_words : ecc->g2_words;
                    if (j < words) interleaved[position++] = stream[block_offset + j];
                    block_offset += words;
                }
            }

            for (j = 0; j < ecc->ec_per_block; j++) {
                for (i = 0; i < blocks; i++) {
                    interleaved[position++] = block_ec[i][j];
                }
            }
        }
    }

    /* --- матрица --- */

    memset(&canvas, 0, sizeof(canvas));
    memset(&best, 0, sizeof(best));
    canvas.size = 17 + 4 * version;

    vk_draw_function_patterns(&canvas, version);
    vk_place_data(&canvas, interleaved, total_words);

    /* Восемь масок примеряются по очереди; берётся лучшая. Копия нужна
     * потому, что маска накладывается прямо на матрицу, а отменить её
     * повторным наложением можно только вместе со сведениями о формате. */
    for (mask = 0; mask < 8; mask++) {
        vk_qr_canvas_t attempt = canvas;
        int score;

        vk_apply_mask(&attempt, mask);
        vk_draw_format(&attempt, ecc_is_m, mask);

        score = vk_penalty(&attempt);

        if (mask == 0 || score < best_score) {
            best_score = score;
            best = attempt;
        }
    }

    out->size = best.size;
    memcpy(out->modules, best.modules, sizeof(out->modules));

    return 1;
}
