// ios_export.mm - see ios_export.h.
#include "ios_export.h"
#include <QByteArray>
#include <QStringList>

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <unistd.h>

using Done = std::function<void(bool, const QString&)>;

@interface SynthguiFolderDelegate : NSObject <UIDocumentPickerDelegate> {
@public
    std::function<void(NSURL*)> picked;  // nil URL: cancelled
}
@end

@implementation SynthguiFolderDelegate
- (void)finish:(NSURL*)url {
    auto p = std::move(picked);
    picked = nullptr;
    if (p) p(url);
}
- (void)documentPicker:(UIDocumentPickerViewController*)picker didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls {
    (void)picker;
    [self finish:urls.firstObject];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController*)picker {
    (void)picker;
    [self finish:nil];
}
@end

static UIViewController* topViewController() {
    UIViewController* top = nil;
    for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow* w in ((UIWindowScene*)scene).windows)
            if (w.isKeyWindow || !top) top = w.rootViewController;
    }
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

static char kDelegateKey;

static NSString* bookmarkKey(const QString& dest) { return [@"folder:" stringByAppendingString:dest.toNSString()]; }

// the folder picked for dest before, if it is still there
static NSURL* rememberedFolder(const QString& dest) {
    NSData* data = [NSUserDefaults.standardUserDefaults dataForKey:bookmarkKey(dest)];
    if (!data) return nil;
    BOOL stale = NO;
    NSURL* url = [NSURL URLByResolvingBookmarkData:data options:0 relativeToURL:nil bookmarkDataIsStale:&stale error:nil];
    if (!url) return nil;
    if (![url startAccessingSecurityScopedResource]) return nil;
    BOOL dir = NO;
    const bool there = [NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&dir] && dir;
    [url stopAccessingSecurityScopedResource];
    return there ? url : nil;
}

static void remember(const QString& dest, NSURL* folder) {
    NSData* data = [folder bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
    if (data) [NSUserDefaults.standardUserDefaults setObject:data forKey:bookmarkKey(dest)];
}

// LOG.TXT as on the drive, not as cached (the board rewrites it behind the file system's back); null if there is none
static QByteArray readUncached(const QString& file) {
    const int fd = open(file.toUtf8().constData(), O_RDONLY);
    if (fd < 0) return QByteArray();
    fcntl(fd, F_NOCACHE, 1);
    QByteArray all("");
    char buf[4096];
    for (ssize_t n; (n = read(fd, buf, sizeof buf)) > 0;) all.append(buf, n);
    close(fd);
    all.replace('\0', "");  // the board pads it with NULs
    return all;
}

// A drive with a LOG.TXT, as the Sonata's: what the board logged about the file once it had it. The board programs its
// flash and then says "Bitstream prog success" or "... fail"; this waits for a LOG.TXT that has changed and says one of
// those (or a minute), and keeps the lines it added.
struct BoardSays {
    bool asked = false, answered = false, ok = false;
    QString lines;
};
static BoardSays awaitBoard(const QString& logTxt, const QByteArray& before) {
    BoardSays b;
    b.asked = true;
    for (int i = 0; i < 60 && !b.answered; i++) {
        sleep(1);
        const QByteArray now = readUncached(logTxt);
        if (now.isEmpty() || now == before) continue;
        // the lines added, or all of it if the board started a new log
        QByteArray added = now.startsWith(before) ? now.mid(before.size()) : now;
        const QStringList lines = QString::fromUtf8(added).split('\n', Qt::SkipEmptyParts);
        for (const QString& l : lines) {
            if (l.contains("prog success")) b.answered = b.ok = true;
            else if (l.contains("prog fail")) { b.answered = true; b.ok = false; }
        }
        b.lines = lines.join('\n');
    }
    return b;
}

// file into folder, in order, flushed; "" or what went wrong. Off the main thread.
static QString copyFlushed(const QString& file, NSURL* folder, QString* where, BoardSays* boardSays) {
    if (![folder startAccessingSecurityScopedResource]) return "no access to " + QString::fromNSString(folder.path);
    const QString to = QString::fromNSString(folder.path) + "/" + QString::fromNSString(file.toNSString().lastPathComponent);
    // iOS mounts a USB drive under LiveFiles/<id>, not /Volumes/<name>: say its name too
    NSString* volume = nil;
    [folder getResourceValue:&volume forKey:NSURLVolumeNameKey error:nil];
    *where = volume ? QString("the drive %1 (%2)").arg(QString::fromNSString(volume), to) : to;
    const QString logTxt = QString::fromNSString(folder.path) + "/LOG.TXT";
    const QByteArray before = readUncached(logTxt);
    QString err;
    const int in = open(file.toUtf8().constData(), O_RDONLY);
    const int out = in < 0 ? -1 : open(to.toUtf8().constData(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (in < 0 || out < 0) err = QString("cannot open %1: %2").arg(in < 0 ? file : to, strerror(errno));
    static char buf[64 * 1024];
    while (err.isEmpty()) {
        const ssize_t n = read(in, buf, sizeof buf);
        if (n < 0) err = QString("read %1: %2").arg(file, strerror(errno));
        if (n <= 0) break;
        for (ssize_t off = 0; off < n && err.isEmpty();) {
            const ssize_t w = write(out, buf + off, n - off);
            if (w < 0) err = QString("write %1: %2").arg(to, strerror(errno));
            else off += w;
        }
    }
    if (err.isEmpty() && fsync(out) != 0) err = QString("fsync %1: %2").arg(to, strerror(errno));
    if (err.isEmpty()) fcntl(out, F_FULLFSYNC);  // not every file system has it; fsync is the one that must work
    if (out >= 0 && close(out) != 0 && err.isEmpty()) err = QString("close %1: %2").arg(to, strerror(errno));
    if (in >= 0) close(in);
    if (err.isEmpty() && !before.isNull()) *boardSays = awaitBoard(logTxt, before);
    [folder stopAccessingSecurityScopedResource];
    return err;
}

// file by value: the block below keeps a copy of what it captures, and of a reference only the reference
static void copyInto(QString file, NSURL* folder, Done done) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        QString where;
        BoardSays board;
        const QString err = copyFlushed(file, folder, &where, &board);
        bool ok = err.isEmpty();
        QString message = ok ? "written and flushed to " + where : err;
        if (ok && board.asked) {
            message += "\nthe board's LOG.TXT:\n" + (board.lines.isEmpty() ? QString("(nothing new)") : board.lines);
            if (!board.answered) message += "\nno \"Bitstream prog\" line within a minute: open LOG.TXT on the drive to see";
            else if (!board.ok) {
                message += "\nthe board did not program it";
                ok = false;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            done(ok, message);
        });
    });
}

void iosCopyOut(const QString& file, const QString& dest, Done done) {
    // asked every time, starting where the last copy for dest went: a remembered folder used without asking sent a copy
    // meant for the board to iCloud Drive, once the user had picked that to look at the file
    UIViewController* top = topViewController();
    if (!top) return done(false, "no window to ask for the folder from");
    UIDocumentPickerViewController* picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeFolder]];
    SynthguiFolderDelegate* delegate = [[SynthguiFolderDelegate alloc] init];
    delegate->picked = [file, dest, done](NSURL* url) {
        if (!url) return done(false, "no folder picked");
        remember(dest, url);
        copyInto(file, url, done);
    };
    if (NSURL* last = rememberedFolder(dest)) picker.directoryURL = last;
    picker.delegate = delegate;  // weak: the picker keeps it alive through this
    objc_setAssociatedObject(picker, &kDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    picker.modalPresentationStyle = UIModalPresentationFormSheet;
    [top presentViewController:picker animated:YES completion:nil];
}
