# Novrin Markdown

A clean Markdown editor with a live preview, for the Mac. It opens ordinary `.md` and text files where they are, and adds nothing of its own to them.

- **Write and see.** The text on the left with quiet signs, the finished page on the right. They scroll along with each other. Or show only one of both.
- **Stay with the sentence.** Focus on the sentence or paragraph, typewriter mode, line width, fonts, light and dark.
- **All of CommonMark**, and tables, task lists, struck text, footnotes and automatic links as on GitHub. Code has colours in common languages.
- **Help while writing.** Lists go on by themselves, Tab fills a table and lines it up, headings go up and down by key, pictures can be dropped in.
- **A folder beside the text**, with tabs, an outline to jump with, and search in all its files. Links between your files open in the app.
- **Find and replace**, also with patterns.
- **Export** as one HTML file, PDF or Word, copy as formatted text, and print. Four page styles.
- **Quick**, also in a file of 5 MB and beside a folder of 10,000 files.

## Your work is safe

- What you did not touch stays byte for byte the same: line ends, character set, spaces at the ends of lines.
- A file is written only when you press ⌘S, in one step: after a crash there is the old file or the new one, never half of one.
- One second after a change your text is in a safety copy. After a crash it opens again.
- When another program changed the file, the app asks. The text you do not choose is kept.
- A file that cannot be read rightly opens for reading only, and the app says why.
- The file as it was when you opened it is kept: File, Show Earlier Versions. The newest 60 stay.
- Nothing in a file is ever run, and nothing is loaded from the internet. HTML is shown as text, pictures from the web are only named. A web link shows its full address and opens in your browser only after you say yes.

All rules are in [docs/design.md](docs/design.md).

## Keys

| Key | Does |
|---|---|
| ⌘B ⌘I ⇧⌘K | bold, italic, code |
| ⌘K | link |
| ⌥⌘1 to ⌥⌘4, ⌥⌘0 | heading, plain text |
| ⌃⌘+ ⌃⌘− | heading larger, smaller |
| ⇧⌘7 ⇧⌘8 ⇧⌘9 | numbers, bullets, tasks |
| ⌘↩ | ticks a task |
| Tab, ⇧Tab | in a list: deeper, higher; in a table: next cell, cell before |
| ⌥⌘T | new table |
| ⌘1 ⌘2 ⌘3 | only the text, both, only the page |
| ⌘F, ⌘G, ⇧⌘F | find, find next, search the folder |
| ⇧⌘E, ⇧⌘C, ⌘P | export, copy formatted, print |

The rest is in the menu bar.

## Limits

- Formulas and diagrams are shown as code.
- Files up to 50 MB. A file with a single line of more than 200,000 signs opens for reading only, and lines of more than about 50,000 signs are slow to write in, because macOS is slow with them.
- The parser was checked with our own tests and against the one in macOS, not yet with the official test file of CommonMark.
- Word files were tried with macOS, not with Microsoft Word itself.
- It has been tried on one Mac with Apple silicon, not on Intel, other Macs, or real servers.

## Privacy

It never uses the internet and needs no password. Settings, safety copies and earlier versions stay in `~/Library/Application Support/Novrin Markdown`.

## Install

Needs macOS 14 or later and Apple silicon. The app is not signed with a paid Apple account, so macOS blocks it the first time. Try to open it once, then choose **Open Anyway** in System Settings, Privacy & Security.

It does not make itself the standard app for any file. To open your `.md` files with it, choose **Open With** in the Finder.

## Build

- `macos/Sources/MarkdownCore`: the parser, files and exports, without the window.
- `macos/Sources/NovrinMarkdown`: the app. It uses `novrin-kit`, which must be in the folder next to this one.

```bash
cd macos && swift test
```

```bash
macos/package.sh
```

The app and the disk image are then in `macos/dist`. The tests work only with invented texts in temporary folders.

For trying things out, in a debug build only:

| Setting | Does |
|---|---|
| `NOVRIN_DATA=<folder>` | keeps settings, safety copies and earlier versions there |
| `NOVRIN_DEMO=1` | keeps everything in a temporary folder of its own |
| `NOVRIN_SNAPSHOT=<file.png>` | draws the window into a file and quits; `NOVRIN_SCENE` is `start`, `both`, `write`, `page`, `focus`, `find`, `outline`, `search`, `problem`, `web`, `export`, `looks` or `table`, `NOVRIN_SIZE` is `1240x800` or `smallest`, `NOVRIN_LOOK` is `light` or `dark` |
| `NOVRIN_SELFTEST=<empty folder>` | drives the app with invented texts through its keys, menu, page and files, crashes a second one, and ends with code 0 when all was right; `NOVRIN_PARTS=writing,tables` runs only these parts, `NOVRIN_PARTS=speed` measures the typing |
