// jyhalld —— 守护进程：维持配置目录权限、兜住 SpringBoard 崩溃后的配置回写。
// 原版 /usr/local/bin/ldysdaemon 承担同样的角色（KeepAlive + RunAtLoad）。

#import <Foundation/Foundation.h>
#import <sys/stat.h>

static NSString *const kDir = @"/var/mobile/Library/Application Support/com.nian.jyhall";

static void fixOwnership(NSString *path)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *attr = [fm attributesOfItemAtPath:path error:NULL];
    NSString *type = attr[NSFileType];
    if ([type isEqualToString:NSFileTypeDirectory]) {
        for (NSString *sub in [fm contentsOfDirectoryAtPath:path error:NULL]) {
            fixOwnership([path stringByAppendingPathComponent:sub]);
        }
    }
    // rootless 下 mobile 的 uid/gid 仍是 501/501
    chown(path.fileSystemRepresentation, 501, 501);
}

int main(int argc, char *argv[])
{
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
        fixOwnership(kDir);

        // 每 5 秒校正一次，防止编辑器写文件后权限被改回 root
        NSTimer *t = [NSTimer scheduledTimerWithTimeInterval:5.0 repeats:YES block:^(NSTimer *timer) {
            NSString *json = [kDir stringByAppendingPathComponent:@"keymap.json"];
            if ([fm fileExistsAtPath:json]) chown(json.fileSystemRepresentation, 501, 501);
        }];
        [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
        [[NSRunLoop mainRunLoop] run];
    }
    return 0;
}
