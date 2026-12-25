// AndroidLoggerPlugin.mm — AndroidLogger for Nextpad++, macOS.
// Original Windows plugin by Simbaba (zhaoxi.du@gmail.com), GPL v2+.
//
// PRACTICAL SUBSET of the Windows plugin (see README):
//   * the AndroidLogger logcat lexer (LogLexer.cpp, host external-lexer
//     train, Nextpad++ 1.1.5+),
//   * App Log / Radio Log: stream `adb logcat -v time …` into the current
//     document (append + scroll, stops when you leave the document),
//   * Android Shell: run the '>'-prefixed command lines of the current
//     document through `adb shell`, output appended,
//   * Capture: `adb exec-out screencap -p` → WorkingDirectory/device.png,
//     opened with the default viewer when AutoShowCapture is on,
//   * Settings (same AndroidLogger.ini keys) + About.
// NOT ported: device file-browser panel, MonkeyRunner, update check, the
// direct adb-server socket protocol (we spawn the user's own adb binary).
//
// adb discovery: AdbPath ini override → $ANDROID_HOME / $ANDROID_SDK_ROOT /
// ~/Library/Android/sdk platform-tools → $PATH scan. Nothing is bundled or
// installed.

#include "NppPluginInterfaceMac.h"
#include "Scintilla.h"
#import <Cocoa/Cocoa.h>

#include <dlfcn.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fstream>
#include <map>
#include <string>
#include <vector>

#include "ILexer.h"
#include "LexerModule.h"
#include "LogLexer.h"
#include "AlCore.h"

static const char *PLUGIN_NAME = "AndroidLogger";
enum { MI_APP_LOG = 0, MI_RADIO_LOG, MI_SHELL, MI_CAPTURE, MI_SETTINGS,
       MI_ABOUT, MI_COUNT };

NppData  nppData;
FuncItem funcItem[MI_COUNT];

/* ---- Lexilla exports (host NppExternalLexerManager, 1.1.5+) ---- */
extern "C" {

NPP_EXPORT int GetLexerCount() { return 1; }

NPP_EXPORT void GetLexerName(unsigned int index, char *name, int buflength) {
    if (index == 0 && name && buflength > 0) {
        strncpy(name, PLUGIN_NAME, (size_t)buflength - 1);
        name[buflength - 1] = '\0';
    }
}

NPP_EXPORT Lexilla::LexerFactoryFunction GetLexerFactory(unsigned int index) {
    return LoggerLexer::GetLexerFactoryByIndex((int)index);
}

NPP_EXPORT Scintilla::ILexer5 *CreateLexer(const char *name) {
    if (name && strcmp(name, PLUGIN_NAME) == 0) {
        Lexilla::LexerFactoryFunction lff = LoggerLexer::GetLexerFactoryByIndex(0);
        if (lff)
            return (Scintilla::ILexer5 *)(*lff)();
    }
    return nullptr;
}

} // extern "C"

/* ---- host helpers ---- */

namespace {

intptr_t npp(uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return nppData._sendMessage(nppData._nppHandle, msg, w, l);
}

NppHandle currentScintilla() {
    int which = -1;
    npp(NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&which);
    if (which == 0) return nppData._scintillaMainHandle;
    if (which == 1) return nppData._scintillaSecondHandle;
    return 0;
}

intptr_t sci(NppHandle h, uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return nppData._sendMessage(h, msg, w, l);
}

std::string moduleDirUtf8() {
    Dl_info info;
    if (dladdr((const void *)&PLUGIN_NAME, &info) && info.dli_fname) {
        std::string p(info.dli_fname);
        size_t slash = p.find_last_of('/');
        if (slash != std::string::npos) p.resize(slash);
        return p;
    }
    return std::string();
}

std::string pluginsConfigDirUtf8() {
    char buf[2048] = {0};
    npp(NPPM_GETPLUGINSCONFIGDIR, sizeof(buf), (intptr_t)buf);
    return std::string(buf);
}

void alertBox(NSString *title, NSString *text) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSAlert *a = [[NSAlert alloc] init];
        a.messageText = title;
        a.informativeText = text;
        [a runModal];
    });
}

// Upstream popupMessage parity.
void popupAdbProblem(NSString *what) {
    alertBox(@"AndroidLogger",
             [NSString stringWithFormat:
                 @"%@\n\nPlease make sure:\n 1. A device is connected!\n"
                 @" 2. adb is installed and the adb server is started!\n\n"
                 @"Notice: the adb server can be started by \"adb "
                 @"start-server\" or \"adb shell\" etc. You can also set "
                 @"AdbPath in AndroidLogger.ini.", what]);
}

/* ---- settings (AndroidLogger.ini, Windows-compatible keys) ---- */

struct PluginSettings {
    std::string workingDirectory;
    std::string logcatLevel = "V";
    std::string logcatTag = "*";
    bool autoShowCapture = true;
    std::string adbPath; // mac extension: explicit adb override
};

PluginSettings gSettings;

std::string iniPathUtf8() {
    std::string dir = pluginsConfigDirUtf8();
    return dir.empty() ? std::string() : dir + "/AndroidLogger.ini";
}

std::string defaultWorkingDir() {
    return std::string([NSHomeDirectory() UTF8String]) + "/Documents/AndroidLogger";
}

void loadSettings() {
    gSettings = PluginSettings();
    gSettings.workingDirectory = defaultWorkingDir();
    std::ifstream ss(iniPathUtf8());
    std::string line, section;
    std::map<std::string, std::string> kv;
    while (std::getline(ss, line)) {
        while (!line.empty() && (line.back() == '\r' || line.back() == '\n'))
            line.pop_back();
        if (line.empty() || line[0] == ';') continue;
        if (line.front() == '[' && line.back() == ']') {
            section = line.substr(1, line.size() - 2);
            continue;
        }
        size_t eq = line.find('=');
        if (eq != std::string::npos && section == PLUGIN_NAME)
            kv[line.substr(0, eq)] = line.substr(eq + 1);
    }
    if (kv.count("WorkingDirectory") && !kv["WorkingDirectory"].empty())
        gSettings.workingDirectory = kv["WorkingDirectory"];
    if (kv.count("LogcatLevel") && !kv["LogcatLevel"].empty())
        gSettings.logcatLevel = kv["LogcatLevel"].substr(0, 1);
    if (kv.count("LogcatTag") && !kv["LogcatTag"].empty())
        gSettings.logcatTag = kv["LogcatTag"];
    if (kv.count("AutoShowCapture"))
        gSettings.autoShowCapture = atoi(kv["AutoShowCapture"].c_str()) != 0;
    if (kv.count("AdbPath"))
        gSettings.adbPath = kv["AdbPath"];
    mkdir(gSettings.workingDirectory.c_str(), 0755);
}

void saveSettings() {
    std::string path = iniPathUtf8();
    if (path.empty()) return;
    std::ofstream out(path, std::ios::trunc);
    out << "[" << PLUGIN_NAME << "]\n";
    out << "WorkingDirectory=" << gSettings.workingDirectory << "\n";
    out << "LogcatLevel=" << gSettings.logcatLevel << "\n";
    out << "LogcatTag=" << gSettings.logcatTag << "\n";
    out << "AutoShowCapture=" << (gSettings.autoShowCapture ? 1 : 0) << "\n";
    if (!gSettings.adbPath.empty())
        out << "AdbPath=" << gSettings.adbPath << "\n";
    mkdir(gSettings.workingDirectory.c_str(), 0755);
}

/* ---- adb discovery ---- */

bool isExecutable(const std::string &p) {
    return !p.empty() && access(p.c_str(), X_OK) == 0;
}

std::string findAdb() {
    if (isExecutable(gSettings.adbPath))
        return gSettings.adbPath;
    const char *roots[] = {getenv("ANDROID_HOME"), getenv("ANDROID_SDK_ROOT")};
    for (const char *r : roots) {
        if (r && *r) {
            std::string p = std::string(r) + "/platform-tools/adb";
            if (isExecutable(p)) return p;
        }
    }
    std::string home = [NSHomeDirectory() UTF8String];
    std::string sdk = home + "/Library/Android/sdk/platform-tools/adb";
    if (isExecutable(sdk)) return sdk;
    const char *pathEnv = getenv("PATH");
    if (pathEnv) {
        std::string path(pathEnv), item;
        size_t start = 0;
        while (start <= path.size()) {
            size_t colon = path.find(':', start);
            item = path.substr(start, colon == std::string::npos
                                          ? std::string::npos
                                          : colon - start);
            if (!item.empty()) {
                std::string p = item + "/adb";
                if (isExecutable(p)) return p;
            }
            if (colon == std::string::npos) break;
            start = colon + 1;
        }
    }
    return std::string();
}

/* ---- logcat lexer application ---- */

// Find our external lexer's LangType (L_EXTERNAL=95 + index on this host).
intptr_t findMyLangType() {
    for (intptr_t t = 95; t < 95 + 64; t++) {
        char name[128] = {0};
        intptr_t len = npp(NPPM_GETLANGUAGENAME, (uintptr_t)t, (intptr_t)name);
        if (len <= 0 || !name[0])
            break;
        if (strcmp(name, PLUGIN_NAME) == 0)
            return t;
    }
    return -1;
}

void hideFoldMarginOnCurrent() {
    NppHandle h = currentScintilla();
    if (h) sci(h, SCI_SETMARGINWIDTHN, 2, 0);
}

// tryApplyLexer parity: switch the current document to the AndroidLogger
// language (host 1.1.5+ — NPPM_SETCURRENTLANGTYPE returns 0 before that and
// the capture simply stays on the current language).
void tryApplyLexer() {
    intptr_t t = findMyLangType();
    if (t >= 0)
        npp(NPPM_SETCURRENTLANGTYPE, 0, t);
    hideFoldMarginOnCurrent();
}

/* ---- adb runner (NSTask, streaming appends) ---- */

NSTask *gStreamTask = nil;
uintptr_t gCaptureBufferId = 0;
int gStreamMenuIndex = -1;

void setMenuCheck(int index, bool on) {
    npp(NPPM_SETMENUITEMCHECK, (uintptr_t)funcItem[index]._cmdID, on ? 1 : 0);
}

void stopStreaming() {
    if (gStreamTask) {
        NSTask *t = gStreamTask;
        gStreamTask = nil;
        @try {
            t.standardOutput = nil;
            [t terminate];
        } @catch (NSException *) {
        }
    }
    if (gStreamMenuIndex >= 0) {
        setMenuCheck(gStreamMenuIndex, false);
        gStreamMenuIndex = -1;
    }
    gCaptureBufferId = 0;
}

// appendLogToNpp parity: append only while the captured document is current;
// a buffer switch stops the capture.
bool appendLogChunk(const std::string &chunk) {
    if (chunk.empty()) return true;
    uintptr_t bufId = (uintptr_t)npp(NPPM_GETCURRENTBUFFERID);
    if (bufId != gCaptureBufferId)
        return false;
    NppHandle h = currentScintilla();
    if (!h) return false;
    sci(h, SCI_APPENDTEXT, chunk.size(), (intptr_t)chunk.c_str());
    sci(h, SCI_SCROLLTOEND);
    return true;
}

// Start a streaming adb task whose stdout is appended to the CURRENT doc.
// menuIndex >= 0 marks the menu item checked while it runs.
void startStreaming(NSArray<NSString *> *args, int menuIndex) {
    std::string adb = findAdb();
    if (adb.empty()) {
        popupAdbProblem(@"adb was not found (AdbPath ini key, ANDROID_HOME, "
                        @"~/Library/Android/sdk and PATH were searched).");
        return;
    }
    stopStreaming();

    gCaptureBufferId = (uintptr_t)npp(NPPM_GETCURRENTBUFFERID);

    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@(adb.c_str())];
    task.arguments = args;
    NSPipe *outPipe = [NSPipe pipe];
    NSPipe *errPipe = [NSPipe pipe];
    task.standardOutput = outPipe;
    task.standardError = errPipe;

    __block bool producedOutput = false;
    NSMutableData *errData = [NSMutableData data];

    outPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *fh) {
        NSData *data = fh.availableData;
        if (data.length == 0) {
            fh.readabilityHandler = nil;
            return;
        }
        std::string chunk((const char *)data.bytes, (size_t)data.length);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gStreamTask != task)
                return;
            producedOutput = true;
            if (!appendLogChunk(chunk))
                stopStreaming();
        });
    };
    errPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *fh) {
        NSData *data = fh.availableData;
        if (data.length == 0) {
            fh.readabilityHandler = nil;
            return;
        }
        @synchronized(errData) {
            [errData appendData:data];
        }
    };
    task.terminationHandler = ^(NSTask *t) {
        outPipe.fileHandleForReading.readabilityHandler = nil;
        errPipe.fileHandleForReading.readabilityHandler = nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gStreamTask == t) {
                NSString *err = nil;
                @synchronized(errData) {
                    err = [[NSString alloc] initWithData:errData
                                                encoding:NSUTF8StringEncoding];
                }
                if (!producedOutput && t.terminationStatus != 0)
                    popupAdbProblem(err.length ? err : @"adb exited with an error.");
                stopStreaming();
            }
        });
    };

    NSError *err = nil;
    if (![task launchAndReturnError:&err]) {
        popupAdbProblem(err.localizedDescription ?: @"adb failed to launch.");
        return;
    }
    gStreamTask = task;
    gStreamMenuIndex = menuIndex;
    if (menuIndex >= 0)
        setMenuCheck(menuIndex, true);
}

// Bounded, non-streaming adb run (Capture): returns stdout data or nil.
NSData *runAdbCollect(NSArray<NSString *> *args, double timeoutSeconds,
                      NSString **errOut) {
    std::string adb = findAdb();
    if (adb.empty()) {
        if (errOut) *errOut = @"adb was not found.";
        return nil;
    }
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:@(adb.c_str())];
    task.arguments = args;
    NSPipe *outPipe = [NSPipe pipe];
    NSPipe *errPipe = [NSPipe pipe];
    task.standardOutput = outPipe;
    task.standardError = errPipe;

    NSMutableData *outData = [NSMutableData data];
    NSMutableData *errData = [NSMutableData data];
    // Concurrent drains (a screencap PNG is > 64KB — a serial read would
    // deadlock the pipe).
    outPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *fh) {
        NSData *d = fh.availableData;
        if (d.length == 0) { fh.readabilityHandler = nil; return; }
        @synchronized(outData) { [outData appendData:d]; }
    };
    errPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *fh) {
        NSData *d = fh.availableData;
        if (d.length == 0) { fh.readabilityHandler = nil; return; }
        @synchronized(errData) { [errData appendData:d]; }
    };

    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    task.terminationHandler = ^(NSTask *) {
        dispatch_semaphore_signal(done);
    };
    NSError *lerr = nil;
    if (![task launchAndReturnError:&lerr]) {
        if (errOut) *errOut = lerr.localizedDescription ?: @"launch failed";
        return nil;
    }
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW,
            (int64_t)(timeoutSeconds * NSEC_PER_SEC))) != 0) {
        [task terminate];
        if (errOut) *errOut = @"adb timed out.";
        return nil;
    }
    // Let the readability handlers drain the tail.
    usleep(100000);
    outPipe.fileHandleForReading.readabilityHandler = nil;
    errPipe.fileHandleForReading.readabilityHandler = nil;
    NSData *tail = [outPipe.fileHandleForReading readDataToEndOfFile];
    if (tail.length) @synchronized(outData) { [outData appendData:tail]; }
    if (task.terminationStatus != 0 && errOut) {
        NSString *es = nil;
        @synchronized(errData) {
            es = [[NSString alloc] initWithData:errData
                                       encoding:NSUTF8StringEncoding];
        }
        *errOut = es.length ? es : @"adb exited with an error.";
        return nil;
    }
    return outData;
}

/* ---- command-line builders / line scan: shared with the harness ---- */

using AlCore::buildAppLogArgs;
using AlCore::buildRadioLogArgs;
using AlCore::extractShellCmds;

NSArray<NSString *> *argsToNS(const std::vector<std::string> &v) {
    NSMutableArray *a = [NSMutableArray array];
    for (const std::string &s : v)
        [a addObject:@(s.c_str())];
    return a;
}

/* ---- menu commands ---- */

void onMenuLogApp() {
    if (gStreamTask && gStreamMenuIndex == MI_APP_LOG) { // toggle off
        stopStreaming();
        return;
    }
    tryApplyLexer();
    startStreaming(argsToNS(buildAppLogArgs(gSettings.logcatLevel,
                                            gSettings.logcatTag)),
                   MI_APP_LOG);
}

void onMenuLogRadio() {
    if (gStreamTask && gStreamMenuIndex == MI_RADIO_LOG) {
        stopStreaming();
        return;
    }
    tryApplyLexer();
    startStreaming(argsToNS(buildRadioLogArgs(gSettings.logcatLevel)),
                   MI_RADIO_LOG);
}

void onMenuAdbCmd() {
    NppHandle h = currentScintilla();
    if (!h) return;
    intptr_t lines = sci(h, SCI_GETLINECOUNT);
    std::vector<std::string> docLines;
    for (intptr_t i = 0; i < lines && i < 512; i++) {
        intptr_t len = sci(h, SCI_LINELENGTH, (uintptr_t)i);
        if (len <= 0 || len > 4096) { docLines.push_back(""); continue; }
        std::string buf((size_t)len + 1, '\0');
        sci(h, SCI_GETLINE, (uintptr_t)i, (intptr_t)buf.data());
        buf.resize((size_t)len);
        docLines.push_back(buf);
    }
    bool sawLogcat = false;
    std::vector<std::string> cmds = extractShellCmds(docLines, &sawLogcat);
    if (cmds.empty())
        return;
    if (sawLogcat)
        tryApplyLexer();
    // Upstream pipes every command through one shell session; here each
    // command runs as `adb shell <cmd>`, streaming into the document. A
    // streaming logcat occupies the session exactly like Windows.
    std::string joined;
    for (size_t i = 0; i < cmds.size(); i++) {
        if (i) joined += " ; ";
        joined += cmds[i];
    }
    startStreaming(@[ @"shell", @(joined.c_str()) ], MI_SHELL);
}

void onMenuCapture() {
    dispatch_async(
        dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *err = nil;
        NSData *png = runAdbCollect(@[ @"exec-out", @"screencap", @"-p" ],
                                    30.0, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!png || png.length < 8) {
                popupAdbProblem(err ?: @"screencap produced no data.");
                return;
            }
            mkdir(gSettings.workingDirectory.c_str(), 0755);
            NSString *dest = [NSString
                stringWithFormat:@"%s/device.png",
                                 gSettings.workingDirectory.c_str()];
            if (![png writeToFile:dest atomically:YES]) {
                alertBox(@"AndroidLogger",
                         [NSString stringWithFormat:@"Could not write %@", dest]);
                return;
            }
            if (gSettings.autoShowCapture)
                [[NSWorkspace sharedWorkspace]
                    openURL:[NSURL fileURLWithPath:dest]];
        });
    });
}

/* ---- settings dialog ---- */

} // namespace

@interface AlSettingsController : NSObject
- (void)show;
@end

namespace {
AlSettingsController *gSettingsDlg = nil;

void onMenuSettings();
void onMenuAbout();
} // namespace

@implementation AlSettingsController {
    NSPanel *_panel;
    NSTextField *_workDir, *_tag, *_adbPath;
    NSPopUpButton *_level;
    NSButton *_autoShow;
}

- (void)buildIfNeeded {
    if (_panel) return;

    NSTextField *workLabel = [NSTextField labelWithString:@"Working directory:"];
    _workDir = [NSTextField textFieldWithString:@""];
    [_workDir.widthAnchor constraintEqualToConstant:280].active = YES;
    NSButton *browse = [NSButton buttonWithTitle:@"Browse…"
                                          target:self
                                          action:@selector(browseClicked:)];

    NSTextField *levelLabel = [NSTextField labelWithString:@"Logcat level:"];
    _level = [[NSPopUpButton alloc] init];
    [_level addItemsWithTitles:@[ @"V", @"D", @"I", @"W", @"E" ]];

    NSTextField *tagLabel = [NSTextField labelWithString:@"Logcat tag:"];
    _tag = [NSTextField textFieldWithString:@"*"];
    [_tag.widthAnchor constraintEqualToConstant:140].active = YES;

    _autoShow = [NSButton checkboxWithTitle:@"Open screen captures automatically"
                                     target:nil
                                     action:nil];

    NSTextField *adbLabel = [NSTextField labelWithString:@"adb path (blank = auto-detect):"];
    _adbPath = [NSTextField textFieldWithString:@""];
    [_adbPath.widthAnchor constraintEqualToConstant:280].active = YES;

    NSButton *ok = [NSButton buttonWithTitle:@"OK" target:self action:@selector(okClicked:)];
    ok.keyEquivalent = @"\r";
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:self action:@selector(cancelClicked:)];

    NSStackView *row1 = [NSStackView stackViewWithViews:@[ workLabel, _workDir, browse ]];
    NSStackView *row2 = [NSStackView stackViewWithViews:@[ levelLabel, _level, tagLabel, _tag ]];
    NSStackView *row3 = [NSStackView stackViewWithViews:@[ adbLabel, _adbPath ]];
    NSStackView *btns = [NSStackView stackViewWithViews:@[ cancel, ok ]];
    NSStackView *stack = [NSStackView stackViewWithViews:@[ row1, row2, _autoShow, row3, btns ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 12;
    stack.edgeInsets = NSEdgeInsetsMake(16, 16, 16, 16);

    _panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 520, 230)
                                        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                          backing:NSBackingStoreBuffered
                                            defer:NO];
    _panel.title = @"AndroidLogger Settings";
    _panel.releasedWhenClosed = NO;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_panel.contentView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:_panel.contentView.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:_panel.contentView.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:_panel.contentView.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:_panel.contentView.bottomAnchor],
    ]];
    [_panel setContentSize:stack.fittingSize];
}

- (void)show {
    [self buildIfNeeded];
    _workDir.stringValue = @(gSettings.workingDirectory.c_str());
    [_level selectItemWithTitle:@(gSettings.logcatLevel.c_str())];
    if (!_level.selectedItem) [_level selectItemWithTitle:@"V"];
    _tag.stringValue = @(gSettings.logcatTag.c_str());
    _autoShow.state = gSettings.autoShowCapture ? NSControlStateValueOn
                                                : NSControlStateValueOff;
    _adbPath.stringValue = @(gSettings.adbPath.c_str());
    [_panel center];
    [_panel makeKeyAndOrderFront:nil];
}

- (void)browseClicked:(id)sender {
    NSOpenPanel *p = [NSOpenPanel openPanel];
    p.canChooseFiles = NO;
    p.canChooseDirectories = YES;
    p.canCreateDirectories = YES;
    if ([p runModal] == NSModalResponseOK && p.URL)
        _workDir.stringValue = p.URL.path;
}

- (void)okClicked:(id)sender {
    gSettings.workingDirectory = _workDir.stringValue.UTF8String;
    if (gSettings.workingDirectory.empty())
        gSettings.workingDirectory = defaultWorkingDir();
    gSettings.logcatLevel = _level.titleOfSelectedItem.UTF8String;
    gSettings.logcatTag = _tag.stringValue.UTF8String;
    if (gSettings.logcatTag.empty()) gSettings.logcatTag = "*";
    gSettings.autoShowCapture = _autoShow.state == NSControlStateValueOn;
    gSettings.adbPath = _adbPath.stringValue.UTF8String;
    saveSettings();
    [_panel orderOut:nil];
}

- (void)cancelClicked:(id)sender { [_panel orderOut:nil]; }

@end

namespace {

void onMenuSettings() {
    if (!gSettingsDlg) gSettingsDlg = [[AlSettingsController alloc] init];
    [gSettingsDlg show];
}

void onMenuAbout() {
    NSAlert *a = [[NSAlert alloc] init];
    a.messageText = @"AndroidLogger";
    a.informativeText =
        @"Android logcat tools: colorized logcat lexer, App/Radio log "
        @"capture into the current document, '>'-prefixed adb shell "
        @"commands, and device screen capture — through your own adb.\n\n"
        @"The logcat lexer needs Nextpad++ 1.1.5 or newer; styles live in "
        @"Settings → Style Configurator → AndroidLogger.\n\n"
        @"Original Windows plugin © 2015 Simbaba (Nanjing), GPL v2+\n"
        @"https://sourceforge.net/p/androidlogger\n\n"
        @"macOS port v1.0.0 (subset — see README)";
    [a addButtonWithTitle:@"OK"];
    [a runModal];
}

// plugins/Config/AndroidLogger.xml is load-bearing for the lexer half —
// re-copy only when missing so Style Configurator edits survive.
void ensureConfigXml() {
    std::string dir = pluginsConfigDirUtf8();
    if (dir.empty()) return;
    std::string dest = dir + "/AndroidLogger.xml";
    struct stat st{};
    if (stat(dest.c_str(), &st) == 0) return;
    std::string src = moduleDirUtf8() + "/resources/AndroidLogger.xml";
    [[NSFileManager defaultManager]
        copyItemAtPath:@(src.c_str())
                toPath:@(dest.c_str())
                 error:nil];
}

} // namespace

/* ---- exports ---- */

extern "C" {

NPP_EXPORT void setInfo(struct NppData data) {
    nppData = data;
    ensureConfigXml();
    loadSettings();
}

NPP_EXPORT const char *getName(void) {
    return PLUGIN_NAME;
}

NPP_EXPORT FuncItem *getFuncsArray(int *nbF) {
    auto set = [](int i, const char *name, PFUNCPLUGINCMD fn) {
        memset(&funcItem[i], 0, sizeof(FuncItem));
        snprintf(funcItem[i]._itemName, sizeof(funcItem[i]._itemName), "%s", name);
        funcItem[i]._pFunc = fn;
    };
    set(MI_APP_LOG, "App Log", onMenuLogApp);
    set(MI_RADIO_LOG, "Radio Log", onMenuLogRadio);
    set(MI_SHELL, "Android Shell", onMenuAdbCmd);
    set(MI_CAPTURE, "Capture", onMenuCapture);
    set(MI_SETTINGS, "Settings", onMenuSettings);
    set(MI_ABOUT, "About", onMenuAbout);
    *nbF = MI_COUNT;
    return funcItem;
}

NPP_EXPORT void beNotified(SCNotification *n) {
    if (!n) return;
    switch (n->nmhdr.code) {
    case NPPN_BUFFERACTIVATED:
    case NPPN_LANGCHANGED:
    case NPPN_WORDSTYLESUPDATED: {
        // hideFoldMargin parity — margins are per-tab editor views on this
        // host, so re-apply at activation when the buffer is on our lexer.
        intptr_t langType = npp(NPPM_GETBUFFERLANGTYPE,
                                (uintptr_t)n->nmhdr.idFrom, 0);
        if (langType >= 95) {
            char name[128] = {0};
            npp(NPPM_GETLANGUAGENAME, (uintptr_t)langType, (intptr_t)name);
            if (strcmp(name, PLUGIN_NAME) == 0)
                hideFoldMarginOnCurrent();
        }
        break;
    }
    case NPPN_SHUTDOWN:
        stopStreaming();
        break;
    default:
        break;
    }
}

NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) {
    return 1;
}

} // extern "C"
