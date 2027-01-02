# bloodrive

A native Mac agent, written in [Blood](https://github.com/anomalyco/blood), that you talk to and that operates your Mac while you watch.

**Early work.** Today it can read a window, and press and fill in what you tell it to. It can't type, click or listen yet, and there's no model in it. The plan is in [the roadmap](https://github.com/chandeldivyam/bloodrive/issues/9).

## Try it

You need an Apple Silicon Mac with macOS 15 or later and the Xcode Command Line Tools.

```sh
./scripts/test.sh                  # downloads the pinned Blood compiler, tests and builds
.build/bloodrive see               # switch to another app within 3 seconds
.build/bloodrive act               # the same, and then you say what to do there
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

### Doing something

`act` lets you play the model. It shows the list, you give a command, it says what came of that, and then it shows the list again (left out here):

```
Mail · window "Inbox" · everything visible
#1 list "Messages"
  #2 text "Ada · Lunch on Friday?"
  #3 button "Delete"
  #4 text "Grace · Report"
  #5 button "Delete"
#6 button "Empty trash"

> press #3 expect no "Lunch on Friday?"
Worked: "Lunch on Friday?" is gone. (13 ms)

> press #6 expect "Trash is empty"
Unclear: `press #6` was sent. "Trash is empty" hasn't turned up. Nothing has changed in the window since.

> press #6 expect "Trash is empty"
I can't tell whether "Empty trash" worked. Press it again? (yes or no) no
Not sent: You didn't say yes.
```

`set #4 on` ticks a box, and `set #5 "Hello"` fills in a field or picks from a popup. `.build/bloodrive` without anything else lists all of it.

There are only three outcomes:

- **Worked** means that we saw it happen while the command ran. That a text is there isn't enough. An old message that scrolls into sight looks just like one that has been sent, so its place has to show that it's new.
- **Unclear** means that something was sent, and we can't tell whether it worked. It says what has changed since.
- **Not sent** means that nothing at all was sent, so it's safe to try again.

Right before anything is sent, it checks that everything around it still is as in the list you saw. If the row belongs to someone else by now, or a dialog lies over the button, nothing goes out. And it never does again what may have worked already, unless you say yes.

**You can stop it at any time.** Any key, click or scrolling ends what it's doing, and so does moving the pointer more than a little. That usually takes less than a millisecond, or about 5 in a password field, because that hides the keyboard from every app. If bloodrive itself can't tell any more whether you touch anything, it stops as well: after 50 milliseconds, or after 15 in a password field. If you tap a key for an even shorter time there, it can take half a second. For this, `act` also needs Input Monitoring access: System Settings > Privacy & Security > Input Monitoring.

## Known gaps

- Some apps describe little or nothing of their windows to macOS. Pictures without a description aren't listed.
- Chrome and Electron apps tell only a screen reader which boxes are ticked, and only a screen reader can press anything on their pages. When a window needs it, we ask them to treat us like one. That takes two to five seconds the first time. It's put back at the end, unless bloodrive crashes or gets killed.
- Chrome and Electron apps show a box as ticked before their page has agreed to it. Once the page has answered, the box has the focus, so we wait for that. If it had the focus already, nothing tells us, and the outcome is unclear.
- Browsers stop describing a page once another window has covered all of it for a few seconds. You'll see `page not ready`.
- In Safari, a list that scrolls inside a page doesn't say that it goes on.
- Some lists hold nothing but the rows in sight, or use a row again once it's out of sight. At the end of such a list, a new row can't be told from one that was scrolled to, so that's unclear. The same goes for text on a page behind a dialog that has just closed.
- Some lists name only the rows that are still ahead. At the end of such a list, a row that has scrolled out of sight can look as if it had been deleted.
- When a row is used again for an entry that says almost the same, it can look as if the row itself had changed. And a feed that gives each article an address and a title of its own while it scrolls can look like another page.
- A slideshow or a player that doesn't say that it's a list can move on by itself while we wait. Then it can look as if what it showed before was gone, or as if what it shows now was the answer to a command.
- A page that closes or goes on to another address doesn't prove that a text on it was deleted, because it can still be there. So `expect no` is unclear then.
- If something next to a text never stops moving, we can't tell whether that text is new.
- Of a text with more than 2,000 characters, we read only what's in sight. What turns up there can have been there before, so that's unclear.
- After an unclear press, it asks before anything that could do the same again. That ends once you've said yes and it has worked, but only for the very same button, and only if nothing else in the window has changed in between. In a chat, which has gone on by then, or on a page that makes its buttons anew, it keeps asking.
- What can only be clicked or typed into has to wait for [the next step](https://github.com/chandeldivyam/bloodrive/issues/11), such as the tabs and the address bar of a browser, menus that a page draws itself, and password fields in Safari.
- A row in an app gets selected and never pressed, because pressing a reminder ticks it off. If it can't be selected, nothing is sent.
- If an app isn't in front, a sheet that opens there can bring another of its windows forward. Then the sheet isn't what we look at, and the outcome is unclear.
- Firefox and VS Code haven't been tested.

## Licence

[MIT](LICENSE). What comes from other projects is in [THIRD_PARTY.md](THIRD_PARTY.md).
