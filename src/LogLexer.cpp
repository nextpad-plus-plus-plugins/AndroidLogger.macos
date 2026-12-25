/*
  AndroidLogger: Android Logger plugin for Notepad++ / Nextpad++ (macOS port)
  Original Windows plugin Copyright (C) 2015 Simbaba at Najing
  <zhaoxi.du@gmail.com>, GPL v2+ (per-file headers).

  Per-line logcat classification ported verbatim from Source/LogLexer.cpp:
  the first level letter on a line (before any '(') picks the style; lines
  whose tag (the word after "X/") is in a user tag list get that tag's
  style; unmatched lines are verbose.
*/
#include <cassert>
#include <cctype>
#include <cstring>
#include <string>

#include "ILexer.h"
#include "Scintilla.h"
#include "LexAccessor.h"
#include "LexerModule.h"
#include "CharacterSet.h"

#include "LogLexer.h"

using namespace Scintilla;
using namespace Lexilla;

namespace LoggerLexer {

Scintilla::ILexer5 *LogLexer::LexerFactory() {
    return new LogLexer();
}

Lexilla::LexerFactoryFunction GetLexerFactoryByIndex(int index) {
    return (index == 0) ? LogLexer::LexerFactory : nullptr;
}

// SCLEX_AUTOMATIC per the GedcomLexer precedent for external lexers.
LogLexer::LogLexer() : DefaultLexer("AndroidLogger", 1000) {}

LogLexer::~LogLexer() {}

Sci_Position SCI_METHOD LogLexer::WordListSet(int n, const char *wl) {
    WordList *wordListN = nullptr;
    switch (n) {
    case LOG_V: wordListN = &keywords_v; break;
    case LOG_D: wordListN = &keywords_d; break;
    case LOG_I: wordListN = &keywords_i; break;
    case LOG_W: wordListN = &keywords_w; break;
    case LOG_E: wordListN = &keywords_e; break;
    case LOG_USER_LEVEL: wordListN = &keywords_user_level; break;
    case LOG_USER_TAG1: wordListN = &keywords_user_tag1; break;
    case LOG_USER_TAG2: wordListN = &keywords_user_tag2; break;
    case LOG_USER_TAG3: wordListN = &keywords_user_tag3; break;
    default: break;
    }
    Sci_Position firstModification = -1;
    if (wordListN) {
        if (wordListN->Set(wl))
            firstModification = 0;
    }
    return firstModification;
}

// Upstream algorithm, line-at-a-time:
//  * walk the line's characters; stop the walk at '(';
//  * the first character that is in one of the level wordlists decides the
//    level; then the tag word starting 2 chars later (after "X/") may
//    override via the user tag lists;
//  * a line with no level letter is verbose.
int LogLexer::classifyLine(const char *line, size_t len) const {
    int state = -1;
    for (size_t i = 0; i < len; i++) {
        char ch[2] = {line[i], 0};
        if (ch[0] == '(')
            return COLOR_VERBOSE;

        if (keywords_v.InList(ch)) state = LOG_V;
        else if (keywords_d.InList(ch)) state = LOG_D;
        else if (keywords_i.InList(ch)) state = LOG_I;
        else if (keywords_w.InList(ch)) state = LOG_W;
        else if (keywords_e.InList(ch)) state = LOG_E;
        else if (keywords_user_level.InList(ch)) state = LOG_USER_LEVEL;
        else state = -1;

        if (state != -1) {
            // Extract the tag word after "X/" (skip leading spaces; stop on
            // space, '(' or ':'), upstream buffer size 64.
            char words[64] = {0};
            int w = 0;
            for (size_t j = i + 2; j < len && w < 63; j++) {
                char c = line[j];
                if (!isspace((unsigned char)c) && c != '(' && c != ':') {
                    words[w++] = c;
                } else if (w == 0) {
                    continue;
                } else {
                    break;
                }
            }
            words[w] = '\0';
            if (keywords_user_tag1.InList(words)) state = LOG_USER_TAG1;
            else if (keywords_user_tag2.InList(words)) state = LOG_USER_TAG2;
            else if (keywords_user_tag3.InList(words)) state = LOG_USER_TAG3;
            break;
        }
    }

    switch (state) {
    case LOG_E: return COLOR_ERROR;
    case LOG_W: return COLOR_WARNING;
    case LOG_I: return COLOR_INFO;
    case LOG_D: return COLOR_DEBUG;
    case LOG_USER_LEVEL: return COLOR_USER_LEVEL;
    case LOG_USER_TAG1: return COLOR_USER_TAG1;
    case LOG_USER_TAG2: return COLOR_USER_TAG2;
    case LOG_USER_TAG3: return COLOR_USER_TAG3;
    case LOG_V:
    default:
        return COLOR_VERBOSE;
    }
}

void SCI_METHOD LogLexer::Lex(Sci_PositionU startPos, Sci_Position lengthDoc,
                              int /*initStyle*/, IDocument *pAccess) {
    LexAccessor styler(pAccess);
    Sci_Position line = styler.GetLine((Sci_Position)startPos);
    Sci_Position endPos = (Sci_Position)startPos + lengthDoc;

    styler.StartAt((Sci_Position)startPos);
    styler.StartSegment((Sci_Position)startPos);

    Sci_Position lineStart = styler.LineStart(line);
    while (lineStart < endPos && lineStart < styler.Length()) {
        Sci_Position lineEnd = styler.LineStart(line + 1) - 1; // incl. EOL
        if (lineEnd < lineStart)
            lineEnd = styler.Length() - 1;
        Sci_Position lastDoc = styler.Length() - 1;
        if (lineEnd > lastDoc)
            lineEnd = lastDoc;

        std::string text;
        text.reserve((size_t)(lineEnd - lineStart + 1));
        for (Sci_Position p = lineStart; p <= lineEnd; p++) {
            char c = styler.SafeGetCharAt(p, '\0');
            if (c == '\r' || c == '\n')
                break;
            text.push_back(c);
        }

        int style = classifyLine(text.c_str(), text.size());
        styler.ColourTo(lineEnd, style);

        line++;
        lineStart = styler.LineStart(line);
        if (lineStart == 0)
            break; // safety (LineStart returns 0 past the end on some docs)
    }
    styler.Flush();
}

void SCI_METHOD LogLexer::Fold(Sci_PositionU, Sci_Position, int, IDocument *) {
    // Upstream has no folding.
}

} // namespace LoggerLexer
