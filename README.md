# bloodrive

A native Mac agent, written in [Blood](https://github.com/anomalyco/blood), that you talk to and that operates your Mac while you watch.

**Early work.** Today it can read a window. It can't click, type or listen yet. The plan is in [the proposal](https://github.com/chandeldivyam/bloodrive/issues/1).

## Try it

You need an Apple Silicon Mac with macOS 15 or later and the Xcode Command Line Tools.

```sh
./scripts/test.sh                  # downloads the pinned Blood compiler, tests and builds
.build/bloodrive observe           # switch to another app within 3 seconds
```

`observe` needs Accessibility access for the terminal you run it from: System Settings > Privacy & Security > Accessibility.

```
Fixture
#1 Window "Fixture"
#2 Button "Save"
#3 TextField "Name" = "Ada"
1 hidden: secure or unreadable
```

It reads one window and sends nothing anywhere. It doesn't read password fields, and it refuses known terminals, known password managers and the app that launched it. It does print ordinary text from the window, so treat its output as private.

**Known gaps:** apps that don't expose their controls to macOS accessibility show few or no elements. Some Electron apps are like this. A terminal panel inside another app, such as a code editor, isn't recognized as a terminal.
