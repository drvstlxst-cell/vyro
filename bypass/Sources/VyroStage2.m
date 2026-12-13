// VyroStage2 — второй заход, без массового свизлинга.
//
// 1) Аккуратный rebind SecKeyVerifySignature: только образы Telegram,
//    только __DATA/__la_symbol_ptr, с mprotect и записью лога.
// 2) NSURLProtocol-логгер: пишет, куда приложение ходит за активацией
//    (URL + метод), не вмешиваясь в трафик.
//
// Результат — в буфер обмена и в алерт. Ничего не свизлит в классах.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Security/Security.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <unistd.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <mach/mach.h>
#import <string.h>

static NSMutableString *gLog = nil;
static os_log_t vyroLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("com.vyrogram.stage2", "core"); });
    return log;
}

static void vyroSay(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    if (gLog == nil) {
        gLog = [NSMutableString string];
    }
    [gLog appendFormat:@"%@\n", line];
    os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_DEFAULT, "[Vyro2] %{public}@", line);
}

static int vyroMakeWritable(void *address, size_t size) {
    long pageSize = sysconf(_SC_PAGESIZE);
    if (pageSize <= 0) { pageSize = 4096; }
    uintptr_t start = (uintptr_t)address & ~((uintptr_t)pageSize - 1);
    uintptr_t end = ((uintptr_t)address + size + (uintptr_t)pageSize - 1) & ~((uintptr_t)pageSize - 1);
    kern_return_t kr = vm_protect(mach_task_self(), (vm_address_t)start, (vm_size_t)(end - start), false, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    return kr == KERN_SUCCESS;
}

static Boolean vyroVerify(SecKeyRef key, CFStringRef algorithm, CFDataRef data, CFDataRef signature, CFErrorRef *error) {
    vyroSay(@"SecKeyVerifySignature -> true");
    if (error) { *error = NULL; }
    return true;
}

static int vyroRebindImage(const struct mach_header_64 *mh, intptr_t slide, const char *sym, void *replacement) {
    const struct symtab_command *symtab = NULL;
    const struct dysymtab_command *dysymtab = NULL;
    const struct segment_command_64 *linkedit = NULL;
    const uint8_t *cursor = (const uint8_t *)mh + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cursor;
        if (lc->cmd == LC_SYMTAB) { symtab = (const struct symtab_command *)lc; }
        else if (lc->cmd == LC_DYSYMTAB) { dysymtab = (const struct dysymtab_command *)lc; }
        else if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            if (strcmp(seg->segname, "__LINKEDIT") == 0) { linkedit = seg; }
        }
        cursor += lc->cmdsize;
    }
    if (!symtab || !dysymtab || !linkedit) { return 0; }

    const struct nlist_64 *symbols = (const struct nlist_64 *)((uintptr_t)linkedit->vmaddr + slide + symtab->symoff);
    const char *strtab = (const char *)((uintptr_t)linkedit->vmaddr + slide + symtab->stroff);
    const uint32_t *indirect = (const uint32_t *)((uintptr_t)linkedit->vmaddr + slide + dysymtab->indirectsymoff);

    int patched = 0;
    cursor = (const uint8_t *)mh + sizeof(struct mach_header_64);
    for (uint32_t i = 0; i < mh->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cursor;
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            const struct section_64 *sections = (const struct section_64 *)((const uint8_t *)seg + sizeof(struct segment_command_64));
            for (uint32_t s = 0; s < seg->nsects; s++) {
                const struct section_64 *sect = &sections[s];
                if ((sect->flags & SECTION_TYPE) != S_LAZY_SYMBOL_POINTERS) { continue; }
                if (strcmp(sect->segname, "__DATA") != 0) { continue; }
                size_t count = sect->size / sizeof(void *);
                if (count == 0) { continue; }
                void **slots = (void **)((uintptr_t)sect->addr + slide);
                if (!vyroMakeWritable(slots, sect->size)) { continue; }
                for (size_t p = 0; p < count; p++) {
                    uint32_t index = indirect[sect->reserved1 + p];
                    if ((index & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) != 0) { continue; }
                    const char *name = strtab + symbols[index].n_un.n_strx;
                    if (name[0] != '_') { continue; }
                    if (strcmp(name + 1, sym) != 0) { continue; }
                    slots[p] = replacement;
                    patched += 1;
                }
            }
        }
        cursor += lc->cmdsize;
    }
    return patched;
}

static void vyroRebind(void) {
    int total = 0;
    uint32_t images = _dyld_image_count();
    for (uint32_t i = 0; i < images; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name == NULL || strstr(name, "Telegram") == NULL) { continue; }
        const struct mach_header *header = _dyld_get_image_header(i);
        if (header == NULL || header->magic != MH_MAGIC_64) { continue; }
        int n = vyroRebindImage((const struct mach_header_64 *)header, _dyld_get_image_vmaddr_slide(i), "SecKeyVerifySignature", (void *)vyroVerify);
        if (n > 0) { vyroSay(@"rebind %s -> %d", name, n); }
        total += n;
    }
    vyroSay(@"rebind total: %d", total);
}

#pragma mark - Логгер запросов

@interface VyroURLProtocol : NSURLProtocol
@end

@implementation VyroURLProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    NSString *url = request.URL.absoluteString;
    if ([url containsString:@"duckgram"] || [url containsString:@"visualgram"] || [url containsString:@"pay."]) {
        vyroSay(@"REQ %@ %@", request.HTTPMethod, url);
    }
    return NO;
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {}
- (void)stopLoading {}
@end

static void vyroPublish(void) {
    NSString *text = gLog.length > 0 ? gLog : @"(лог пуст)";
    [UIPasteboard generalPasteboard].string = text;
    NSLog(@"[Vyro2] clipboard updated, %lu chars", (unsigned long)text.length);
}

static UIWindow *vyroKeyWindow(void) {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) {
            continue;
        }
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) {
                return candidate;
            }
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [UIApplication sharedApplication].keyWindow;
#pragma clang diagnostic pop
}

static void vyroShowAlert(void) {
    vyroPublish();
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *root = vyroKeyWindow().rootViewController;
        if (root == nil) {
            NSLog(@"[Vyro2] нет rootViewController, лог только в буфере");
            return;
        }
        while (root.presentedViewController != nil) {
            root = root.presentedViewController;
        }
        NSString *text = gLog.length > 0 ? gLog : @"(лог пуст)";
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"VyroStage2" message:[NSString stringWithFormat:@"Лог скопирован в буфер (%lu символов).\n\n%@", (unsigned long)text.length, [text substringToIndex:MIN(text.length, 500)]] preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Ок" style:UIAlertActionStyleDefault handler:nil]];
        @try {
            [root presentViewController:alert animated:YES completion:nil];
        } @catch (NSException *exception) {
            NSLog(@"[Vyro2] alert error: %@", exception);
        }
    });
}

__attribute__((constructor))
static void vyroStage2Main(void) {
    @autoreleasepool {
        vyroSay(@"constructor pid=%d", getpid());
        vyroPublish();
        [NSURLProtocol registerClass:[VyroURLProtocol class]];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @try { vyroRebind(); } @catch (NSException *e) { vyroSay(@"exception %@", e); }
            vyroPublish();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                vyroShowAlert();
            });
        });
    }
}
