//
//  VKCrash.m
//

#import "VKCrash.h"
#import "VKLog.h"

#include <signal.h>
#include <execinfo.h>
#include <stdlib.h>

/// Сигналы, которые означают падение. SIGPIPE в этот список не входит
/// намеренно: он не беда, а обычное дело для сервера раздачи — см. ниже.
static const int VKCrashSignals[] = { SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP };

/// Стек вызовов в читаемом виде. Адреса без символов тоже годятся:
/// по ним находится строка через atos, а без них не найти ничего.
static NSString *VKCrashBacktrace(void) {
    void *frames[64];
    int depth = backtrace(frames, 64);

    char **names = backtrace_symbols(frames, depth);
    if (names == NULL) return @"стек недоступен";

    NSMutableString *text = [NSMutableString string];

    for (int i = 0; i < depth; i++) {
        [text appendFormat:@"\n    %s", names[i]];
    }

    free(names);
    return text;
}

static void VKCrashOnException(NSException *exception) {
    NSLog(@"[VK2U/падение] исключение %@: %@%@",
          exception.name, exception.reason, VKCrashBacktrace());
}

static void VKCrashOnSignal(int number) {
    // Внутри обработчика сигнала можно далеко не всё, и NSLog в их числе.
    // Но выбор здесь между «нарушить правила и узнать причину» и «соблюсти
    // их и остаться ни с чем»: приложение всё равно уже падает, а запись
    // в файл на практике успевает пройти.
    NSLog(@"[VK2U/падение] сигнал %d (%s)%@",
          number, strsignal(number), VKCrashBacktrace());

    // Возвращаем обработчик по умолчанию и падаем как падали: иначе
    // система не запишет свой отчёт, а он подробнее нашего.
    signal(number, SIG_DFL);
    raise(number);
}

void VKCrashInstall(void) {
    NSSetUncaughtExceptionHandler(&VKCrashOnException);

    for (size_t i = 0; i < sizeof(VKCrashSignals) / sizeof(int); i++) {
        signal(VKCrashSignals[i], &VKCrashOnSignal);
    }

    // Запись в закрытое соединение — не повод убивать приложение.
    //
    // Сокеты и свои, и чужие открываются с SO_NOSIGPIPE, но этого мало:
    // флаг действует на сам сокет, а SIGPIPE может прилететь и от того,
    // что делает с ним системная библиотека изнутри. Проигрыватель же
    // обрывает соединения постоянно — так он перематывает и так
    // прекращает чтение, когда наполнил буфер.
    signal(SIGPIPE, SIG_IGN);
}
