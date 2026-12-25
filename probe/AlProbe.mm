// In-app probe for AndroidLogger.macos. DO NOT run from the porting fork —
// the orchestrator installs it beside AndroidLogger and launches the app.
// Prereqs are in PROBE.md (seeded ini with AdbPath -> fake adb, fixtures).
// Log: /tmp/claude-502/cs-probe/al-probe.log
#import <Cocoa/Cocoa.h>
#include "Scintilla.h"
#include "NppPluginInterfaceMac.h"
#include <cstdio>
#include <cstring>
#include <string>
#include <sys/stat.h>

static NppData g_npp;
static FILE *g_log = nullptr;
static int g_fail = 0;

#define DIR_ "/tmp/claude-502/cs-probe"
#define F_LOG DIR_ "/al-test.log"

static const char *kDoc =
    "12-25 01:02:03.456 E/Crash   ( 123): boom\n"
    "12-25 01:02:03.457 W/Thing   ( 123): careful\n"
    "12-25 01:02:03.458 I/Boot    ( 123): ok\n";

static void P(bool ok, const char *what) {
    if (!ok) g_fail++;
    fprintf(g_log, "[%s] %s\n", ok ? "PASS" : "FAIL", what);
    fflush(g_log);
}
static intptr_t npp(uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._nppHandle, msg, w, l);
}
static intptr_t sci(uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._scintillaMainHandle, msg, w, l);
}
static void touch(const char *p) { FILE *f = fopen(p, "w"); if (f) fclose(f); }

static void runStep(int step);
static void next(int step, double delay) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ runStep(step); });
}

static BOOL clickPluginItem(NSString *pluginName, NSString *itemTitle) {
    for (NSMenuItem *top in NSApp.mainMenu.itemArray) {
        if (!top.submenu || ![top.submenu.title isEqualToString:@"Plugins"])
            continue;
        for (NSMenuItem *p in top.submenu.itemArray) {
            if (![p.title isEqualToString:pluginName]) continue;
            for (NSMenuItem *cmd in p.submenu.itemArray)
                if ([cmd.title isEqualToString:itemTitle])
                    return [NSApp sendAction:cmd.action to:cmd.target from:cmd];
        }
    }
    return NO;
}

static std::string curText() {
    intptr_t len = sci(SCI_GETTEXTLENGTH);
    std::string s((size_t)len + 1, '\0');
    sci(SCI_GETTEXT, (uintptr_t)len + 1, (intptr_t)s.data());
    s.resize((size_t)len);
    return s;
}

static void runStep(int step) {
    switch (step) {
    case 0: {
        g_log = fopen(DIR_ "/al-probe.log", "w");
        if (!g_log) return;
        FILE *f = fopen(F_LOG, "w");
        if (f) { fputs(kDoc, f); fclose(f); }
        P(npp(NPPM_DOOPEN, 0, (intptr_t)F_LOG) == 1, "DOOPEN al-test.log");
        next(1, 2.0);
        break;
    }
    case 1: {
        // Lexer registration: .log is claimed by the AndroidLogger language.
        uintptr_t buf = (uintptr_t)npp(NPPM_GETCURRENTBUFFERID);
        intptr_t langType = npp(NPPM_GETBUFFERLANGTYPE, buf, 0);
        char name[128] = {0};
        npp(NPPM_GETLANGUAGENAME, (uintptr_t)langType, (intptr_t)name);
        fprintf(g_log, "  lang: '%s' (type %ld)\n", name, (long)langType);
        P(langType >= 95 && strcmp(name, "AndroidLogger") == 0,
          "fixture .log got the AndroidLogger external lexer");
        // Styles on the classified lines (styleIDs from AndroidLogger.xml).
        std::string t(kDoc);
        intptr_t eLine = 0;
        intptr_t wLine = (intptr_t)t.find("12-25 01:02:03.457");
        int styleE = (int)sci(SCI_GETSTYLEAT, (uintptr_t)(eLine + 2));
        int styleW = (int)sci(SCI_GETSTYLEAT, (uintptr_t)(wLine + 2));
        fprintf(g_log, "  styleAt(E-line)=%d styleAt(W-line)=%d\n", styleE, styleW);
        P(styleE == 4, "E line styled COLOR_ERROR (4)");
        P(styleW == 3, "W line styled COLOR_WARNING (3)");
        // App Log via the fake adb (AdbPath seeded in the ini).
        P(clickPluginItem(@"AndroidLogger", @"App Log"),
          "App Log menu invoked");
        next(2, 2.5);
        break;
    }
    case 2: {
        std::string t = curText();
        fprintf(g_log, "  tail: '%.120s'\n",
                t.size() > 160 ? t.c_str() + t.size() - 120 : t.c_str());
        P(t.find("fake-logcat-line-1") != std::string::npos &&
              t.find("fake-logcat-line-3") != std::string::npos,
          "fake adb logcat lines streamed into the document");
        // Capture via the fake adb (AutoShowCapture=0 in the seeded ini).
        P(clickPluginItem(@"AndroidLogger", @"Capture"), "Capture invoked");
        next(3, 2.5);
        break;
    }
    case 3: {
        std::string png = std::string(DIR_) + "/al-work/device.png";
        struct stat st{};
        bool exists = stat(png.c_str(), &st) == 0 && st.st_size > 8;
        P(exists, "device.png written to the working directory");
        if (exists) {
            FILE *f = fopen(png.c_str(), "rb");
            unsigned char sig[8] = {0};
            if (f) { fread(sig, 1, 8, f); fclose(f); }
            P(sig[0] == 0x89 && sig[1] == 'P' && sig[2] == 'N' && sig[3] == 'G',
              "device.png has the PNG signature");
        } else {
            P(false, "device.png has the PNG signature");
        }
        sci(SCI_SETSAVEPOINT);
        npp(NPPM_MENUCOMMAND, 0, 41003 /*IDM_FILE_CLOSE*/);
        next(4, 1.0);
        break;
    }
    case 4: {
        fprintf(g_log, "RESULT: %s\n", g_fail == 0 ? "ALL PASS" : "FAILURES");
        fclose(g_log);
        g_log = nullptr;
        touch(DIR_ "/al-probe-done");
        break;
    }
    }
}

static void noop(void) {}
static FuncItem g_items[1];

NPP_EXPORT void setInfo(struct NppData d) { g_npp = d; }
NPP_EXPORT const char *getName(void) { return "AlProbe"; }
NPP_EXPORT FuncItem *getFuncsArray(int *count) {
    strncpy(g_items[0]._itemName, "AlProbe noop", sizeof(g_items[0]._itemName) - 1);
    g_items[0]._pFunc = noop;
    *count = 1;
    return g_items;
}
NPP_EXPORT void beNotified(SCNotification *n) {
    if (n && n->nmhdr.code == NPPN_READY) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ runStep(0); });
    }
}
NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 1; }
