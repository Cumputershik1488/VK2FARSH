//
//  VKLog.m
//

#import "VKLog.h"

// Здесь и только здесь NSLog должен остаться самим собой: иначе запись
// в файл вызывала бы саму себя.
//
// Отменять подмену приходится именно так, а не признаком до #import:
// заголовок подключается флагом -include (см. Makefile), то есть до первой
// строки этого файла, и к моменту, когда компилятор доходит сюда, макрос
// уже объявлен. Без #undef получается бесконечная рекурсия — компилятор
// её замечает и отказывается собирать.
#undef NSLog

#include <stdio.h>

static NSString *const VKLogFileName = @"vk2u.log";
static NSString *const VKLogSettingKey = @"logToFile";

/// Больше мегабайта журнал не растёт: он лежит в открытой наружу папке,
/// а телефоны, на которых это приложение имеет смысл, и так не изобилуют
/// местом. При переполнении файл начинается заново — хвост важнее начала.
///
/// В отладочной сборке предел выше: туда выписываются ответы сервера
/// целиком (см. VKApi.m), а ответ одной только ленты — под сотню
/// килобайт. С прежним мегабайтом журнал обнулялся бы прямо посреди
/// того ответа, ради которого его и собирали.
#ifdef VK2U_DEBUG
static const unsigned long long VKLogMaxSize = 16 * 1024 * 1024;
#else
static const unsigned long long VKLogMaxSize = 1024 * 1024;
#endif

/// Минус один — «ещё не спрашивали у настроек».
static int gLogToFile = -1;

BOOL VKLogToFileEnabled(void) {
#ifndef VK2U_DEBUG
    /*
     * В обычной сборке журнала в файл нет вовсе.
     *
     * Управлять им оттуда нечем — раздел «Журнал» показывается только
     * в отладочной сборке (см. VKAboutViewController), — а писать в файл
     * имена собеседников и адреса вложений без ведома человека и без
     * возможности это выключить нельзя.
     *
     * NSLog при этом остаётся: он никуда не сохраняется и виден только
     * тому, кто смотрит консоль устройства.
     */
    return NO;
#else
    if (gLogToFile < 0) {
        id value = [[NSUserDefaults standardUserDefaults] objectForKey:VKLogSettingKey];
        gLogToFile = (value == nil) ? 1 : ([value boolValue] ? 1 : 0);
    }
    return gLogToFile != 0;
#endif
}

void VKLogSetToFileEnabled(BOOL enabled) {
    gLogToFile = enabled ? 1 : 0;

    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:VKLogSettingKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

NSString *VKLogPath(void) {
    static NSString *path = nil;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        NSArray *folders = NSSearchPathForDirectoriesInDomains(
            NSDocumentDirectory, NSUserDomainMask, YES);
        if (folders.count > 0) {
            path = [[folders objectAtIndex:0] stringByAppendingPathComponent:VKLogFileName];
        }
    });

    return path;
}

/// Очередь у записи своя и последовательная: журнал пишется из всех потоков
/// сразу — из сети, из разбора ответов, из интерфейса, — и без очереди строки
/// перемешивались бы посередине.
static dispatch_queue_t VKLogQueue(void) {
    static dispatch_queue_t queue = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("ru.computershik.vk2u.log", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static void VKLogAppend(NSString *line) {
    NSString *path = VKLogPath();
    if (path == nil) return;

    dispatch_async(VKLogQueue(), ^{
        NSFileManager *files = [NSFileManager defaultManager];

        if (![files fileExistsAtPath:path]) {
            [files createFileAtPath:path contents:nil attributes:nil];
        }

        NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
        if (handle == nil) return;

        unsigned long long size = [handle seekToEndOfFile];
        if (size > VKLogMaxSize) {
            [handle truncateFileAtOffset:0];
        }

        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    });
}

void VKLogWrite(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    NSLog(@"%@", text);

    if (!VKLogToFileEnabled()) return;

    // Дата форматируется вручную, а не через NSDateFormatter: тот на каждый
    // вызов читает настройки страны и языка, а строк в журнале бывает
    // несколько десятков в секунду.
    time_t now = time(NULL);
    struct tm parts;
    localtime_r(&now, &parts);

    NSString *line = [NSString stringWithFormat:@"%02d:%02d:%02d  %@\n",
                      parts.tm_hour, parts.tm_min, parts.tm_sec, text];

    VKLogAppend(line);
}

NSString *VKLogContents(void) {
    NSString *path = VKLogPath();
    if (path == nil) return @"";

    NSString *text = [NSString stringWithContentsOfFile:path
                                               encoding:NSUTF8StringEncoding
                                                  error:NULL];
    return text != nil ? text : @"";
}

unsigned long long VKLogSize(void) {
    NSString *path = VKLogPath();
    if (path == nil) return 0;

    NSDictionary *attributes = [[NSFileManager defaultManager]
                                attributesOfItemAtPath:path error:NULL];
    return [[attributes objectForKey:NSFileSize] unsignedLongLongValue];
}

void VKLogClear(void) {
    NSString *path = VKLogPath();
    if (path == nil) return;

    dispatch_async(VKLogQueue(), ^{
        [[NSFileManager defaultManager] removeItemAtPath:path error:NULL];
    });
}
