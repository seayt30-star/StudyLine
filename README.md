# StudyLine: Study Helper

## Download

Open **[Releases → Latest build](../../releases/tag/latest)** and download:
- **StudyHelper-Mac.zip**: the Mac app (this page).
- **StudyHelper-Chrome.zip**: the Chrome extension for Chromebooks, Macs and Windows. See [chrome/README.md](chrome/README.md).

---

## Mac app

A small Mac menu bar app (a graduation-cap icon next to your clock) for studying. It explains
ideas, sorts what you read into topics, and turns them into study guides and flashcards.
It never just hands you answers.

| Shortcut | What it does |
|---|---|
| ⌥⌃1 (Option+Control+1) | **Explain.** Copy a question first (⌘C), then press. It explains the idea or gives a hint, and checks your reasoning. |
| ⌥⌃2 | **Practice quiz** from your notes or one of your topics. |
| ⌥⌃3 | **Sort into a topic.** On a page, press ⌘A then ⌘C, then ⌥⌃3. Study Helper suggests a topic (pick another or type a new one), makes notes and keeps them there. |
| ⌥⌃0 | **Hide/show** the menu bar icon. The shortcuts still work while it's hidden. |

## Topics, study guides and memorizing
Open **My Topics & Study Guides** from the menu. Pick a topic, then:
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
`chrome/` has the Chrome extension and its optional server. `Sources/` has the Mac app code: `App.swift` (menu and shortcuts), `Topics.swift` (topics, study guides,
flashcards), `Account.swift` (email accounts and sync), `AI.swift` (Apple Intelligence or Claude),
`AppleNotes.swift`, `Prompts.swift`, and the windows in `TopicsView.swift` and `StudyViews.swift`.
