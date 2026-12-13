// VyroProbe — дилиб только для проверки загрузки.
// Ничего не патчит: пишет строку в tmp/vyro-probe.log и уходит.
// Если приложение с ним запускается — значит инъекция и подпись дилиба в порядке,
// и падение идёт от патчей. Если падает — проблема в загрузке/подписи.

#import <Foundation/Foundation.h>
#import <os/log.h>
#import <unistd.h>

__attribute__((constructor))
static void vyroProbeMain(void) {
    @autoreleasepool {
        NSString *dir = NSTemporaryDirectory();
        NSString *path = [dir stringByAppendingPathComponent:@"vyro-probe.log"];
        NSString *line = [NSString stringWithFormat:@"probe loaded pid=%d\n", getpid()];
        [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        os_log_with_type(OS_LOG_DEFAULT, OS_LOG_TYPE_DEFAULT, "[VyroProbe] loaded pid %d", getpid());
    }
}
