// VyroDump — разведчик: дампит API классов VisualGram/DuckGram и разом
// включает всё, что выглядит как булев флаг доступа.
//
// Пишет tmp/vyro-dump.txt: имя класса, свойства, методы с кодировками типов.
// По этому файлу видно, какой селектор реально отдаёт «срок доступа истёк»
// и что подменять в финальной сборке.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <unistd.h>

static NSString *vyroDumpPath(void) {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:@"vyro-dump.txt"];
}

static void vyroAppend(NSString *text) {
    NSString *path = vyroDumpPath();
    NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
    if (handle == nil) {
        [[NSFileManager defaultManager] createFileAtPath:path contents:nil attributes:nil];
        handle = [NSFileHandle fileHandleForWritingAtPath:path];
    }
    if (handle == nil) {
        return;
    }
    @try {
        [handle seekToEndOfFile];
        [handle writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
        [handle closeFile];
    } @catch (__unused NSException *exception) {
    }
}

static BOOL vyro_yes(id self, SEL _cmd) {
    vyroAppend([NSString stringWithFormat:@"CALL forced YES -%@\n", NSStringFromSelector(_cmd)]);
    return YES;
}

static BOOL vyroLooksLikeFlag(NSString *name) {
    NSString *lower = [name lowercaseString];
    NSArray<NSString *> *needles = @[
        @"activat", @"access", @"active", @"valid", @"paid", @"premium",
        @"pro", @"unlock", @"grant", @"expired", @"trial", @"license", @"subscri",
    ];
    for (NSString *needle in needles) {
        if ([lower containsString:needle]) {
            return YES;
        }
    }
    return NO;
}

static void vyroDumpClass(Class cls) {
    NSString *className = [NSString stringWithUTF8String:class_getName(cls)];
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"\n=== %@ ===\n", className];

    unsigned int propCount = 0;
    objc_property_t *props = class_copyPropertyList(cls, &propCount);
    for (unsigned int i = 0; i < propCount; i++) {
        [out appendFormat:@"  prop %s : %s\n", property_getName(props[i]), property_getAttributes(props[i])];
    }
    free(props);

    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        SEL selector = method_getName(methods[i]);
        const char *types = method_getTypeEncoding(methods[i]);
        [out appendFormat:@"  -%s  %s\n", sel_getName(selector), types ? types : "?"];
    }
    free(methods);
    vyroAppend(out);
}

static void vyroRun(void) {
    vyroAppend([NSString stringWithFormat:@"\n##### dump start pid=%d\n", getpid()]);

    int classCount = objc_getClassList(NULL, 0);
    Class *classes = (Class *)calloc((size_t)classCount, sizeof(Class));
    classCount = objc_getClassList(classes, classCount);

    NSInteger matched = 0;
    NSInteger swizzled = 0;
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
        vyroDumpClass(classes[i]);

        unsigned int count = 0;
        Method *methods = class_copyMethodList(classes[i], &count);
        for (unsigned int m = 0; m < count; m++) {
            SEL selector = method_getName(methods[m]);
            NSString *selName = NSStringFromSelector(selector);
            if (!vyroLooksLikeFlag(selName)) {
                continue;
            }
            const char *types = method_getTypeEncoding(methods[m]);
            if (types == NULL || (types[0] != 'c' && types[0] != 'B')) {
                continue;
            }
            method_setImplementation(methods[m], (IMP)vyro_yes);
            swizzled += 1;
            vyroAppend([NSString stringWithFormat:@"  SWIZZLED %@ -%@\n", className, selName]);
        }
        free(methods);
    }
    free(classes);

    vyroAppend([NSString stringWithFormat:@"##### dump done: classes=%ld swizzled=%ld\n", (long)matched, (long)swizzled]);
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_DEFAULT, "[VyroDump] classes=%ld swizzled=%ld", (long)matched, (long)swizzled);

    // Копируем дамп в буфер обмена: файл из песочницы на неджейлбрейкнутом
    // устройстве достать нечем, а буфер доступен через любое приложение.
    NSString *dump = [NSString stringWithContentsOfFile:vyroDumpPath() encoding:NSUTF8StringEncoding error:nil];
    if (dump.length > 0) {
        [UIPasteboard generalPasteboard].string = dump;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = nil;
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) {
                continue;
            }
            for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
                if (candidate.isKeyWindow) {
                    window = candidate;
                    break;
                }
            }
        }
        UIViewController *root = window.rootViewController;
        if (root == nil) {
            return;
        }
        while (root.presentedViewController != nil) {
            root = root.presentedViewController;
        }
        NSString *text = [NSString stringWithFormat:
            @"Дамп собран.\nКлассов: %ld, включено флагов: %ld.\n\nТекст уже в буфере обмена — вставь в Заметки и пришли.\n\nРазмер: %lu символов.",
            (long)matched, (long)swizzled, (unsigned long)dump.length];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"VyroDump" message:text preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Ок" style:UIAlertActionStyleDefault handler:nil]];
        [root presentViewController:alert animated:YES completion:nil];
    });
}

__attribute__((constructor))
static void vyroDumpMain(void) {
    @autoreleasepool {
        vyroAppend(@"constructor\n");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try {
                vyroRun();
            } @catch (NSException *exception) {
                vyroAppend([NSString stringWithFormat:@"exception: %@\n", exception]);
            }
        });
    }
}
