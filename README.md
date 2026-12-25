# AndroidLogger (macOS)

macOS port of **AndroidLogger** by Simbaba (GPL v2+,
https://sourceforge.net/p/androidlogger) for Nextpad++ — a PRACTICAL SUBSET
of the Windows plugin:

- **Logcat lexer**: the `AndroidLogger` language colors logcat lines by
  level (V/D/I/W/E, user level F) and by user tags (`System.err`,
  `am_crash`, `kernel`, `RILJ` — editable in
  `plugins/Config/AndroidLogger.xml` / Style Configurator). Claims `.log`
  and `.1`…`.10` like Windows. **Requires Nextpad++ 1.1.5** (external-lexer
  support); on older hosts the adb commands still work, the lexer is
  simply absent.
- **App Log / Radio Log**: stream `adb logcat -v time …` (tag/level from
  Settings) into the current document — append + scroll, exactly the
  upstream flow. The menu item stays checked while streaming; click again
  or switch documents to stop.
- **Android Shell**: runs the `>`-prefixed command lines of the current
  document through `adb shell` (`#` and blank lines are skipped, the first
  other line stops the scan — upstream contract), output appended.
- **Capture**: `adb exec-out screencap -p` →
  `<WorkingDirectory>/device.png`, opened with the default viewer when
  "AutoShowCapture" is on.
- **Settings**: same `AndroidLogger.ini` keys (WorkingDirectory,
  LogcatLevel, LogcatTag, AutoShowCapture) + a macOS-only `AdbPath`
  override.

adb is **the user's own**: `AdbPath` ini key → `$ANDROID_HOME` /
`$ANDROID_SDK_ROOT` / `~/Library/Android/sdk` platform-tools → `$PATH`.
Nothing is bundled.

## Not ported (deliberate)

- The device file-browser panel (Filer), MonkeyRunner, the update check,
  and the direct adb-server socket protocol (framebuffer/shell services) —
  replaced by spawning the adb binary.
- Toolbar icons (menu commands only).
- The Windows screenshot path saved `device.bmp`; this port saves
  `device.png` (what `screencap -p` emits natively).

## Build

```sh
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j8
cmake --install build
```

Offline test harness: `tests/harness.mm` (20 checks — arg builders, `>`
line scan, lexer classification against the shipped wordlists, fake-adb
pipe plumbing incl. >64KB drains and binary payloads).
