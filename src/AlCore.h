// AlCore.h — pure, host-free logic shared by the plugin and the offline
// harness: logcat argument builders (upstream parity) and the '>'-line
// shell-command extractor.
#ifndef ANDROIDLOGGER_ALCORE_H
#define ANDROIDLOGGER_ALCORE_H

#include <cstring>
#include <string>
#include <vector>

namespace AlCore {

// onMenuLogApp parity: logcat -v time [TAG]:LEVEL [*:S]
inline std::vector<std::string> buildAppLogArgs(const std::string &level,
                                                const std::string &tag) {
    std::vector<std::string> args{"logcat", "-v", "time"};
    bool valid = level.size() == 1 && strchr("VDIWE", level[0]) != nullptr;
    if (valid) {
        std::string spec = (tag.empty() ? "*" : tag) + ":" + level;
        args.push_back(spec);
        if (!tag.empty() && tag[0] != '*')
            args.push_back("*:S");
    }
    return args;
}

// onMenuLogRadio parity: logcat -b radio -v time *:LEVEL
inline std::vector<std::string> buildRadioLogArgs(const std::string &level) {
    std::vector<std::string> args{"logcat", "-b", "radio", "-v", "time"};
    bool valid = level.size() == 1 && strchr("VDIWE", level[0]) != nullptr;
    if (valid)
        args.push_back(std::string("*:") + level);
    return args;
}

// getCurAllAdbCmds parity: '>' lines are commands, '#'/empty are skipped,
// anything else stops the scan.
inline std::vector<std::string>
extractShellCmds(const std::vector<std::string> &lines, bool *sawLogcat) {
    std::vector<std::string> cmds;
    if (sawLogcat) *sawLogcat = false;
    for (const std::string &raw : lines) {
        std::string line = raw;
        while (!line.empty() && (line.back() == '\r' || line.back() == '\n'))
            line.pop_back();
        if (!line.empty() && line[0] == '>') {
            if (line.find("logcat") != std::string::npos && sawLogcat)
                *sawLogcat = true;
            cmds.push_back(line.substr(1));
        } else if (!line.empty() && line[0] == '#') {
            continue;
        } else if (line.empty()) {
            continue;
        } else {
            break;
        }
    }
    return cmds;
}

} // namespace AlCore

#endif
