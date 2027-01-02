# bloodrive

A native Mac agent, written in [Blood](https://github.com/anomalyco/blood), that you talk to and that operates your Mac while you watch.

**Early work.** Today it can read a window. It can't click, type or listen yet. The plan is in [the roadmap](https://github.com/chandeldivyam/bloodrive/issues/9).

## Try it

You need an Apple Silicon Mac with macOS 15 or later and the Xcode Command Line Tools.

```sh
./scripts/test.sh                  # downloads the pinned Blood compiler, tests and builds
.build/bloodrive see               # switch to another app within 3 seconds
```

`see` needs Accessibility access for the terminal you run it from: System Settings > Privacy & Security > Accessibility.

```
Mail · window "Inbox" · everything visible
#1 search field "Search" · empty
#2 outline "Mailboxes"
  #3 row "Inbox · 12" · open · selected
    #4 row "Receipts"
#5 table "Messages" · rows 1–2 of 3,000
  #6 row "Ada · Lunch on Friday?" · selected
    #7 button "Delete"
  #8 row "Grace · Report"
    #9 button "Delete"
```

This list is what a model will get to work with. The first line says how much of the window it is: `everything visible`, `cut short`, `still loading`, `page not ready` or `page is empty`. If the app didn't answer some of our questions, it says how many, such as `2 unreadable`.

While a menu or a sheet is open, nothing behind it can be used, so then the list is only of that. A number means the same thing for as long as the program runs, and is never used for another.

It reads one window and sends nothing anywhere. It prints everything it can read, so treat its output as private. macOS never gives out what's in a password field, only that it's filled in.

## Known gaps

- Some apps describe little or nothing of their windows to macOS. Pictures without a description aren't listed.
- Chrome and Electron apps tell only a screen reader which boxes are ticked. When a window needs it, `see` asks them to treat it like one. That takes up to five seconds the first time, and it's put back at the end.
- Browsers stop describing a page once another window has covered all of it for a few seconds. You'll see `page not ready`.
- In Safari, a list that scrolls inside a page doesn't say that it goes on.
- Firefox hasn't been tested.

## Licence

[MIT](LICENSE)
