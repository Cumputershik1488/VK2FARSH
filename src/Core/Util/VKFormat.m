//
//  VKFormat.m
//

#import "VKFormat.h"

#include <time.h>

static NSString *const VKMonthsShort[12] = {
    @"янв", @"фев", @"мар", @"апр", @"мая", @"июн",
    @"июл", @"авг", @"сен", @"окт", @"ноя", @"дек"
};

static NSString *const VKMonthsLong[12] = {
    @"января", @"февраля", @"марта", @"апреля", @"мая", @"июня",
    @"июля", @"августа", @"сентября", @"октября", @"ноября", @"декабря"
};

/// Разбор отметки времени в местное время. localtime_r, а не NSCalendar:
/// у календаря на каждый вызов уходит больше, чем на всю ячейку таблицы.
static struct tm VKBreakDown(NSTimeInterval unixTime) {
    time_t moment = (time_t)unixTime;
    struct tm parts;
    localtime_r(&moment, &parts);
    return parts;
}

NSString *VKPlural(long long count, NSString *one, NSString *few, NSString *many) {
    long long tens = count % 100;
    long long units = count % 10;

    if (tens >= 11 && tens <= 14) return many;
    if (units == 1) return one;
    if (units >= 2 && units <= 4) return few;

    return many;
}

NSString *VKFormatCount(long long value) {
    NSString *digits = [NSString stringWithFormat:@"%lld", value < 0 ? -value : value];
    NSMutableString *result = [NSMutableString string];

    NSUInteger length = digits.length;
    for (NSUInteger i = 0; i < length; i++) {
        NSUInteger left = length - i;
        // Неразрывный пробел: обычный позволил бы перенести строку внутри
        // числа, и «8 369» разъехалось бы на две строки.
        if (i > 0 && left % 3 == 0) [result appendString:@" "];
        [result appendFormat:@"%C", [digits characterAtIndex:i]];
    }

    return value < 0 ? [@"−" stringByAppendingString:result] : result;
}

NSString *VKFormatTime(NSTimeInterval unixTime) {
    struct tm parts = VKBreakDown(unixTime);
    return [NSString stringWithFormat:@"%d:%02d", parts.tm_hour, parts.tm_min];
}

/// Сколько дней назад это было. Считается по календарным суткам, а не
/// по разнице в секундах: сообщение, пришедшее в полночь, «вчерашнее»
/// уже через минуту, а не через двадцать четыре часа.
static int VKDaysAgo(NSTimeInterval unixTime) {
    struct tm then = VKBreakDown(unixTime);
    struct tm now = VKBreakDown([[NSDate date] timeIntervalSince1970]);

    if (then.tm_year == now.tm_year && then.tm_yday == now.tm_yday) return 0;

    // Разница в сутках через полдень: так не мешают ни переход на летнее
    // время, ни високосные секунды.
    struct tm thenNoon = then, nowNoon = now;
    thenNoon.tm_hour = nowNoon.tm_hour = 12;
    thenNoon.tm_min = nowNoon.tm_min = thenNoon.tm_sec = nowNoon.tm_sec = 0;

    double difference = difftime(mktime(&nowNoon), mktime(&thenNoon));
    return (int)(difference / 86400.0 + 0.5);
}

NSString *VKFormatListDate(NSTimeInterval unixTime) {
    if (unixTime <= 0) return @"";

    int days = VKDaysAgo(unixTime);
    struct tm parts = VKBreakDown(unixTime);
    struct tm now = VKBreakDown([[NSDate date] timeIntervalSince1970]);

    if (days == 0) return VKFormatTime(unixTime);
    if (days == 1) return @"вчера";

    if (parts.tm_year == now.tm_year) {
        return [NSString stringWithFormat:@"%d %@", parts.tm_mday, VKMonthsShort[parts.tm_mon]];
    }

    return [NSString stringWithFormat:@"%d %@ %d", parts.tm_mday,
            VKMonthsShort[parts.tm_mon], 1900 + parts.tm_year];
}

NSString *VKFormatFullDate(NSTimeInterval unixTime) {
    if (unixTime <= 0) return @"";

    struct tm parts = VKBreakDown(unixTime);
    struct tm now = VKBreakDown([[NSDate date] timeIntervalSince1970]);

    NSString *day;
    int days = VKDaysAgo(unixTime);

    if (days == 0) {
        day = @"сегодня";
    } else if (days == 1) {
        day = @"вчера";
    } else if (parts.tm_year == now.tm_year) {
        day = [NSString stringWithFormat:@"%d %@", parts.tm_mday, VKMonthsLong[parts.tm_mon]];
    } else {
        day = [NSString stringWithFormat:@"%d %@ %d", parts.tm_mday,
               VKMonthsLong[parts.tm_mon], 1900 + parts.tm_year];
    }

    return [NSString stringWithFormat:@"%@ в %@", day, VKFormatTime(unixTime)];
}

NSString *VKFormatDayHeader(NSTimeInterval unixTime) {
    int days = VKDaysAgo(unixTime);
    struct tm parts = VKBreakDown(unixTime);
    struct tm now = VKBreakDown([[NSDate date] timeIntervalSince1970]);

    if (days == 0) return @"сегодня";
    if (days == 1) return @"вчера";

    if (parts.tm_year == now.tm_year) {
        return [NSString stringWithFormat:@"%d %@", parts.tm_mday, VKMonthsLong[parts.tm_mon]];
    }

    return [NSString stringWithFormat:@"%d %@ %d", parts.tm_mday,
            VKMonthsLong[parts.tm_mon], 1900 + parts.tm_year];
}

NSString *VKFormatAgo(NSTimeInterval unixTime) {
    if (unixTime <= 0) return @"";

    NSTimeInterval passed = [[NSDate date] timeIntervalSince1970] - unixTime;

    // Будущее случается: часы на телефоне могут отставать от серверных.
    // Показывать «через две минуты» глупее, чем «только что».
    if (passed < 60) return @"только что";

    if (passed < 3600) {
        long long minutes = (long long)(passed / 60);
        return [NSString stringWithFormat:@"%lld %@ назад", minutes,
                VKPlural(minutes, @"минуту", @"минуты", @"минут")];
    }

    if (passed < 86400) {
        long long hours = (long long)(passed / 3600);
        return [NSString stringWithFormat:@"%lld %@ назад", hours,
                VKPlural(hours, @"час", @"часа", @"часов")];
    }

    return VKFormatFullDate(unixTime);
}

NSString *VKFormatDuration(NSInteger seconds) {
    if (seconds < 0) seconds = 0;

    NSInteger hours = seconds / 3600;
    NSInteger minutes = (seconds / 60) % 60;
    NSInteger rest = seconds % 60;

    if (hours > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld",
                (long)hours, (long)minutes, (long)rest];
    }

    return [NSString stringWithFormat:@"%ld:%02ld", (long)minutes, (long)rest];
}

NSString *VKFormatPlainText(NSString *text) {
    if (text.length == 0) return text;

    // Быстрый выход: скобок нет — и делать нечего. Текстов через это проходят
    // сотни на каждый список, и разбирать их зря не стоит.
    if ([text rangeOfString:@"["].location == NSNotFound) return text;

    NSMutableString *result = [NSMutableString stringWithCapacity:text.length];
    NSUInteger position = 0;
    NSUInteger length = text.length;

    while (position < length) {
        NSRange rest = NSMakeRange(position, length - position);
        NSRange open = [text rangeOfString:@"[" options:0 range:rest];

        if (open.location == NSNotFound) {
            [result appendString:[text substringWithRange:rest]];
            break;
        }

        [result appendString:[text substringWithRange:
                              NSMakeRange(position, open.location - position)]];

        NSRange tail = NSMakeRange(open.location + 1, length - open.location - 1);
        NSRange close = [text rangeOfString:@"]" options:0 range:tail];

        if (close.location == NSNotFound) {
            // Скобка не закрыта — значит, это не разметка, а просто скобка.
            [result appendString:[text substringWithRange:tail]];
            break;
        }

        {
            NSRange inside = NSMakeRange(open.location + 1,
                                         close.location - open.location - 1);
            NSString *body = [text substringWithRange:inside];
            NSRange bar = [body rangeOfString:@"|"];

            NSArray *parts = [body componentsSeparatedByString:@"|"];

            /*
             * Разметка бывает двух видов, и это выяснилось на живом тексте.
             *
             * Обычная — из двух частей: `[id123|Илья]`, где вторая часть
             * и есть подпись.
             *
             * И трёхчастная, которой ВКонтакте отмечает ссылки с меткой
             * рекламы: `[#alias|vk.cc/d1NmrA|https://vk.cc/d1NmrA]` —
             * сначала слово `#alias`, потом укороченная подпись, потом
             * настоящий адрес. Правило «взять всё после первой палки»
             * выдавало из неё `vk.cc/d1NmrA|https://vk.cc/d1NmrA`: адрес,
             * палка и снова адрес, слипшиеся в одну строку. Именно это
             * и было видно в ленте.
             *
             * Из трёхчастной берём адрес, а не подпись: подпись
             * укорочена многоточием («ali.click/boqhl1w?er...»), нажать
             * на неё всё равно нельзя, а по адресу можно и перейти.
             */
            if (parts.count >= 3 && [[parts objectAtIndex:0] hasPrefix:@"#"]) {
                [result appendString:[parts lastObject]];
            } else if (bar.location != NSNotFound) {
                [result appendString:[body substringFromIndex:bar.location + 1]];
            } else {
                // Без палки это обычные скобки в тексте — оставляем как есть.
                [result appendFormat:@"[%@]", body];
            }

            position = close.location + 1;
        }
    }

    return result;
}

NSString *VKFormatBytes(unsigned long long bytes) {
    if (bytes < 1024) return [NSString stringWithFormat:@"%llu Б", bytes];

    double value = (double)bytes / 1024.0;
    if (value < 1024.0) return [NSString stringWithFormat:@"%.0f КБ", value];

    value /= 1024.0;
    if (value < 1024.0) return [NSString stringWithFormat:@"%.1f МБ", value];

    return [NSString stringWithFormat:@"%.1f ГБ", value / 1024.0];
}
