/*
  AndroidLogger: Android Logger plugin for Notepad++ / Nextpad++ (macOS port)
  Original Windows plugin Copyright (C) 2015 Simbaba at Najing
  <zhaoxi.du@gmail.com>, GPL v2+ (per-file headers).

  macOS port: the upstream ILexer (lvOriginal) is re-based on the host's
  Lexilla DefaultLexer (ILexer5) — the per-line classification algorithm is
  unchanged.
*/
#ifndef ANDROIDLOGGER_LOGLEXER_H
#define ANDROIDLOGGER_LOGLEXER_H

#include "ILexer.h"
#include "LexerModule.h"
#include "DefaultLexer.h"
#include "WordList.h"

namespace LoggerLexer {

// Wordlist indices (== keywordClass in AndroidLogger.xml).
enum LogState {
    LOG_V = 0,
    LOG_D,
    LOG_I,
    LOG_W,
    LOG_E,
    LOG_USER_LEVEL,
    LOG_USER_TAG1,
    LOG_USER_TAG2,
    LOG_USER_TAG3,
};

// Style ids (== styleID in AndroidLogger.xml).
enum LogColor {
    COLOR_VERBOSE = 0,
    COLOR_DEBUG,
    COLOR_INFO,
    COLOR_WARNING,
    COLOR_ERROR,
    COLOR_USER_LEVEL,
    COLOR_USER_TAG1,
    COLOR_USER_TAG2,
    COLOR_USER_TAG3,
};

class LogLexer : public Lexilla::DefaultLexer {
public:
    LogLexer();
    virtual ~LogLexer();

    static Scintilla::ILexer5 *LexerFactory();

    Sci_Position SCI_METHOD WordListSet(int n, const char *wl) override;
    void SCI_METHOD Lex(Sci_PositionU startPos, Sci_Position lengthDoc,
                        int initStyle, Scintilla::IDocument *pAccess) override;
    void SCI_METHOD Fold(Sci_PositionU startPos, Sci_Position lengthDoc,
                         int initStyle, Scintilla::IDocument *pAccess) override;

    // Pure classification used by Lex() and by the offline harness:
    // returns the style id for one line of text.
    int classifyLine(const char *line, size_t len) const;

private:
    Lexilla::WordList keywords_v, keywords_d, keywords_i, keywords_w,
        keywords_e, keywords_user_level, keywords_user_tag1,
        keywords_user_tag2, keywords_user_tag3;
};

Lexilla::LexerFactoryFunction GetLexerFactoryByIndex(int index);

} // namespace LoggerLexer

#endif
