// Offline harness for AndroidLogger.macos — no app, no real adb.
// Build+run (from repo root):
//   clang++ -std=c++17 -fobjc-arc -ObjC++ -O2 \
//     -I src -I ../../notepad-plus-plus-macos/scintilla/include \
//     -I ../../notepad-plus-plus-macos/lexilla/include \
//     -I ../../notepad-plus-plus-macos/lexilla/lexlib \
//     tests/harness.mm src/LogLexer.cpp \
//     ../../notepad-plus-plus-macos/lexilla/lexlib/DefaultLexer.cxx \
//     ../../notepad-plus-plus-macos/lexilla/lexlib/LexAccessor.cxx \
//     ../../notepad-plus-plus-macos/lexilla/lexlib/PropSetSimple.cxx \
//     ../../notepad-plus-plus-macos/lexilla/lexlib/WordList.cxx \
//     ../../notepad-plus-plus-macos/lexilla/lexlib/CharacterSet.cxx \
//     ../../notepad-plus-plus-macos/lexilla/lexlib/InList.cxx \
//     ../../notepad-plus-plus-macos/lexilla/lexlib/CharacterCategory.cxx \
//     -framework Foundation -o /tmp/claude-502/al-harness
//   /tmp/claude-502/al-harness
#import <Foundation/Foundation.h>
#include <sys/stat.h>
#include <unistd.h>
#include <cstdio>
#include <string>
#include <vector>

#include "AlCore.h"
#include "LogLexer.h"

static int gFail = 0;
static void P(bool ok, const char *what) {
    printf("[%s] %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) gFail++;
}

static std::string join(const std::vector<std::string> &v) {
    std::string s;
    for (size_t i = 0; i < v.size(); i++) {
        if (i) s += " ";
        s += v[i];
    }
    return s;
}

// ---- fake adb: a shell script that emits logcat-ish lines / big output ----
static NSString *writeFakeAdb(NSString *dir, NSString *body) {
    NSString *path = [dir stringByAppendingPathComponent:@"adb"];
    NSString *script = [NSString stringWithFormat:@"#!/bin/sh\n%@\n", body];
    [script writeToFile:path
             atomically:YES
               encoding:NSUTF8StringEncoding
                  error:nil];
    chmod(path.UTF8String, 0755);
    return path;
}

// Minimal collect runner mirroring the plugin's runAdbCollect pattern
// (concurrent drains + bounded wait) against the fake adb.
static NSData *collect(NSString *adbPath, NSArray<NSString *> *args,
                       double timeoutSeconds) {
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:adbPath];
    task.arguments = args;
    NSPipe *outPipe = [NSPipe pipe];
    task.standardOutput = outPipe;
    task.standardError = [NSPipe pipe];
    NSMutableData *outData = [NSMutableData data];
    outPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *fh) {
        NSData *d = fh.availableData;
        if (d.length == 0) { fh.readabilityHandler = nil; return; }
        @synchronized(outData) { [outData appendData:d]; }
    };
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    task.terminationHandler = ^(NSTask *) { dispatch_semaphore_signal(done); };
    NSError *err = nil;
    if (![task launchAndReturnError:&err]) return nil;
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(timeoutSeconds * NSEC_PER_SEC))) != 0) {
        [task terminate];
        return nil;
    }
    usleep(150000);
    outPipe.fileHandleForReading.readabilityHandler = nil;
    NSData *tail = [outPipe.fileHandleForReading readDataToEndOfFile];
    if (tail.length) @synchronized(outData) { [outData appendData:tail]; }
    return outData;
}

int main() {
    @autoreleasepool {
        // ---- arg builders (upstream parity) ----
        P(join(AlCore::buildAppLogArgs("V", "*")) == "logcat -v time *:V",
          "app log args: tag '*' level V");
        P(join(AlCore::buildAppLogArgs("E", "MyTag")) ==
              "logcat -v time MyTag:E *:S",
          "app log args: explicit tag appends *:S");
        P(join(AlCore::buildAppLogArgs("E", "")) == "logcat -v time *:E",
          "app log args: empty tag becomes *");
        P(join(AlCore::buildAppLogArgs("Q", "x")) == "logcat -v time",
          "app log args: invalid level drops the filter");
        P(join(AlCore::buildRadioLogArgs("W")) ==
              "logcat -b radio -v time *:W",
          "radio log args");

        // ---- '>' line extraction ----
        bool sawLogcat = false;
        std::vector<std::string> lines = {
            "# comment", "", ">getprop ro.build.version.sdk\r",
            ">logcat -d -v time", "plain text stops here", ">never-reached"};
        auto cmds = AlCore::extractShellCmds(lines, &sawLogcat);
        P(cmds.size() == 2, "shell cmds: two commands extracted");
        P(cmds.size() == 2 && cmds[0] == "getprop ro.build.version.sdk",
          "shell cmds: CR stripped, '>' removed");
        P(sawLogcat, "shell cmds: logcat detection");

        // ---- lexer classification (wordlists from AndroidLogger.xml) ----
        LoggerLexer::LogLexer lex;
        lex.WordListSet(0, "V");
        lex.WordListSet(1, "D");
        lex.WordListSet(2, "I");
        lex.WordListSet(3, "W");
        lex.WordListSet(4, "E");
        lex.WordListSet(5, "F");
        lex.WordListSet(6, "System.err am_crash");
        lex.WordListSet(7, "kernel");
        lex.WordListSet(8, "RILJ");

        auto cls = [&](const char *s) {
            return lex.classifyLine(s, strlen(s));
        };
        P(cls("12-25 01:02:03.456 E/Crash   ( 123): boom") ==
              LoggerLexer::COLOR_ERROR,
          "lexer: E line -> error style");
        P(cls("12-25 01:02:03.456 W/Thing   ( 123): careful") ==
              LoggerLexer::COLOR_WARNING,
          "lexer: W line -> warning style");
        P(cls("12-25 01:02:03.456 I/Boot    ( 123): ok") ==
              LoggerLexer::COLOR_INFO,
          "lexer: I line -> info style");
        P(cls("12-25 01:02:03.456 D/Dbg     ( 123): dbg") ==
              LoggerLexer::COLOR_DEBUG,
          "lexer: D line -> debug style");
        P(cls("12-25 01:02:03.456 V/Chatty  ( 123): v") ==
              LoggerLexer::COLOR_VERBOSE,
          "lexer: V line -> verbose style");
        P(cls("12-25 01:02:03.456 F/FATAL   ( 123): die") ==
              LoggerLexer::COLOR_USER_LEVEL,
          "lexer: F line -> user level style");
        P(cls("12-25 01:02:03.456 W/System.err( 123): trace") ==
              LoggerLexer::COLOR_USER_TAG1,
          "lexer: System.err tag overrides level");
        P(cls("12-25 01:02:03.456 I/RILJ    ( 123): ril") ==
              LoggerLexer::COLOR_USER_TAG3,
          "lexer: RILJ tag -> user tag 3");
        P(cls("random text with no level") == LoggerLexer::COLOR_VERBOSE,
          "lexer: unmatched line -> verbose");

        // ---- fake-adb process plumbing ----
        NSString *tmp = [NSTemporaryDirectory()
            stringByAppendingPathComponent:
                [NSString stringWithFormat:@"al-harness-%d", getpid()]];
        [[NSFileManager defaultManager] createDirectoryAtPath:tmp
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
        // 1) big output (> 64KB) must drain without deadlock
        NSString *bigAdb = writeFakeAdb(tmp,
            @"i=0; while [ $i -lt 3000 ]; do echo "
            @"\"12-25 01:02:03.456 I/Flood   ( 123): line $i padpadpadpad\"; "
            @"i=$((i+1)); done");
        NSData *big = collect(bigAdb, @[ @"logcat" ], 20.0);
        P(big.length > 64 * 1024, "fake adb: >64KB output drained");
        // 2) screencap-style binary output lands intact
        NSString *pngAdb = writeFakeAdb(tmp,
            @"printf '\\211PNG\\r\\n\\032\\n'; head -c 100000 /dev/zero");
        NSData *png = collect(pngAdb, @[ @"exec-out", @"screencap", @"-p" ], 20.0);
        P(png.length == 8 + 100000, "fake adb: binary payload size exact");
        const unsigned char sig[8] = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'};
        P(png.length >= 8 && memcmp(png.bytes, sig, 8) == 0,
          "fake adb: PNG signature intact");

        [[NSFileManager defaultManager] removeItemAtPath:tmp error:nil];

        printf("RESULT: %s\n", gFail == 0 ? "ALL PASS" : "FAILURES");
        return gFail == 0 ? 0 : 1;
    }
}
