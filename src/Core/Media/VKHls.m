//
//  VKHls.m
//

#import "VKHls.h"

#include <openssl/evp.h>

/// Сколько кусков берём самое большее. Час музыки — это триста кусков
/// по десять секунд; больше в одной песне не бывает, а бесконечный
/// плейлист (прямой эфир) качать нечего.
static const NSUInteger VKHlsMaxSegments = 400;

@implementation VKHls

+ (BOOL)looksLikePlaylist:(NSData *)data {
    if (data.length < 7) return NO;

    const char *bytes = (const char *)data.bytes;

    // Метка стоит в самом начале файла и ни в одном звуковом формате
    // не встречается: MP3 начинается с 0xFF или с «ID3», AAC — с 0xFF.
    return strncmp(bytes, "#EXTM3U", 7) == 0;
}

#pragma mark - Адреса

/// Приведение адреса куска к полному. В плейлистах ВКонтакте встречаются
/// все три вида: полный, от корня узла и просто имя файла рядом.
+ (NSString *)resolve:(NSString *)reference against:(NSString *)base {
    if ([reference hasPrefix:@"http://"] || [reference hasPrefix:@"https://"]) {
        return reference;
    }

    NSURL *baseURL = [NSURL URLWithString:base];
    if (baseURL == nil) return nil;

    NSURL *resolved = [NSURL URLWithString:reference relativeToURL:baseURL];
    return [[resolved absoluteURL] absoluteString];
}

#pragma mark - Расшифровка

/**
 * Кусок, зашифрованный по-настоящему: AES-128 в режиме CBC.
 *
 * Дополнение здесь снимается вручную, а не средствами OpenSSL. Причина
 * в том, что куски плейлиста расшифровываются каждый сам по себе,
 * и последний блок каждого куска дополнен по PKCS#7 — но у ВКонтакте
 * попадаются куски и без дополнения, ровно по границе блока. EVP в этом
 * случае отвечает отказом на EVP_DecryptFinal_ex и теряет весь кусок,
 * поэтому дополнение выключено, а лишние байты отрезаются по проверке.
 */
+ (NSData *)decrypt:(NSData *)data key:(NSData *)key iv:(NSData *)iv {
    if (key.length != 16 || data.length == 0 || (data.length % 16) != 0) return nil;

    unsigned char vector[16];
    memset(vector, 0, sizeof(vector));
    if (iv.length >= 16) memcpy(vector, iv.bytes, 16);

    EVP_CIPHER_CTX *context = EVP_CIPHER_CTX_new();
    if (context == NULL) return nil;

    NSMutableData *plain = [NSMutableData dataWithLength:data.length + 16];
    int written = 0;
    int tail = 0;

    BOOL ok = EVP_DecryptInit_ex(context, EVP_aes_128_cbc(), NULL,
                                 (const unsigned char *)key.bytes, vector) == 1;
    if (ok) EVP_CIPHER_CTX_set_padding(context, 0);

    if (ok) {
        ok = EVP_DecryptUpdate(context, (unsigned char *)plain.mutableBytes, &written,
                               (const unsigned char *)data.bytes, (int)data.length) == 1;
    }
    if (ok) {
        ok = EVP_DecryptFinal_ex(context,
                                 (unsigned char *)plain.mutableBytes + written, &tail) == 1;
    }

    EVP_CIPHER_CTX_free(context);
    if (!ok) return nil;

    [plain setLength:(NSUInteger)(written + tail)];

    // Снимаем дополнение PKCS#7, но только если оно осмысленно: последний
    // байт от 1 до 16 и столько же таких же байтов подряд.
    const unsigned char *bytes = (const unsigned char *)plain.bytes;
    NSUInteger length = plain.length;

    if (length >= 16) {
        unsigned char pad = bytes[length - 1];

        if (pad >= 1 && pad <= 16 && pad <= length) {
            BOOL uniform = YES;
            for (NSUInteger i = 0; i < pad; i++) {
                if (bytes[length - 1 - i] != pad) { uniform = NO; break; }
            }
            if (uniform) [plain setLength:length - pad];
        }
    }

    return plain;
}

/// Вектор из номера куска: так велит стандарт, когда в #EXT-X-KEY нет IV.
/// Номер кладётся в последние восемь байт, старшим байтом вперёд.
+ (NSData *)vectorFromSequence:(unsigned long long)sequence {
    unsigned char vector[16];
    memset(vector, 0, sizeof(vector));

    for (int i = 0; i < 8; i++) {
        vector[15 - i] = (unsigned char)((sequence >> (8 * i)) & 0xFF);
    }

    return [NSData dataWithBytes:vector length:sizeof(vector)];
}

/// Шестнадцатеричная строка вида 0x00112233… из #EXT-X-KEY.
+ (NSData *)vectorFromHex:(NSString *)text {
    NSString *digits = [text lowercaseString];
    if ([digits hasPrefix:@"0x"]) digits = [digits substringFromIndex:2];
    if (digits.length < 32) return nil;

    NSMutableData *bytes = [NSMutableData dataWithLength:16];
    unsigned char *out = (unsigned char *)bytes.mutableBytes;

    for (NSUInteger i = 0; i < 16; i++) {
        unsigned int value = 0;
        NSString *pair = [digits substringWithRange:NSMakeRange(i * 2, 2)];

        if (![[NSScanner scannerWithString:pair] scanHexInt:&value]) return nil;
        out[i] = (unsigned char)value;
    }

    return bytes;
}

#pragma mark - Разбор строки #EXT-X-KEY

/// Значение поля вида ИМЯ=значение или ИМЯ="значение" в строке-атрибуте.
+ (NSString *)attribute:(NSString *)name from:(NSString *)line {
    NSRange found = [line rangeOfString:[name stringByAppendingString:@"="]];
    if (found.location == NSNotFound) return nil;

    NSString *rest = [line substringFromIndex:found.location + found.length];

    if ([rest hasPrefix:@"\""]) {
        rest = [rest substringFromIndex:1];
        NSRange quote = [rest rangeOfString:@"\""];
        return quote.location != NSNotFound ? [rest substringToIndex:quote.location] : rest;
    }

    NSRange comma = [rest rangeOfString:@","];
    return comma.location != NSNotFound ? [rest substringToIndex:comma.location] : rest;
}

#pragma mark - MPEG-TS

/**
 * Вынуть звук из транспортного потока.
 *
 * Поток — это пакеты ровно по 188 байт, каждый начинается с 0x47.
 * В четырёх служебных байтах лежат номер потока (PID), признак начала
 * порции и длина необязательного «поля адаптации», которое надо
 * перешагнуть. Внутри собираются порции PES; звуковой поток узнаётся
 * по номеру 0xC0–0xDF в заголовке порции, а после заголовка идут уже
 * обычные кадры MP3 или AAC.
 *
 * Разбор таблиц PAT и PMT сознательно пропущен: в куске от ВКонтакте
 * звуковая дорожка ровно одна, и найти её по номеру порции и проще,
 * и надёжнее, чем идти через две таблицы ради того же ответа.
 */
+ (NSData *)elementaryStreamFromTransport:(NSData *)transport {
    const unsigned char *bytes = (const unsigned char *)transport.bytes;
    NSUInteger length = transport.length;

    if (length < 188 || bytes[0] != 0x47) return nil;

    NSMutableData *audio = [NSMutableData dataWithCapacity:length];
    int audioPid = -1;

    for (NSUInteger offset = 0; offset + 188 <= length; offset += 188) {
        const unsigned char *packet = bytes + offset;
        if (packet[0] != 0x47) continue;            // рассинхронизация — пропускаем пакет

        BOOL start = (packet[1] & 0x40) != 0;
        int pid = ((packet[1] & 0x1F) << 8) | packet[2];
        int adaptation = (packet[3] >> 4) & 0x03;

        NSUInteger payload = 4;

        if (adaptation & 0x02) {
            payload += 1 + packet[4];               // длина поля адаптации и оно само
            if (payload >= 188) continue;
        }
        if (!(adaptation & 0x01)) continue;         // полезной нагрузки нет вовсе

        NSUInteger size = 188 - payload;
        const unsigned char *data = packet + payload;

        if (start && size > 9 &&
            data[0] == 0x00 && data[1] == 0x00 && data[2] == 0x01) {
            unsigned char stream = data[3];

            // Звуковые порции — 0xC0…0xDF. Первую найденную дорожку
            // и берём: вторая в музыкальном куске не встречается.
            if (stream >= 0xC0 && stream <= 0xDF) {
                if (audioPid < 0) audioPid = pid;
                if (pid != audioPid) continue;

                NSUInteger header = 9 + data[8];    // до конца заголовка PES
                if (header >= size) continue;

                [audio appendBytes:(data + header) length:(size - header)];
                continue;
            }

            if (pid == audioPid) continue;          // чужая порция на нашем номере
            continue;
        }

        if (audioPid >= 0 && pid == audioPid) {
            [audio appendBytes:data length:size];
        }
    }

    return audio.length > 0 ? audio : nil;
}

#pragma mark - Разбор для раздачи

+ (NSData *)decryptSegment:(NSData *)data key:(NSData *)key iv:(NSData *)iv {
    return [self decrypt:data key:key iv:iv];
}

+ (NSDictionary *)prepareStreamFromPlaylist:(NSData *)playlist
                                    address:(NSString *)address
                                     prefix:(NSString *)prefix {
    NSString *text = [[NSString alloc] initWithData:playlist encoding:NSUTF8StringEncoding];
    if (text == nil) {
        text = [[NSString alloc] initWithData:playlist encoding:NSISOLatin1StringEncoding];
    }
    if (text.length == 0) return nil;

    NSArray *lines = [text componentsSeparatedByString:@"\n"];

    NSMutableString *rewritten = [NSMutableString string];
    NSMutableArray *segments = [NSMutableArray array];
    NSMutableDictionary *keys = [NSMutableDictionary dictionary];

    NSData *currentKey = nil;
    NSData *currentVector = nil;
    BOOL encrypted = NO;
    BOOL master = NO;

    unsigned long long sequence = 0;

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *line = [[lines objectAtIndex:i]
                          stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length == 0) continue;

        if ([line hasPrefix:@"#EXT-X-STREAM-INF"]) {
            // Это список качеств: сами куски лежат в другом плейлисте.
            master = YES;
            continue;
        }

        if (master && ![line hasPrefix:@"#"]) {
            NSString *variant = [self resolve:line against:address];
            if (variant == nil) return nil;

            return [NSDictionary dictionaryWithObject:variant forKey:@"variant"];
        }

        if ([line hasPrefix:@"#EXT-X-MEDIA-SEQUENCE:"]) {
            sequence = (unsigned long long)[[line substringFromIndex:22] longLongValue];
            [rewritten appendFormat:@"%@\n", line];
            continue;
        }

        if ([line hasPrefix:@"#EXT-X-KEY:"]) {
            NSString *method = [self attribute:@"METHOD" from:line];
            encrypted = (method != nil
                         && [method rangeOfString:@"AES-128"].location != NSNotFound);

            currentKey = nil;
            currentVector = nil;

            // Строка с ключом в переписанный плейлист не попадает:
            // проигрыватель получит куски уже расшифрованными, а ходить
            // за ключом сам он всё равно не сможет — ключ отдают только
            // по нашему TLS.
            if (!encrypted) continue;

            NSString *keyAddress = [self resolve:[self attribute:@"URI" from:line]
                                         against:address];
            if (keyAddress == nil) continue;

            currentKey = [keys objectForKey:keyAddress];

            if (currentKey == nil) {
                NSData *fetched = [VKHttp dataWithContentsOfURLString:keyAddress];

                if (fetched.length != 16) {
                    NSLog(@"[VK2U/HLS] ключ не тех размеров (%lu байт)",
                          (unsigned long)fetched.length);
                    continue;
                }

                currentKey = fetched;
                [keys setObject:fetched forKey:keyAddress];
            }

            NSString *vector = [self attribute:@"IV" from:line];
            currentVector = vector != nil ? [self vectorFromHex:vector] : nil;
            continue;
        }

        if ([line hasPrefix:@"#"]) {
            [rewritten appendFormat:@"%@\n", line];
            continue;
        }

        NSString *segmentAddress = [self resolve:line against:address];
        if (segmentAddress == nil) continue;

        NSUInteger index = segments.count;

        NSData *vector = currentVector != nil
            ? currentVector : [self vectorFromSequence:sequence + index];

        NSMutableDictionary *segment = [NSMutableDictionary dictionary];
        [segment setObject:segmentAddress forKey:@"address"];
        [segment setObject:vector forKey:@"iv"];
        if (encrypted && currentKey != nil) [segment setObject:currentKey forKey:@"key"];

        [segments addObject:segment];
        [rewritten appendFormat:@"%@/%lu.ts\n", prefix, (unsigned long)index];
    }

    if (segments.count == 0) {
        NSLog(@"[VK2U/HLS] в плейлисте не нашлось ни одного куска");
        return nil;
    }

    return [NSDictionary dictionaryWithObjectsAndKeys:
            rewritten, @"playlist", segments, @"segments", nil];
}

#pragma mark - Сборка

+ (NSData *)audioFromPlaylist:(NSData *)playlist
                      address:(NSString *)address
                     progress:(VKHttpProgress)progress {
    NSString *text = [[NSString alloc] initWithData:playlist encoding:NSUTF8StringEncoding];
    if (text == nil) {
        text = [[NSString alloc] initWithData:playlist encoding:NSISOLatin1StringEncoding];
    }
    if (text.length == 0) return nil;

    NSArray *lines = [text componentsSeparatedByString:@"\n"];

    NSMutableData *collected = [NSMutableData data];
    NSMutableDictionary *keys = [NSMutableDictionary dictionary];   // адрес ключа → 16 байт

    NSData *currentKey = nil;
    NSData *currentVector = nil;
    BOOL encrypted = NO;

    unsigned long long sequence = 0;
    NSUInteger taken = 0;
    BOOL described = NO;

    for (NSUInteger i = 0; i < lines.count; i++) {
        NSString *line = [[lines objectAtIndex:i]
                          stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (line.length == 0) continue;

        if ([line hasPrefix:@"#EXT-X-MEDIA-SEQUENCE:"]) {
            sequence = (unsigned long long)[[line substringFromIndex:22] longLongValue];
            continue;
        }

        if ([line hasPrefix:@"#EXT-X-KEY:"]) {
            NSString *method = [self attribute:@"METHOD" from:line];
            encrypted = (method != nil && [method rangeOfString:@"AES-128"].location != NSNotFound);

            currentKey = nil;
            currentVector = nil;

            if (!encrypted) continue;

            NSString *keyAddress = [self resolve:[self attribute:@"URI" from:line]
                                         against:address];
            if (keyAddress == nil) continue;

            currentKey = [keys objectForKey:keyAddress];

            if (currentKey == nil) {
                // Ключ — те же шестнадцать байт для всех кусков подряд,
                // поэтому качается один раз и запоминается.
                NSData *fetched = [VKHttp dataWithContentsOfURLString:keyAddress];

                if (fetched.length != 16) {
                    NSLog(@"[VK2U/HLS] ключ не тех размеров (%lu байт): %@",
                          (unsigned long)fetched.length, keyAddress);
                    continue;
                }

                currentKey = fetched;
                [keys setObject:fetched forKey:keyAddress];
            }

            NSString *vector = [self attribute:@"IV" from:line];
            currentVector = vector != nil ? [self vectorFromHex:vector] : nil;
            continue;
        }

        if ([line hasPrefix:@"#"]) continue;        // прочие указания нам не нужны

        // Всё, что не начинается с решётки, — адрес куска. Либо, если это
        // список качеств, адрес другого плейлиста.
        NSString *segmentAddress = [self resolve:line against:address];
        if (segmentAddress == nil) continue;

        if (taken >= VKHlsMaxSegments) {
            NSLog(@"[VK2U/HLS] кусков больше %lu — дальше не беру",
                  (unsigned long)VKHlsMaxSegments);
            break;
        }

        NSData *segment = [VKHttp dataWithContentsOfURLString:segmentAddress];

        if (segment.length == 0) {
            NSLog(@"[VK2U/HLS] кусок не скачался: %@", segmentAddress);
            return nil;
        }

        // Плейлист качеств: внутри оказался ещё один плейлист. Такое
        // бывает у видео, у музыки — почти никогда, но проверка дешёвая.
        if ([self looksLikePlaylist:segment]) {
            if (taken > 0) break;
            return [self audioFromPlaylist:segment address:segmentAddress progress:progress];
        }

        if (encrypted && currentKey != nil) {
            NSData *vector = currentVector != nil
                ? currentVector : [self vectorFromSequence:sequence + taken];

            NSData *plain = [self decrypt:segment key:currentKey iv:vector];

            if (plain == nil) {
                NSLog(@"[VK2U/HLS] кусок %lu не расшифровался", (unsigned long)taken);
                return nil;
            }

            segment = plain;
        }

        if (!described) {
            described = YES;
            NSLog(@"[VK2U/HLS] куски %@, первый %lu байт",
                  encrypted ? @"зашифрованы" : @"открытые", (unsigned long)segment.length);
        }

        [collected appendData:segment];
        taken++;

        if (progress != nil) progress((unsigned long long)collected.length, 0);
    }

    if (collected.length == 0) {
        NSLog(@"[VK2U/HLS] в плейлисте не нашлось ни одного куска");
        return nil;
    }

    NSData *audio = [self elementaryStreamFromTransport:collected];

    if (audio == nil) {
        // Куски бывают и без контейнера — просто кадрами MP3 подряд.
        // Тогда склеенное уже готово к проигрыванию.
        NSLog(@"[VK2U/HLS] %lu кусков, %lu КБ, без контейнера",
              (unsigned long)taken, (unsigned long)(collected.length / 1024));
        return collected;
    }

    NSLog(@"[VK2U/HLS] %lu кусков, звук %lu КБ из %lu КБ потока",
          (unsigned long)taken, (unsigned long)(audio.length / 1024),
          (unsigned long)(collected.length / 1024));

    return audio;
}

@end
