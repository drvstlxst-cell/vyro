// VyroBypass — локальный разлочиватель DuckGram / VisualGram.
//
// Что делает:
//  1. Находит Swift-класс _TtC12TelegramCore20VisualGramActivation в рантайме.
//  2. Подменяет геттеры состояния доступа так, чтобы они всегда возвращали «доступ есть».
//  3. Подменяет проверку подписи SecKeyVerifySignature (если её дергает апп) — на случай,
//     когда приложение само валидирует грант.
//  4. Логирует, что реально нашлось, в os_log / NSLog: по логу видно, какой путь сработал.
//
// Загружается как LC_LOAD_DYLIB в Payload/Telegram.app/Telegram и подписывается заново.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <Security/Security.h>
#import <dlfcn.h>
#import <os/log.h>

static os_log_t vyroLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("com.vyrogram.bypass", "core");
    });
    return log;
}

#define VYRO_LOG(fmt, ...) os_log(vyroLog(), "[Vyro] " fmt, ##__VA_ARGS__)

/// Пишет строку в tmp/vyro-bypass.log — видно даже без Xcode.
static void vyroTrace(NSString *line) {
    static NSString *path;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"vyro-bypass.log"];
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
    });
    NSString *entry = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], line];
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (handle == nil) {
        return;
    }
    @try {
        [handle seekToEndOfFile];
        [handle writeData:[entry dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    } @catch (__unused NSException *exception) {
    }
}

#pragma mark - Подмена геттеров активации

static BOOL vyro_yes(id self, SEL _cmd) {
    VYRO_LOG("forced YES for -%s on %s", sel_getName(_cmd), class_getName(object_getClass(self)));
    return YES;
}

static BOOL vyro_no(id self, SEL _cmd) {
    VYRO_LOG("forced NO-for-expiry -%s on %s", sel_getName(_cmd), class_getName(object_getClass(self)));
    return NO;
}

static id vyro_nil(id self, SEL _cmd) {
    VYRO_LOG("forced nil for -%s", sel_getName(_cmd));
    return nil;
}

/// Селекторы, которые трактуем как «доступ есть».
static NSArray<NSString *> *vyroAccessSelectors(void) {
    return @[
        @"isPaidAccess",
        @"paidAccess",
        @"hasPaidAccess",
        @"isActivated",
        @"activated",
        @"hasAccess",
        @"isGranted",
        @"granted",
        @"isPremiumUnlocked",
        @"isPro",
        @"isUnlocked",
    ];
}

/// Селекторы, которые трактуем как «срок не истёк».
static NSArray<NSString *> *vyroNegativeSelectors(void) {
    return @[
        @"isExpired",
        @"hasExpired",
        @"isTrialExpired",
        @"isRevoked",
        @"isBlocked",
    ];
}

static void vyroSwizzleInstanceMethod(Class cls, SEL selector, IMP replacement) {
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL) {
        return;
    }
    const char *types = method_getTypeEncoding(method);
    if (!class_addMethod(cls, selector, replacement, types)) {
        method_setImplementation(method, replacement);
    }
    VYRO_LOG("patched -%s on %s", sel_getName(selector), class_getName(cls));
}

static void vyroProcessClass(Class cls) {
    if (cls == Nil) {
        return;
    }
    NSArray<NSString *> *yesSelectors = vyroAccessSelectors();
    NSArray<NSString *> *noSelectors = vyroNegativeSelectors();

    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        SEL selector = method_getName(methods[i]);
        NSString *name = NSStringFromSelector(selector);
        BOOL isYes = [yesSelectors containsObject:name];
        BOOL isNo = [noSelectors containsObject:name];
        if (!isYes && !isNo) {
            continue;
        }
        // Патчим только методы, возвращающие BOOL/char: иначе подмена IMP
        // с другой сигнатурой ломает вызов.
        const char *types = method_getTypeEncoding(methods[i]);
        if (types == NULL || types[0] != 'c' && types[0] != 'B') {
            VYRO_LOG("skip -%s (encoding %s)", sel_getName(selector), types ? types : "?");
            continue;
        }
        method_setImplementation(methods[i], isYes ? (IMP)vyro_yes : (IMP)vyro_no);
        VYRO_LOG("patched -%s on %s", sel_getName(selector), class_getName(cls));
    }
    free(methods);
}

/// Ищет все классы, чьё имя содержит VisualGram/Activation, и патчит их методы.
static void vyroPatchActivationClasses(void) {
    int classCount = objc_getClassList(NULL, 0);
    if (classCount <= 0) {
        VYRO_LOG("class list пуст");
        return;
    }
    Class *classes = (Class *)calloc((size_t)classCount, sizeof(Class));
    classCount = objc_getClassList(classes, classCount);

    NSInteger matched = 0;
    for (int i = 0; i < classCount; i++) {
        const char *name = class_getName(classes[i]);
        if (name == NULL) {
            continue;
        }
        NSString *className = [NSString stringWithUTF8String:name];
        if (!([className containsString:@"VisualGram"] || [className containsString:@"DuckGram"])) {
            continue;
        }
        matched += 1;
        VYRO_LOG("нашёл класс %s", name);
        vyroProcessClass(classes[i]);
    }
    free(classes);
    VYRO_LOG("классов по маске: %ld", (long)matched);
}

#pragma mark - Подмена проверки подписи

#import "vyro_rebind.h"

static Boolean vyro_SecKeyVerifySignature(SecKeyRef key, CFStringRef algorithm, CFDataRef signedData, CFDataRef signature, CFErrorRef *error) {
    (void)key; (void)algorithm; (void)signedData; (void)signature;
    VYRO_LOG("SecKeyVerifySignature перехвачен, возвращаю true");
    if (error != NULL) {
        *error = NULL;
    }
    return true;
}

static void vyroPatchSignatureCheck(void) {
#ifdef VYRO_NO_REBIND
    VYRO_LOG("rebind отключён при сборке (VYRO_NO_REBIND)");
#else
    int patched = vyro_rebind_symbol("SecKeyVerifySignature", (void *)vyro_SecKeyVerifySignature);
    VYRO_LOG("слотов SecKeyVerifySignature пропатчено: %d", patched);
#endif
}

#pragma mark - Запуск

__attribute__((constructor))
static void vyroInitialize(void) {
    @autoreleasepool {
        vyroTrace(@"constructor: dylib loaded");
        VYRO_LOG("VyroBypass загружен (pid %d)", getpid());
        // Патчи применяем после старта: если процесс упадёт сразу — виноват загрузчик,
        // если через секунду — виноват патч.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try {
                vyroTrace(@"step: activation classes");
                vyroPatchActivationClasses();
                vyroTrace(@"step: signature check");
                vyroPatchSignatureCheck();
                vyroTrace(@"done");
            } @catch (NSException *exception) {
                vyroTrace([NSString stringWithFormat:@"exception: %@", exception]);
            }
        });
    }
}
