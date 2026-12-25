# AndroidLogger in-app probe — orchestrator instructions

The porting fork did NOT touch the app. Offline harness (already run,
20/20 ALL PASS): `tests/harness.mm` — build line in its header.

## Setup (before launching the app)

1. Install the plugin: `cmake --install build` (installs the dylib +
   resources AND `plugins/Config/AndroidLogger.xml`, which is load-bearing
   for the lexer half — requires host 1.1.5).
2. Build + install the probe:
   ```sh
   clang++ -std=c++17 -fobjc-arc -ObjC++ -dynamiclib -O2 \
     -arch arm64 -arch x86_64 \
     -I ../../notepad-plus-plus-macos/src \
     -I ../../notepad-plus-plus-macos/scintilla/include \
     -framework Cocoa probe/AlProbe.mm -o probe/AlProbe.dylib
   # -> plugins/AlProbe/AlProbe.dylib
   ```
   (prebuilt universal `probe/AlProbe.dylib` is committed)
3. Fixtures + fake adb:
   ```sh
   mkdir -p /tmp/claude-502/cs-probe/al-work
   cat > /tmp/claude-502/cs-probe/fake-adb <<'EOF'
   #!/bin/sh
   case "$1" in
     logcat)
       printf '12-25 01:02:04.000 I/Fake    ( 999): fake-logcat-line-1\n'
       printf '12-25 01:02:04.001 W/Fake    ( 999): fake-logcat-line-2\n'
       printf '12-25 01:02:04.002 E/Fake    ( 999): fake-logcat-line-3\n'
       sleep 1
       ;;
     exec-out)
       printf '\211PNG\r\n\032\n'
       head -c 5000 /dev/zero
       ;;
     shell)
       shift; echo "shell-ok: $*"
       ;;
   esac
   EOF
   chmod +x /tmp/claude-502/cs-probe/fake-adb
   ```
4. Seed the plugin ini (`plugins/Config/AndroidLogger.ini`):
   ```ini
   [AndroidLogger]
   WorkingDirectory=/tmp/claude-502/cs-probe/al-work
   LogcatLevel=V
   LogcatTag=*
   AutoShowCapture=0
   AdbPath=/tmp/claude-502/cs-probe/fake-adb
   ```
   (`AutoShowCapture=0` so no Preview window opens on your machine.)
5. Clear stale markers: `rm -f /tmp/claude-502/cs-probe/al-probe-done
   /tmp/claude-502/cs-probe/al-probe.log`
6. Launch with a KEEPER tab (the probe closes its own fixture at the end):
   `open -a "Nextpad++" <some keeper file>`; wait for
   `/tmp/claude-502/cs-probe/al-probe-done` (~12 s), read
   `/tmp/claude-502/cs-probe/al-probe.log`.

## Expected PASS list (8)

- DOOPEN al-test.log
- fixture .log got the AndroidLogger external lexer
- E line styled COLOR_ERROR (4)
- W line styled COLOR_WARNING (3)
- App Log menu invoked
- fake adb logcat lines streamed into the document
- Capture invoked + device.png written + PNG signature (3 checks)

RESULT: ALL PASS

NOTE: if another plugin/UDL claims `.log` on this machine, the lexer checks
will fail for environment reasons — check the logged lang name first (same
lesson as the EnhanceAnyLexer probe round).

## Cleanup

Remove `plugins/AlProbe/`, the seeded `plugins/Config/AndroidLogger.ini`,
`plugins/Config/AndroidLogger.xml` if you want a pristine config state, and
`/tmp/claude-502/cs-probe/al-*` + `fake-adb`.

## Manual checks for the visual pass

Settings dialog round-trip, About, App Log toggle-off (second click stops
the stream), Android Shell with a doc of `>` lines, lexer colors in Style
Configurator → AndroidLogger.
