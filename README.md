# StudyLine: Study Helper

## Download

**[Download for Mac](https://github.com/seayt30-star/StudyLine/releases/latest/download/StudyHelper-Mac.zip)**
(or open [Releases](../../releases/latest)). Unzip it and drag **Study Helper** into Applications or
onto your desktop.

There's also a download web page in `docs/index.html`. To put it online for free, go to this
repository's **Settings → Pages**, set **Source** to **Deploy from a branch**, and choose **main** and
**/docs**. It will then be at `https://seayt30-star.github.io/StudyLine/`.

(A Chrome extension for Chromebooks is in progress on the `chrome-extension` branch.)

## What it does

A small Mac menu bar app (a graduation-cap icon next to your clock) for studying. It explains
ideas, sorts what you read into topics, and turns them into study guides and flashcards.
It never just hands you answers.

| Shortcut | What it does |
|---|---|
| ⌥⌃1 (Option+Control+1) | **Explain.** Copy a question first (⌘C), then press. It explains the idea or gives a hint, and checks your reasoning. |
| ⌥⌃2 | **Practice quiz** from your notes or one of your topics. |
| ⌥⌃3 | **Save what's on screen.** Works on a Google Doc, a website, a PDF, a Word file or any app. Study Helper reads the window, makes notes, and saves them to the right topic by itself, along with the website's link or the file's name. Scroll and press it again to add more to the same page. |
| ⌥⌃0 | **Hide/show** the menu bar icon. The shortcuts still work while it's hidden. |

## Screen Recording permission
The first time you press ⌥⌃3, macOS asks to let Study Helper record the screen. Turn on
**Study Helper** in System Settings → Privacy & Security → **Screen & System Audio Recording**,
then quit and reopen Study Helper. It only looks at the front window when you press ⌥⌃3. It reads the
text on your Mac and never saves the picture. Reading the screen needs macOS 14 or later. On
macOS 13, copy the text first (⌘A, ⌘C) and ⌥⌃3 uses that instead.

## Topics, study guides and memorizing
Open **My Topics & Study Guides** from the menu. If something landed in the wrong topic, use
**Move to…** on it. Pick a topic, then:
- **Create Study Guide**: big ideas, key terms, **memory tricks** (acronyms, rhymes, mental
  pictures) and quick self-check questions.
- **Practice Flashcards**: see the front and think of the answer. Flip the card, then choose
  **Got it** or **Again**. Cards you miss come back a few cards later, until you know them all.

Topics and study guides are also saved in the **Notes** app, in a folder called **Study Helper**.

## Free to use: no API key needed
On Macs with **Apple Intelligence** (M1 or newer, macOS 26 or later), the AI runs on the Mac itself.
It's free, private and works offline. Turn it on in System Settings → Apple Intelligence & Siri.
Other Macs can add a Claude API key in Settings (it costs a little per use).

## Accounts
People can make an account with their email, so their topics are saved to it and follow them to
other Macs. To turn accounts on, see [accounts/README.md](accounts/README.md). Security details
are in [SECURITY.md](SECURITY.md).

## Get the app
**Easiest:** download **StudyHelper-Mac.zip** from [Releases](../../releases/tag/latest). GitHub
builds it on a Mac every time the code changes. Unzip it and drag **Study Helper** into Applications.

**Or build it yourself on a Mac:**
```bash
xcode-select --install
```
```bash
./build.sh
```
Drag **Study Helper.app** into Applications and open it.

The app isn't signed with a paid Apple developer ID yet, so the first time macOS blocks it.
Go to **System Settings → Privacy & Security** and click **Open Anyway**. The first time you
save notes, choose **Allow** when macOS asks about controlling Notes.

## Code
`Sources/` has the app code: `App.swift` (menu and shortcuts), `Topics.swift` (topics, study guides,
flashcards), `Account.swift` (email accounts and sync), `AI.swift` (Apple Intelligence or Claude),
`AppleNotes.swift`, `Prompts.swift`, and the windows in `TopicsView.swift` and `StudyViews.swift`.
