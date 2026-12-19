/*
 *  vk_qr_decode.c
 *  Чтение QR-кода: поиск, выравнивание сетки, коррекция ошибок, разбор.
 *
 *  Порядок обратен построителю (vk_qr.c):
 *
 *    1. кадр переводится в чёрно-белое;
 *    2. ищутся три поисковых квадрата — по сочетанию полос 1:1:3:1:1;
 *    3. по ним строится сетка (она же задаёт поворот и наклон);
 *    4. сетка уточняется по полосам синхронизации;
 *    5. читаются сведения о формате: уровень коррекции и маска;
 *    6. снимаются слова, снимается маска, разбирается чередование блоков;
 *    7. каждый блок правится кодом Рида — Соломона;
 *    8. поток бит разбирается в текст.
 *
 *  Всё это сначала было написано и проверено на питоне (tools/qr-decode.py),
 *  и здесь повторено один в один — вплоть до мест, на которых первая версия
 *  ошибалась: они отмечены в комментариях.
 */

#include "vk_qr_decode.h"

#include <stdio.h>
#include <string.h>

/*
 * Диагностика. В приложении ноль и ни одной строки не печатается;
 * проверочная обвязка (tools/qr-decode-test.c) ставит единицу, и тогда
 * видно, на каком шаге чтение сорвалось. Без этого отладка сводится
 * к гаданию: «не прочиталось» — это и не нашли мишени, и не сошлась
 * коррекция, и всё что угодно между.
 */
int vk_qr_decode_debug = 0;

#define VK_TRACE(...) do { if (vk_qr_decode_debug) fprintf(stderr, __VA_ARGS__); } while (0)

#define VK_MAX_SIDE 97          /* версия 20 */
#define VK_MAX_WORDS 1120       /* слов в версии 20 — 1085 */
#define VK_MAX_FINDERS 32
#define VK_MAX_EC 40

/* --- арифметика Галуа --------------------------------------------------- */

static unsigned char gf_exp[512];
static unsigned char gf_log[256];
static int gf_ready = 0;

static void gf_init(void) {
    int i, x = 1;
    if (gf_ready) return;

    for (i = 0; i < 255; i++) {
        gf_exp[i] = (unsigned char)x;
        gf_log[x] = (unsigned char)i;
        x <<= 1;
        if (x & 0x100) x ^= 0x11D;
    }
    for (i = 255; i < 512; i++) gf_exp[i] = gf_exp[i - 255];
    gf_ready = 1;
}

static unsigned char gf_mul(unsigned char a, unsigned char b) {
    if (a == 0 || b == 0) return 0;
    return gf_exp[gf_log[a] + gf_log[b]];
}

static unsigned char gf_div(unsigned char a, unsigned char b) {
    if (b == 0) return 0;
    if (a == 0) return 0;
    return gf_exp[(gf_log[a] + 255 - gf_log[b]) % 255];
}

/* Значение многочлена (старший коэффициент первым) в точке x. */
static unsigned char gf_eval(const unsigned char *poly, int length, unsigned char x) {
    unsigned char result = 0;
    int i;
    for (i = 0; i < length; i++) result = (unsigned char)(gf_mul(result, x) ^ poly[i]);
    return result;
}

/* --- таблицы версий ----------------------------------------------------- */

static const int VK_TOTAL_WORDS[21] = {
    0, 26, 44, 70, 100, 134, 172, 196, 242, 292, 346,
    404, 466, 532, 581, 655, 733, 815, 901, 991, 1085
};

/* Середины выравнивающих квадратов; ноль — конец списка. */
static const int VK_ALIGN[21][5] = {
    {0}, {0}, {6,18,0}, {6,22,0}, {6,26,0}, {6,30,0}, {6,34,0},
    {6,22,38,0}, {6,24,42,0}, {6,26,46,0}, {6,28,50,0},
    {6,30,54,0}, {6,32,58,0}, {6,34,62,0}, {6,26,46,66,0},
    {6,26,48,70,0}, {6,26,50,74,0}, {6,30,54,78,0},
    {6,30,56,82,0}, {6,30,58,86,0}, {6,34,62,90,0}
};

/* --- чёрно-белое -------------------------------------------------------- */

/*
 * Порог по методу Оцу: гистограмма делится надвое так, чтобы разброс внутри
 * половин был наименьшим. Простое «среднее по кадру» здесь не годится —
 * на снимке экрана вокруг кода обычно много белого поля, и среднее уезжает
 * в светлую сторону вместе с порогом.
 */
static int vk_threshold(const unsigned char *pixels, int width, int height, int stride) {
    long histogram[256];
    long total = 0, sum = 0, sum_background = 0, weight_background = 0;
    double best = -1.0;
    int i, x, y, threshold = 128;

    memset(histogram, 0, sizeof(histogram));

    /* Считаем через точку: на разрешении камеры это вчетверо быстрее,
       а гистограмма от этого не меняется. */
    for (y = 0; y < height; y += 2) {
        const unsigned char *row = pixels + (long)y * stride;
        for (x = 0; x < width; x += 2) histogram[row[x]]++;
    }

    for (i = 0; i < 256; i++) {
        total += histogram[i];
        sum += (long)i * histogram[i];
    }
    if (total == 0) return threshold;

    for (i = 0; i < 256; i++) {
        weight_background += histogram[i];
        if (weight_background == 0) continue;

        {
            long weight_foreground = total - weight_background;
            double mean_background, mean_foreground, between;

            if (weight_foreground == 0) break;

            sum_background += (long)i * histogram[i];

            mean_background = (double)sum_background / (double)weight_background;
            mean_foreground = (double)(sum - sum_background) / (double)weight_foreground;

            between = (double)weight_background * (double)weight_foreground
                    * (mean_background - mean_foreground)
                    * (mean_background - mean_foreground);

            if (between > best) {
                best = between;
                threshold = i;
            }
        }
    }

    /*
     * Порог возвращается на единицу больше найденного, потому что тёмным
     * считается «меньше порога», а метод Оцу даёт последнее значение,
     * которое ещё тёмное.
     *
     * Без этой единицы чисто чёрно-белая картинка (а такая получается,
     * когда код нарисован, а не снят) даёт порог ноль — и тёмных точек
     * не оказывается вовсе: ни одна не меньше нуля.
     */
    return threshold < 255 ? threshold + 1 : 255;
}

/* --- поиск поисковых квадратов ------------------------------------------ */

typedef struct {
    double x, y, unit;
} vk_finder_t;

typedef struct {
    const unsigned char *pixels;
    int width, height, stride, threshold;
} vk_image_t;

static int vk_dark(const vk_image_t *image, int x, int y) {
    if (x < 0 || y < 0 || x >= image->width || y >= image->height) return 0;
    return image->pixels[(long)y * image->stride + x] < image->threshold;
}

/*
 * Ищет в одной строке (или столбце) сочетание 1:1:3:1:1 — тёмная, светлая,
 * втрое шире тёмная, светлая, тёмная. Это и есть поисковый квадрат в разрезе.
 *
 * Допуск — половина модуля. Шире брать нельзя: на широком допуске это
 * сочетание находится и в данных, и «квадратов» набирается десяток
 * вместо трёх.
 */
static int vk_scan_line(const vk_image_t *image, int fixed, int vertical,
                        double *centres, double *units, int limit) {
    int length = vertical ? image->height : image->width;
    int found = 0;
    int runs[8];
    int starts[8];
    int count = 0;
    int position = 0;
    int dark = vertical ? vk_dark(image, fixed, 0) : vk_dark(image, 0, fixed);
    int i;

    for (i = 1; i <= length; i++) {
        int current = (i < length)
            ? (vertical ? vk_dark(image, fixed, i) : vk_dark(image, i, fixed))
            : !dark;

        if (current != dark) {
            /* Держим только последние пять полос — больше не нужно. */
            if (count == 5) {
                memmove(runs, runs + 1, sizeof(int) * 4);
                memmove(starts, starts + 1, sizeof(int) * 4);
                count = 4;
            }
            runs[count] = i - position;
            starts[count] = position;
            count++;
            position = i;
            dark = current;

            /* Полосы должны начинаться с тёмной: у пяти последних это так,
               если их первая — тёмная. */
            if (count == 5) {
                int first_dark = vertical ? vk_dark(image, fixed, starts[0])
                                          : vk_dark(image, starts[0], fixed);
                if (first_dark) {
                    double total = runs[0] + runs[1] + runs[2] + runs[3] + runs[4];
                    double unit = total / 7.0;

                    if (unit >= 1.0) {
                        static const int expect[5] = {1, 1, 3, 1, 1};
                        int good = 1;
                        int j;

                        for (j = 0; j < 5; j++) {
                            double difference = runs[j] - expect[j] * unit;
                            if (difference < 0) difference = -difference;
                            if (difference > unit * 0.5) { good = 0; break; }
                        }

                        if (good && found < limit) {
                            centres[found] = starts[2] + runs[2] / 2.0;
                            units[found] = unit;
                            found++;
                        }
                    }
                }
            }
        }
    }

    return found;
}

static int vk_find_finders(const vk_image_t *image, vk_finder_t *finders, int limit) {
    int count = 0;
    int y, i, j;

    double centres[16], units[16];
    double vcentres[16], vunits[16];

    for (y = 0; y < image->height; y += 2) {
        int found = vk_scan_line(image, y, 0, centres, units, 16);

        for (i = 0; i < found; i++) {
            int column = (int)(centres[i] + 0.5);
            int vfound;

            if (column < 0 || column >= image->width) continue;

            /* Проверка поперёк: у настоящего квадрата то же сочетание
               и по вертикали. В данных так почти не бывает. */
            vfound = vk_scan_line(image, column, 1, vcentres, vunits, 16);

            for (j = 0; j < vfound; j++) {
                double dy = vcentres[j] - y;
                double du = vunits[j] - units[i];

                if (dy < 0) dy = -dy;
                if (du < 0) du = -du;

                if (dy > units[i] * 2.0) continue;
                if (du > units[i] * 0.5) continue;

                {
                    double x = centres[i];
                    double yy = vcentres[j];
                    double unit = (units[i] + vunits[j]) / 2.0;
                    int merged = 0;
                    int k;

                    /* Одна мишень даёт десяток попаданий на соседних
                       строках — сводим их в одну точку. */
                    for (k = 0; k < count; k++) {
                        double ddx = finders[k].x - x;
                        double ddy = finders[k].y - yy;
                        if (ddx < 0) ddx = -ddx;
                        if (ddy < 0) ddy = -ddy;

                        if (ddx < unit * 2.0 && ddy < unit * 2.0) {
                            finders[k].x = (finders[k].x + x) / 2.0;
                            finders[k].y = (finders[k].y + yy) / 2.0;
                            finders[k].unit = (finders[k].unit + unit) / 2.0;
                            merged = 1;
                            break;
                        }
                    }

                    if (!merged && count < limit) {
                        finders[count].x = x;
                        finders[count].y = yy;
                        finders[count].unit = unit;
                        count++;
                    }
                }
                break;
            }
        }
    }

    return count;
}

/* --- сетка --------------------------------------------------------------- */

typedef struct {
    double ox, oy;      /* левый верхний угол кода */
    double ux, uy;      /* шаг вдоль строки */
    double vx, vy;      /* шаг вдоль столбца */
    double tlx, tly;    /* середина левой верхней мишени */
    int size;
} vk_grid_t;

/*
 * Пересчитывает сетку под другую сторону кода.
 *
 * Сторона выводится из ширины полос в мишени, а та зависит от порога
 * чёрно-белого: подняли порог — полосы шире — сторона выходит меньше
 * настоящей. Поэтому соседние стороны примеряются наравне с найденной,
 * а выбирает между ними оценка по служебным частям (vk_grid_score).
 */
static void vk_grid_resize(vk_grid_t *grid, int size) {
    double factor = (double)(grid->size - 7) / (double)(size - 7);

    grid->ux *= factor; grid->uy *= factor;
    grid->vx *= factor; grid->vy *= factor;
    grid->size = size;

    grid->ox = grid->tlx - 3.5 * (grid->ux + grid->vx);
    grid->oy = grid->tly - 3.5 * (grid->uy + grid->vy);
}

static double vk_distance(const vk_finder_t *a, const vk_finder_t *b) {
    double dx = a->x - b->x, dy = a->y - b->y;
    double value = dx * dx + dy * dy;
    double guess = value;
    int i;

    if (value <= 0.0) return 0.0;

    /* Корень методом Ньютона: тянуть math.h ради одного вызова не хочется. */
    for (i = 0; i < 24; i++) guess = (guess + value / guess) / 2.0;
    return guess;
}

/*
 * Три мишени стоят по углам прямоугольного равнобедренного треугольника:
 * из трёх попарных расстояний одно — гипотенуза, и не лежащая на ней
 * точка есть левый верхний угол. Так угол находится без предположений
 * о том, где на кадре верх, — то есть код читается и повёрнутым.
 */
static int vk_build_grid(const vk_finder_t *finders, int count, vk_grid_t *grid) {
    int i, j, k;
    double best_error = -1.0;
    vk_finder_t top_left, top_right, bottom_left;
    int have = 0;

    for (i = 0; i < count; i++) {
        for (j = i + 1; j < count; j++) {
            for (k = j + 1; k < count; k++) {
                const vk_finder_t *t[3];
                double sides[3];
                int corner, longest = 0;
                double legs[2], hypotenuse, error;
                int a, b;

                t[0] = &finders[i]; t[1] = &finders[j]; t[2] = &finders[k];

                sides[0] = vk_distance(t[1], t[2]);   /* против вершины 0 */
                sides[1] = vk_distance(t[0], t[2]);
                sides[2] = vk_distance(t[0], t[1]);

                for (a = 1; a < 3; a++) if (sides[a] > sides[longest]) longest = a;

                corner = longest;                     /* вершина против гипотенузы */
                hypotenuse = sides[longest];

                b = 0;
                for (a = 0; a < 3; a++) if (a != longest) legs[b++] = sides[a];

                if (legs[0] < 4.0 || legs[1] < 4.0) continue;

                {
                    double difference = legs[0] - legs[1];
                    double expected = legs[1] * 1.41421356;
                    double skew = hypotenuse - expected;

                    if (difference < 0) difference = -difference;
                    if (skew < 0) skew = -skew;

                    /* Катеты равны, гипотенуза — корень из двух. Обе приметы
                       обязательны: по одной в тройку попадают случайные точки. */
                    if (difference > legs[1] * 0.25) continue;
                    if (skew > legs[1] * 0.25) continue;

                    error = difference + skew;
                }

                if (best_error < 0.0 || error < best_error) {
                    best_error = error;
                    top_left = *t[corner];

                    {
                        vk_finder_t others[2];
                        int n = 0;
                        for (a = 0; a < 3; a++) if (a != corner) others[n++] = *t[a];

                        /* Из двух оставшихся правый верхний тот, что даёт
                           с левым верхним направление «вдоль строки».
                           Определяем по знаку векторного произведения:
                           у правильной пары он один и тот же независимо
                           от поворота. */
                        {
                            double ax = others[0].x - top_left.x;
                            double ay = others[0].y - top_left.y;
                            double bx = others[1].x - top_left.x;
                            double by = others[1].y - top_left.y;
                            double cross = ax * by - ay * bx;

                            if (cross >= 0.0) {
                                top_right = others[0];
                                bottom_left = others[1];
                            } else {
                                top_right = others[1];
                                bottom_left = others[0];
                            }
                        }
                    }
                    have = 1;
                }
            }
        }
    }

    if (!have) return 0;

    {
        double unit = (top_left.unit + top_right.unit + bottom_left.unit) / 3.0;
        double span = (vk_distance(&top_left, &top_right)
                     + vk_distance(&top_left, &bottom_left)) / 2.0;
        int size = (int)(span / unit + 0.5) + 7;
        int best = 21, s;

        if (size < 21 || (size - 21) % 4 != 0) {
            for (s = 21; s <= VK_MAX_SIDE; s += 4) {
                int d1 = size - s, d2 = size - best;
                if (d1 < 0) d1 = -d1;
                if (d2 < 0) d2 = -d2;
                if (d1 < d2) best = s;
            }
            size = best;
        }
        if (size > VK_MAX_SIDE) return 0;

        grid->size = size;

        /*
         * Шаги считаются из расстояния между мишенями, а не из ширины полос.
         *
         * Это не мелочь: грубая оценка шага ошибается на сотые доли точки,
         * и на сорока модулях набегает половина модуля к дальнему краю.
         * Сведения о формате при этом читаются прекрасно (они рядом
         * с мишенями), а данные — уже нет. Первая версия спотыкалась ровно
         * здесь, и выглядело это как «формат разобрался, а дальше мусор».
         */
        grid->ux = (top_right.x - top_left.x) / (double)(size - 7);
        grid->uy = (top_right.y - top_left.y) / (double)(size - 7);
        grid->vx = (bottom_left.x - top_left.x) / (double)(size - 7);
        grid->vy = (bottom_left.y - top_left.y) / (double)(size - 7);

        /* Центр мишени стоит в трёх с половиной модулях от края кода. */
        grid->tlx = top_left.x;
        grid->tly = top_left.y;
        grid->ox = top_left.x - 3.5 * (grid->ux + grid->vx);
        grid->oy = top_left.y - 3.5 * (grid->uy + grid->vy);
    }

    return 1;
}

static void vk_sample(const vk_image_t *image, const vk_grid_t *grid,
                      unsigned char *matrix) {
    int row, column;

    for (row = 0; row < grid->size; row++) {
        for (column = 0; column < grid->size; column++) {
            double fx = grid->ox + (column + 0.5) * grid->ux + (row + 0.5) * grid->vx;
            double fy = grid->oy + (column + 0.5) * grid->uy + (row + 0.5) * grid->vy;

            matrix[row * grid->size + column] =
                (unsigned char)vk_dark(image, (int)(fx + 0.5), (int)(fy + 0.5));
        }
    }
}

/*
 * Насколько снятая решётка похожа на QR-код: смотрим на то, что одинаково
 * в любом коде, — три мишени и полосы синхронизации. Оценка не зависит
 * от данных, поэтому по ней можно подгонять сетку, ещё ничего не прочитав.
 */
static double vk_grid_score(const unsigned char *matrix, int size) {
    int good = 0, total = 0;
    int i, dr, dc, corner;
    static const int corners[3][2] = {{0, 0}, {0, -7}, {-7, 0}};

    for (i = 8; i < size - 8; i++) {
        int expected = (i % 2 == 0) ? 1 : 0;
        total += 2;
        if (matrix[6 * size + i] == expected) good++;
        if (matrix[i * size + 6] == expected) good++;
    }

    for (corner = 0; corner < 3; corner++) {
        int row0 = corners[corner][0] < 0 ? size + corners[corner][0] : corners[corner][0];
        int column0 = corners[corner][1] < 0 ? size + corners[corner][1] : corners[corner][1];

        for (dr = 0; dr < 7; dr++) {
            for (dc = 0; dc < 7; dc++) {
                int expected = (dr == 0 || dr == 6 || dc == 0 || dc == 6
                                || (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4)) ? 1 : 0;
                total++;
                if (matrix[(row0 + dr) * size + column0 + dc] == expected) good++;
            }
        }
    }

    return total ? (double)good / (double)total : 0.0;
}

/* --- сведения о формате -------------------------------------------------- */

static int vk_read_format(const unsigned char *matrix, int size, int *ecc, int *mask) {
    int copies[2] = {0, 0};
    int i, candidate_ecc, candidate_mask;
    int best_distance = 99, best_ecc = 0, best_mask = 0;

    for (i = 0; i < 6; i++) copies[0] |= matrix[i * size + 8] << i;
    copies[0] |= matrix[7 * size + 8] << 6;
    copies[0] |= matrix[8 * size + 8] << 7;
    copies[0] |= matrix[8 * size + 7] << 8;
    for (i = 9; i < 15; i++) copies[0] |= matrix[8 * size + (14 - i)] << i;

    for (i = 0; i < 8; i++) copies[1] |= matrix[8 * size + (size - 1 - i)] << i;
    for (i = 8; i < 15; i++) copies[1] |= matrix[(size - 15 + i) * size + 8] << i;

    for (i = 0; i < 2; i++) {
        for (candidate_ecc = 0; candidate_ecc < 4; candidate_ecc++) {
            for (candidate_mask = 0; candidate_mask < 8; candidate_mask++) {
                int data = candidate_ecc << 3 | candidate_mask;
                int remainder = data;
                int bits, difference, distance = 0, bit;

                for (bit = 0; bit < 10; bit++) {
                    remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537);
                }
                bits = ((data << 10) | remainder) ^ 0x5412;

                difference = bits ^ copies[i];
                while (difference) { distance += difference & 1; difference >>= 1; }

                if (distance < best_distance) {
                    best_distance = distance;
                    best_ecc = candidate_ecc;
                    best_mask = candidate_mask;
                }
            }
        }
    }

    if (best_distance > 3) return 0;

    *ecc = best_ecc;
    *mask = best_mask;
    return 1;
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
        default: return ((row + column) % 2 + (row * column) % 3) % 2 == 0;
    }
}

/* Где лежат служебные модули — по ним данные не читаются. */
static void vk_function_map(unsigned char *reserved, int size, int version) {
    int i, j, r, c;
    const int *centers = VK_ALIGN[version];
    int count = 0;

    memset(reserved, 0, (size_t)size * size);

    for (r = 0; r < 9; r++) {
        for (c = 0; c < 9; c++) {
            reserved[r * size + c] = 1;
            if (c < 8) reserved[r * size + (size - 8 + c)] = 1;
            if (r < 8) reserved[(size - 8 + r) * size + c] = 1;
        }
    }

    for (i = 0; i < size; i++) {
        reserved[6 * size + i] = 1;
        reserved[i * size + 6] = 1;
    }

    while (count < 5 && centers[count] != 0) count++;

    for (i = 0; i < count; i++) {
        for (j = 0; j < count; j++) {
            int row = centers[i], column = centers[j];
            int is_corner = (i == 0 && j == 0)
                         || (i == 0 && j == count - 1)
                         || (i == count - 1 && j == 0);
            int dr, dc;

            if (is_corner) continue;

            for (dr = -2; dr <= 2; dr++) {
                for (dc = -2; dc <= 2; dc++) {
                    int rr = row + dr, cc = column + dc;
                    if (rr >= 0 && cc >= 0 && rr < size && cc < size) {
                        reserved[rr * size + cc] = 1;
                    }
                }
            }
        }
    }

    if (version >= 7) {
        for (i = 0; i < 6; i++) {
            for (j = 0; j < 3; j++) {
                reserved[i * size + (size - 11 + j)] = 1;
                reserved[(size - 11 + j) * size + i] = 1;
            }
        }
    }
}

static int vk_read_codewords(const unsigned char *matrix, int size, int version,
                             int mask, unsigned char *words, int capacity) {
    unsigned char reserved[VK_MAX_SIDE * VK_MAX_SIDE];
    int right, vertical, j;
    int bit = 0;
    int count = 0;
    unsigned char current = 0;

    vk_function_map(reserved, size, version);

    for (right = size - 1; right >= 1; right -= 2) {
        if (right == 6) right = 5;

        for (vertical = 0; vertical < size; vertical++) {
            for (j = 0; j < 2; j++) {
                int column = right - j;
                int upward = ((right + 1) & 2) == 0;
                int row = upward ? size - 1 - vertical : vertical;
                int value;

                if (reserved[row * size + column]) continue;

                value = matrix[row * size + column];
                if (vk_mask_bit(mask, row, column)) value ^= 1;

                current = (unsigned char)((current << 1) | value);
                bit++;

                if (bit == 8) {
                    if (count < capacity) words[count++] = current;
                    bit = 0;
                    current = 0;
                }
            }
        }
    }

    return count;
}

/* --- код Рида — Соломона ------------------------------------------------- */

/*
 * Исправляет ошибки в блоке. Возвращает число слов данных или −1.
 *
 * Без этого шага код с логотипом посередине не прочитать вовсе: логотип
 * закрывает несколько десятков слов, и ровно на это коррекция рассчитана.
 */
static int vk_correct(unsigned char *block, int length, int ec_count) {
    unsigned char syndromes[VK_MAX_EC];
    unsigned char locator[VK_MAX_EC + 1];
    unsigned char old[VK_MAX_EC + 1];
    unsigned char scratch[VK_MAX_EC + 1];
    unsigned char omega[VK_MAX_EC];
    unsigned char derivative[VK_MAX_EC + 1];
    int locator_length = 1, old_length = 1, derivative_length = 0;
    int i, j, errors, any = 0;
    int powers[VK_MAX_EC];
    int power_count = 0;

    gf_init();

    for (i = 0; i < ec_count; i++) {
        syndromes[i] = gf_eval(block, length, gf_exp[i]);
        if (syndromes[i]) any = 1;
    }

    if (!any) return length - ec_count;

    locator[0] = 1;
    old[0] = 1;

    for (i = 0; i < ec_count; i++) {
        unsigned char delta = syndromes[i];

        for (j = 1; j < locator_length; j++) {
            delta ^= gf_mul(locator[locator_length - 1 - j], syndromes[i - j]);
        }

        if (old_length < VK_MAX_EC) old[old_length++] = 0;    /* умножение на x */

        if (delta != 0) {
            if (old_length > locator_length) {
                /* Меняем местами: новый многочлен длиннее прежнего.
                   scratch нужен потому, что locator и old обмениваются
                   содержимым, и без него один затрёт другой. */
                int scratch_length = old_length;

                for (j = 0; j < old_length; j++) scratch[j] = gf_mul(old[j], delta);
                for (j = 0; j < locator_length; j++) old[j] = gf_div(locator[j], delta);
                old_length = locator_length;

                for (j = 0; j < scratch_length; j++) locator[j] = scratch[j];
                locator_length = scratch_length;
            }

            /*
             * Прибавлять надо в обоих случаях, а не только когда длина
             * не поменялась. На этом спотыкалась первая версия: многочлен
             * положений получался почти верным, и ошибки «исправлялись»
             * в мусор — а понять это по виду результата нельзя.
             */
            {
                int length_max = locator_length > old_length ? locator_length : old_length;
                unsigned char sum[VK_MAX_EC + 2];
                int offset_locator = length_max - locator_length;
                int offset_old = length_max - old_length;

                for (j = 0; j < length_max; j++) sum[j] = 0;
                for (j = 0; j < locator_length; j++) sum[offset_locator + j] ^= locator[j];
                for (j = 0; j < old_length; j++) {
                    sum[offset_old + j] ^= gf_mul(old[j], delta);
                }

                if (length_max > VK_MAX_EC) return -1;

                for (j = 0; j < length_max; j++) locator[j] = sum[j];
                locator_length = length_max;
            }
        }
    }

    errors = locator_length - 1;
    if (errors <= 0 || errors * 2 > ec_count) return -1;

    /* Поиск Чиена: корни Λ — это α в минус степени положения ошибки.
       Здесь и дальше хранится степень, а в номер слова она превращается
       только при записи: перепутать их — самая лёгкая ошибка в разборе. */
    for (i = 0; i < length; i++) {
        if (gf_eval(locator, locator_length, gf_exp[(255 - i) % 255]) == 0) {
            if (power_count < VK_MAX_EC) powers[power_count++] = i;
        }
    }

    if (power_count != errors) return -1;

    /* Ω(x) = [S(x)·Λ(x)] mod x^e */
    for (i = 0; i < ec_count; i++) {
        unsigned char value = 0;
        for (j = 0; j < locator_length; j++) {
            if (i - j >= 0) value ^= gf_mul(locator[locator_length - 1 - j], syndromes[i - j]);
        }
        omega[ec_count - 1 - i] = value;
    }

    /* Производная Λ в поле характеристики два: остаются только нечётные
       степени, а считается такой многочлен от x². */
    for (i = 0; i < locator_length; i++) {
        if ((locator_length - 1 - i) % 2 == 1) derivative[derivative_length++] = locator[i];
    }
    if (derivative_length == 0) return -1;

    for (i = 0; i < power_count; i++) {
        int power = powers[i];
        unsigned char x = gf_exp[power % 255];
        unsigned char inverse = gf_exp[(255 - (power % 255)) % 255];
        unsigned char numerator = gf_eval(omega, ec_count, inverse);
        unsigned char denominator = gf_eval(derivative, derivative_length,
                                            gf_mul(inverse, inverse));
        int index = length - 1 - power;

        if (denominator == 0 || index < 0) return -1;

        /* Корни образующего многочлена начинаются с α⁰, поэтому величина
           домножается на само X. */
        block[index] ^= gf_mul(x, gf_div(numerator, denominator));
    }

    /* После правки остатков быть не должно. */
    for (i = 0; i < ec_count; i++) {
        if (gf_eval(block, length, gf_exp[i]) != 0) return -1;
    }

    return length - ec_count;
}

/* --- разбор потока ------------------------------------------------------- */

static const char VK_ALPHANUMERIC[] = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:";

typedef struct {
    const unsigned char *data;
    int length;
    int position;      /* в битах */
} vk_bits_t;

static int vk_take(vk_bits_t *bits, int count) {
    int value = 0, i;

    for (i = 0; i < count; i++) {
        int index = bits->position >> 3;
        int shift = 7 - (bits->position & 7);

        if (index >= bits->length) return -1;

        value = (value << 1) | ((bits->data[index] >> shift) & 1);
        bits->position++;
    }

    return value;
}

static int vk_parse(const unsigned char *data, int length, int version,
                    char *out, int capacity) {
    vk_bits_t bits;
    int written = 0;

    bits.data = data;
    bits.length = length;
    bits.position = 0;

    while (bits.position + 4 <= length * 8) {
        int mode = vk_take(&bits, 4);
        int count, i;

        if (mode <= 0) break;                     /* 0 — конец потока */

        if (mode == 4) {                          /* байты */
            count = vk_take(&bits, version < 10 ? 8 : 16);
            if (count < 0) return -1;

            for (i = 0; i < count; i++) {
                int byte = vk_take(&bits, 8);
                if (byte < 0) return -1;
                if (written < capacity - 1) out[written++] = (char)byte;
            }

        } else if (mode == 1) {                   /* цифры */
            count = vk_take(&bits, version < 10 ? 10 : 12);
            if (count < 0) return -1;

            while (count >= 3) {
                int triple = vk_take(&bits, 10);
                if (triple < 0) return -1;
                if (written < capacity - 3) {
                    out[written++] = (char)('0' + triple / 100);
                    out[written++] = (char)('0' + (triple / 10) % 10);
                    out[written++] = (char)('0' + triple % 10);
                }
                count -= 3;
            }
            if (count == 2) {
                int pair = vk_take(&bits, 7);
                if (pair < 0) return -1;
                if (written < capacity - 2) {
                    out[written++] = (char)('0' + pair / 10);
                    out[written++] = (char)('0' + pair % 10);
                }
            } else if (count == 1) {
                int single = vk_take(&bits, 4);
                if (single < 0) return -1;
                if (written < capacity - 1) out[written++] = (char)('0' + single);
            }

        } else if (mode == 2) {                   /* буквы и цифры */
            count = vk_take(&bits, version < 10 ? 9 : 11);
            if (count < 0) return -1;

            while (count >= 2) {
                int pair = vk_take(&bits, 11);
                if (pair < 0 || pair >= 45 * 45) return -1;
                if (written < capacity - 2) {
                    out[written++] = VK_ALPHANUMERIC[pair / 45];
                    out[written++] = VK_ALPHANUMERIC[pair % 45];
                }
                count -= 2;
            }
            if (count == 1) {
                int single = vk_take(&bits, 6);
                if (single < 0 || single >= 45) return -1;
                if (written < capacity - 1) out[written++] = VK_ALPHANUMERIC[single];
            }

        } else if (mode == 7) {                   /* ECI — пропускаем указатель */
            int first = vk_take(&bits, 8);
            if (first < 0) return -1;
            if (first & 0x80) vk_take(&bits, (first & 0x40) ? 8 : 16);

        } else {
            break;
        }
    }

    out[written] = 0;
    return written;
}

/*
 * Разбиение на блоки в стандарте задано таблицей на четыре сотни строк.
 * Вместо неё перебираются правдоподобные разбиения: неверное не даёт
 * ни сходящейся коррекции, ни читаемого текста. Так таблицу не надо
 * ни хранить, ни сверять — а ошибиться в ней, переписывая, куда легче,
 * чем в переборе.
 */
static int vk_unblock(const unsigned char *words, int total, int version,
                      char *out, int capacity) {
    int blocks, ec_count;
    int best_length = 0;
    double best_score = 0.0;
    char candidate[VK_QR_DECODE_MAX_BYTES];

    for (blocks = 1; blocks <= 24; blocks++) {
        for (ec_count = 7; ec_count <= 30; ec_count++) {
            int data_total = total - blocks * ec_count;
            int shorter, longer, i, j, position, ok = 1;
            int sizes[24];
            int starts[24];                 /* где в собранном виде начинается блок */
            unsigned char block[VK_MAX_WORDS];
            unsigned char data[VK_MAX_WORDS];
            int data_length = 0;
            int maximum = 0;

            if (data_total < blocks) continue;

            shorter = data_total / blocks;
            longer = data_total % blocks;

            /* Длиннее — последние блоки: так велит стандарт. */
            for (i = 0; i < blocks; i++) {
                sizes[i] = shorter + (i >= blocks - longer ? 1 : 0);
                if (sizes[i] > maximum) maximum = sizes[i];
            }

            starts[0] = 0;
            for (i = 1; i < blocks; i++) starts[i] = starts[i - 1] + sizes[i - 1];

            /*
             * Раскладываем чередование обратно. Слова данных идут по кругу:
             * первое слово каждого блока, потом вторые и так далее, причём
             * короткие блоки из последних кругов выпадают. Слова коррекции
             * идут тем же порядком после всех данных.
             *
             * Собираем всё сразу в один буфер, блок за блоком, — считать
             * положение каждого слова по отдельности вышло бы втрое длиннее
             * и ровно там первая версия и путалась.
             */
            position = 0;
            for (j = 0; j < maximum && ok; j++) {
                for (i = 0; i < blocks; i++) {
                    if (j >= sizes[i]) continue;
                    if (position >= total) { ok = 0; break; }
                    data[starts[i] + j] = words[position++];
                }
            }

            if (!ok) continue;

            /* Слова коррекции: их по ec_count на блок, тоже вперемешку. */
            for (i = 0; i < blocks && ok; i++) {
                int block_length = 0;
                int corrected;

                for (j = 0; j < sizes[i]; j++) block[block_length++] = data[starts[i] + j];

                for (j = 0; j < ec_count; j++) {
                    int index = data_total + j * blocks + i;
                    if (index >= total) { ok = 0; break; }
                    block[block_length++] = words[index];
                }

                if (!ok) break;

                corrected = vk_correct(block, block_length, ec_count);
                if (corrected < 0) { ok = 0; break; }

                /* Исправленные слова кладём на место прежних. */
                for (j = 0; j < corrected; j++) data[starts[i] + j] = block[j];
            }

            if (!ok) continue;

            data_length = data_total;

            {
                int length = vk_parse(data, data_length, version,
                                      candidate, (int)sizeof(candidate));
                int readable = 0, i2;
                double score;

                if (length <= 0) continue;

                /*
                 * Читаемым считается только печатный ASCII.
                 *
                 * Проверка нарочно строгая. Она — единственное, что отличает
                 * верное разбиение от неверного: неверное тоже иногда
                 * «сходится», и коррекция выдаёт правдоподобные по виду
                 * байты. Если считать читаемым всё, что больше 0x20, такой
                 * мусор получает единицу и побеждает — на этом первая версия
                 * и выдавала «https://qr.vk» вперемешку с кашей.
                 *
                 * Для нашей задачи этого довольно: в QR-коде ВКонтакте
                 * лежит адрес, а он весь в ASCII. Кириллицу такой отсев
                 * забракует — если однажды понадобится, сюда нужна проверка
                 * на правильный UTF-8.
                 */
                for (i2 = 0; i2 < length; i2++) {
                    unsigned char ch = (unsigned char)candidate[i2];
                    int extra = 0;

                    if ((ch >= 0x20 && ch <= 0x7E) || ch == '\n' || ch == '\t') {
                        readable++;
                        continue;
                    }

                    /* Кириллица и прочее не-ASCII — только если это
                       правильная последовательность UTF-8 целиком.
                       У случайных байт она почти никогда не складывается. */
                    if ((ch & 0xE0) == 0xC0) extra = 1;
                    else if ((ch & 0xF0) == 0xE0) extra = 2;
                    else if ((ch & 0xF8) == 0xF0) extra = 3;
                    else continue;

                    if (i2 + extra < length) {
                        int j2, good = 1;
                        for (j2 = 1; j2 <= extra; j2++) {
                            if (((unsigned char)candidate[i2 + j2] & 0xC0) != 0x80) {
                                good = 0;
                                break;
                            }
                        }
                        if (good) {
                            readable += extra + 1;
                            i2 += extra;
                        }
                    }
                }

                score = (double)readable / (double)length;

                /*
                 * Берём не первое сошедшееся разбиение, а лучшее: неверное
                 * иногда тоже «сходится», и на выходе получается строка
                 * из случайных байт. Отличить её от настоящей просто —
                 * настоящая состоит из читаемых знаков.
                 */
                if (score > best_score) {
                    VK_TRACE("[qr] razbienie %d x %d, chitaemogo %.0f%%\n",
                             blocks, ec_count, score * 100.0);
                    best_score = score;
                    best_length = length > capacity - 1 ? capacity - 1 : length;
                    memcpy(out, candidate, (size_t)best_length);
                    out[best_length] = 0;
                }
            }
        }
    }

    return best_score >= 0.9 ? best_length : 0;
}

/* --- точка входа --------------------------------------------------------- */

int vk_qr_decode(const unsigned char *pixels, int width, int height, int stride,
                 char *out, int capacity) {
    vk_image_t image;
    vk_finder_t finders[VK_MAX_FINDERS];
    vk_grid_t grid;
    unsigned char matrix[VK_MAX_SIDE * VK_MAX_SIDE];
    unsigned char best_matrix[VK_MAX_SIDE * VK_MAX_SIDE];
    unsigned char words[VK_MAX_WORDS];
    int count, version, ecc, mask, total, read;
    double best_score = -1.0;
    int best_size = 0;
    int shift_x, shift_y, step;

    if (pixels == 0 || out == 0 || capacity < 2) return 0;
    if (width < 21 || height < 21) return 0;

    gf_init();

    image.pixels = pixels;
    image.width = width;
    image.height = height;
    image.stride = stride > 0 ? stride : width;
    image.threshold = vk_threshold(pixels, width, height, image.stride);

    count = vk_find_finders(&image, finders, VK_MAX_FINDERS);
    VK_TRACE("[qr] porog %d, mishenej %d\n", image.threshold, count);
    if (count < 3) return 0;

    if (!vk_build_grid(finders, count, &grid)) {
        VK_TRACE("[qr] setka ne postroilas\n");
        return 0;
    }
    VK_TRACE("[qr] storona %d, shag %.2f x %.2f\n", grid.size, grid.ux, grid.vy);

    /*
     * Небольшая подгонка начала сетки. Мишени дают его с точностью до доли
     * модуля, и на дальнем краю кода эта доля превращается в промах.
     */
    {
        /*
         * Подгонка идёт в два захода. Сначала двигается только начало сетки:
         * этого хватает почти всегда и стоит двадцать пять примерок.
         *
         * Если не сошлось — подгоняется ещё и шаг. Он приходит из расстояния
         * между мишенями, а их середины найдены с точностью до доли точки;
         * на сорока модулях эта доля превращается в промах у дальнего края.
         * Второй заход дороже впятеро, поэтому и делается только при нужде:
         * на кадрах с камеры он был бы на каждом кадре.
         */
        static const double scales[5] = { 1.0, 0.995, 1.005, 0.99, 1.01 };
        static const int side_shifts[3] = { 0, -4, 4 };

        int found_size = grid.size;
        int side_index, scale_count, scale_index;

        /*
         * Сторона кода тоже примеряется — соседние снизу и сверху.
         *
         * Она выводится из ширины полос в мишени, а ширина зависит от порога
         * чёрно-белого: на снимке с тёмным фоном порог уезжает, полосы
         * кажутся шире, и сторона выходит на четыре модуля меньше настоящей.
         * Отличить верную от неверной можно только по служебным частям —
         * при неверной они не сходятся совсем.
         */
        for (side_index = 0; side_index < 3; side_index++) {
            int side = found_size + side_shifts[side_index];

            if (side < 21 || side > VK_MAX_SIDE || (side - 21) % 4 != 0) continue;

            scale_count = 1;

            for (;;) {
                for (scale_index = 0; scale_index < scale_count; scale_index++) {
                    for (step = 0; step < 25; step++) {
                        vk_grid_t candidate = grid;
                        double score, scale = scales[scale_index];

                        vk_grid_resize(&candidate, side);

                        candidate.ux *= scale; candidate.uy *= scale;
                        candidate.vx *= scale; candidate.vy *= scale;

                        shift_x = (step % 5) - 2;
                        shift_y = (step / 5) - 2;

                        candidate.ox += shift_x * 0.25 * (candidate.ux + candidate.vx);
                        candidate.oy += shift_y * 0.25 * (candidate.uy + candidate.vy);

                        vk_sample(&image, &candidate, matrix);
                        score = vk_grid_score(matrix, side);

                        if (score > best_score) {
                            best_score = score;
                            best_size = side;
                            memcpy(best_matrix, matrix, (size_t)side * side);
                        }
                    }
                }

                if (best_score >= 0.97 || scale_count == 5) break;
                scale_count = 5;
            }

            /* Верная сторона сходится почти полностью — дальше искать нечего. */
            if (best_score >= 0.97) break;
        }
    }

    VK_TRACE("[qr] sluzhebnye chasti sovpali na %.0f%% (storona %d)\n",
             best_score * 100.0, best_size);
    if (best_score < 0.9 || best_size < 21) return 0;

    grid.size = best_size;
    version = (best_size - 17) / 4;
    if (version < 1 || version > 20) return 0;

    if (!vk_read_format(best_matrix, grid.size, &ecc, &mask)) {
        VK_TRACE("[qr] format ne chitaetsya\n");
        return 0;
    }
    VK_TRACE("[qr] versiya %d, korrekciya %d, maska %d\n", version, ecc, mask);

    total = VK_TOTAL_WORDS[version];
    read = vk_read_codewords(best_matrix, grid.size, version, mask, words, VK_MAX_WORDS);
    VK_TRACE("[qr] slov snyato %d, nuzhno %d\n", read, total);
    if (read < total) return 0;

    return vk_unblock(words, total, version, out, capacity);
}
