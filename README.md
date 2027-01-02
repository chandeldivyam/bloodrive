# bloodrive

A native Mac agent, written in [Blood](https://github.com/anomalyco/blood), that you talk to and that operates your Mac while you watch.

**Early work.** Today it can read a window, and press, fill in and type what you tell it to. It can't click or listen yet, and there's no model in it. The plan is in [the roadmap](https://github.com/chandeldivyam/bloodrive/issues/9).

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

`act` lets you play the model. It shows the list, you give a command, it says what came of that and what has changed, and then it shows the new list (left out here):

```
Mail · window "Inbox" · everything visible
#1 list "Messages"
  #2 text "Ada · Lunch on Friday?"
  #3 button "Delete"
  #4 text "Grace · Report"
  #5 button "Delete"
#6 button "Empty trash"

> press #3
Sent: `press #3`. Gone: text "Ada · Lunch on Friday?", button "Delete".

> press #6
Sent: `press #6`. Nothing has changed in the window since.

> press #6
I saw no change after "Empty trash". Press it again? (yes or no) no
Not sent: You didn't say yes.
```

`set #4 on` ticks a box, and `set #5 "Hello"` fills in a field or picks from a popup. `type "Hello"` types to whatever has the focus, `type #5 "Hello"` at the end of a field, and `key cmd+s` presses a key. `.build/bloodrive` without anything else lists all of it.

There are only three outcomes:

- **Worked** means that the thing itself shows it, also once the window has come to rest: the box is ticked, the field says the text, or the popup shows the choice.
- **Sent** means that it went out. What has changed since then is listed, and the new list shows the rest. Whether that's what you wanted is for you to judge.
- **Not sent** means that what you asked for didn't go out, and why. If a part of it did, it says so.

Right before anything is sent, it checks that everything around it still is as in the list you saw. If the row belongs to someone else by now, or a dialog lies over the button, nothing goes out. And if it has seen no change after a press, the very same press asks you first. Otherwise someone could get a message twice because their app was slow.

**Keys go to the app in front,** so `type` and `key` bring the window there first, and wait until what has the focus in the list has the keyboard, too. A long text goes out in parts of up to 60 characters, and it stops between two of them if something else gets the keyboard. A line break is the Return key, and in a chat, that sends the message. So after each one, it goes on only if the field has a new line now. Nothing is ever typed a second time.

**You can stop it at any time.** Any key, click or scrolling ends what it's doing, and so does moving the pointer more than a little. That usually takes less than a millisecond, or about 5 in a password field, because that hides the keyboard from every app. If bloodrive itself can't tell any more whether you touch anything, it stops as well: after 50 milliseconds, or after 15 in a password field. If you tap a key for an even shorter time there, it can take half a second. For this, `act` also needs Input Monitoring access: System Settings > Privacy & Security > Input Monitoring.

## Known gaps

- Some apps describe little or nothing of their windows to macOS. Pictures without a description aren't listed.
- Chrome and Electron apps tell only a screen reader which boxes are ticked, and only a screen reader can press anything on their pages. When a window needs it, we ask them to treat us like one. That takes two to five seconds the first time. It's put back at the end, unless bloodrive crashes or gets killed.
- Chrome and Electron apps show a box as ticked before their page has agreed to it. Once the page has answered, the box has the focus, so we wait for that. If it had the focus already, nothing tells us.
- Browsers stop describing a page once another window has covered all of it for a few seconds. You'll see `page not ready`.
- In Safari, a list that scrolls inside a page doesn't say that it goes on.
- Of a text with more than 2,000 characters, we read only what's in sight.
- A clock that ticks or a new number of unread messages counts as a change, too. So after that, the same press doesn't ask. And next to a clock that shows seconds, [nothing can be pressed yet](https://github.com/chandeldivyam/bloodrive/issues/26), because the text there is never the same as in the list.
- What can only be clicked has to wait for [the next step](https://github.com/chandeldivyam/bloodrive/issues/11), such as the tabs of a browser, menus that a page draws itself, and a field that should only get the focus.
- The body of a message in Mail is one text box in the list. The links in it have no numbers of their own.
- In the app that bloodrive itself runs in, such as your terminal, it presses no keys.
- A row in an app gets selected and never pressed, because pressing a reminder ticks it off. If it can't be selected, nothing is sent.
- If an app isn't in front, a sheet that opens there can bring another of its windows forward. Then the sheet isn't what we look at.
- We've tried Firefox only briefly, and VS Code not at all.

### Expecting a text

`press #3 expect no "Lunch on Friday?"` also proves that the text has gone, and `expect "text"` that a new one has come. An old message that scrolls into sight looks just like one that has been sent, so its place has to show that it's new. [We're going to measure](https://github.com/chandeldivyam/bloodrive/issues/25) whether this helps a model, and until then it stays as it is. It can be wrong here:

- Some lists name only the rows that are still ahead. At the end of such a list, a row that has scrolled out of sight can look as if it had been deleted.
- When a row is used again for an entry that says almost the same, it can look as if the row itself had changed. And a feed that gives each article an address and a title of its own while it scrolls can look like another page.
- A slideshow or a player that doesn't say that it's a list can move on by itself while we wait. Then what it shows now can look like the answer to a command.

It can't tell, and says so, at the end of lists that hold nothing but the rows in sight or use them again, on a page behind a dialog that has just closed, next to something that never stops moving, and if a page closes or goes on to another address.

## Licence

[MIT](LICENSE). What comes from other projects is in [THIRD_PARTY.md](THIRD_PARTY.md).
