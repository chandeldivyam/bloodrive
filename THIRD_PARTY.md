# What comes from others

bloodrive is under the [MIT licence](LICENSE). These parts started out in other projects, and were written again in Blood.

## freefall

[github.com/walidboulanouar/freefall](https://github.com/walidboulanouar/freefall), at `fa158a33c32015ba89e0bc81e23e38678ca09824`

| What | From | Here |
|---|---|---|
| How to select a row and nothing else, and when that counts | `selectByAX`, `selectOnly` and `selectInList` in `app/Sources/FreefallClient/AX.swift` | `pick_of` and `is_alone_in` in `src/act.blood`, `bd_select` in `mac/hands.m` |
| Why a browser's own tabs and fields need a real click or real keys | `browserTab`, `browserAddressBar` and `typesAsKeys` in `app/Sources/FreefallClient/Executor.swift` | `plan` in `src/act.blood` |
| What on a page doesn't react to a press | `pressesByClick` and `webMenuPart`, there | `plan` in `src/act.blood` |
| Which combo boxes take text, and when they show suggestions | `selectOnlyCombo`, `editableInPage`, `webListOpen` and `waitWebList`, there | `plan` and `offers_more` in `src/act.blood` |
| Which text boxes only show their text | `readOnlyTextArea`, there | `is_fixed` in `src/see.blood` |
| How a text can come back a little different | `normalizeAXText`, there | `plain_text` in `src/act.blood` |
| An address takes the place of the old one | `typesAsKeys` and `selectWholeText`, there | `type_over` in `src/keyboard.blood` |
| Which key goes to the end of a text | `macDocumentEnds` in `app/Sources/FreefallCore/EventPlan.swift` | `to_end` in `src/keyboard.blood` |
| The body of a message in Mail is a page that can be edited | `MailComposeBody.swift` and `MailBodyFocus.swift` in `app/Sources/FreefallClient` | `is_writable` in `mac/ax.m` |
| What's written in such a page | `WebAreaText.swift`, there | `page_text` in `mac/ax.m` |
| Whether a text has arrived, and how long to wait for it | `textLanded` in `app/Sources/FreefallClient/InputFocus.swift` | `Typing.has_arrived` and `watch` in `src/keyboard.blood` and `src/act.blood` |
| A name that ends in "…" | `normalizedName` in `app/Sources/FreefallClient/LiveSupport.swift` | `without_dots` in `src/choose.blood` |
| Reports of modifier keys that haven't changed | `InputArbiter` in `app/Sources/FreefallCore/Safety.swift` | `on_input` in `mac/hands.m` |

```
MIT License

Copyright (c) 2026 Freefall contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## opensky

[github.com/saadkamal/opensky](https://github.com/saadkamal/opensky), at `10218b181f298fb1124752bade9632bced9e9e14`

| What | From | Here |
|---|---|---|
| Counting what the person presses, so that even the shortest tap is noticed | `strokes` and `clicks` in `app/native.js` | `count_presses` and `count_clicks` in `mac/hands.m` |
| Which characters go out together, so that macOS makes no full stop of two spaces, and how long to wait after them | `macText` and `macRest` in `app/input-guard.js`, with their tests | `split_up` and `rest_after` in `src/typing.blood` |
| Which key has a letter on this keyboard, and what five keyboards type | `findKey` in `app/mac-keys.js`, and `test/mac-keys.test.js` | `Layout.find` in `src/keys.blood`, and `LAYOUTS` in `src/keys_tests.blood` |
| The names of keys | `aliases` in `app/commands.js` | `ALIASES` in `src/keys.blood` |
| How to bring a window to the front, and how long the app needs to notice | `bringForward` in `app/controls/forward-mac.js` | `come_forward` in `src/keyboard.blood` |

```
MIT License

Copyright (c) 2026 Saad Kamal and Opensky contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
