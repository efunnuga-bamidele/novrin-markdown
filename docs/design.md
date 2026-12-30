# Novrin Markdown for Mac: first version

A clean editor for ordinary `.md` files, with a live preview beside the text, and export. For somebody who wants to write and does not want to think about the program.

`novrin-write` is the word processor and `novrin-notes` the notebook. This app edits files where they lie and adds nothing of its own to them.

## Safety rules

These come before every feature. When a rule and a feature disagree, the feature goes.

1. **What was not touched stays byte for byte the same**: line ends (also mixed ones), character set, marks at the start of the file, spaces at line ends, a missing last line end. The text in the window *is* the text of the file, sign for sign; nothing is ever written anew from the parsed document.
2. **A file that cannot be written back exactly is only read.** On opening, the text is turned back into bytes and compared. When they differ, or when the file is damaged text, the app shows it, says why, and does not let it be changed.
3. **Saving never leaves half a file.** The new contents go into a hidden file next to the old one, are sent to the disk, read back and compared, and are swapped in with one step. Rights, tags and other marks go along.
4. **Only the file that was read is replaced.** The app remembers what it read or wrote last (a SHA-256) and looks once more right at the swap. When something else is there, the swap is taken back and the app asks. "Read Again" takes over the whole file; the text it replaces is kept in `Earlier versions`, also when it had been saved. A file that may only be read is never written over.
5. **Files are written only on ⌘S.** One second after a change the text goes into a safety copy in the app's own folder. After a crash these open again, and each says which file it belongs to.
6. **The file as it was when opened is kept** in `Earlier versions` before the first change goes into it. The newest 60 are kept.
7. **Files come from strangers.** Nothing in a file is ever run, loaded from the web or followed by itself. HTML is shown as text. Limits are below: on size, and also on work.
8. **The app never uses the network.** A web link is opened by the browser, only after a click and a second yes under the full address.

## The text

- **Character sets**: UTF-8 with or without a mark; UTF-16 and UTF-32 with a mark; otherwise Windows Latin, or Latin 1 when the file has bytes that Windows Latin does not know. A file with zero bytes is not a text. A file that is mostly good UTF-8 with broken places is shown for reading only.
- **Line ends** are kept as they are. A new line gets the kind the file uses most.
- When a sign is written that the old character set does not have, the app asks before it saves the file as UTF-8.
- **Lines** end at LF, CR and CRLF, and nowhere else, as the rules of Markdown say. macOS also ends them at signs like U+2028; the app does not, or tables with such signs would be torn apart.
- **Limits**: 50 MB. A file in which one line is longer than 200,000 signs is opened for reading only, because macOS lays out such lines too slowly to write in them.

**Known and left**
- A file with several hard links is parted from its other names when it is saved, as with every program that saves in one step.
- When the Mac loses power in the very moment between the swap and the cleaning up, a hidden file ending in `.novrin-partial` stays beside the text. It is not deleted later, because it may be the only copy of something.

## Markdown

The parser is our own, written from the description of CommonMark 0.31.2 and of GitHub's additions. It works on UTF-16 units, as macOS counts, so that every place in the result is a place in the text.

**Blocks**: paragraphs, both kinds of headings, quotes, lists with all their rules of indentation and tightness, code with fences and by indentation, HTML blocks of all seven kinds, thematic breaks, definitions of links. **Inline**: emphasis with all rules about sides and lengths, code, links and pictures in all four forms, autolinks, HTML, all 2,125 named signs, escapes, hard and soft breaks. **From GitHub**: tables, task lists, struck text, footnotes, automatic web and mail addresses.

**Beyond both**: a block of settings between two `---` at the very top (front matter) is shown as quiet code and left out of exports; its `title` becomes the title of an exported page.

**Not as the rules say, on purpose**
- Containers (quotes, lists, notes) nest up to 100 levels. Deeper signs are text.
- A table has up to 200 columns. A table of more than 5,000 cells is previewed as lines of text.
- Raw HTML is shown, not used. In an exported page it is used only when the user chooses so.
- Notes that nothing refers to are shown at the end too, so that no text disappears without a word.
- Link addresses that could run something (`javascript:`, `data:` and all schemes but `http`, `https`, `mailto`) are shown but lead nowhere.
- Formulas and diagrams are shown as code. They are for later.

The official test file of CommonMark was not used: it is a download. The tests are our own, written from the description, and a second check compares random texts with the parser built into macOS.

### Quick also in a long file

The document is a row of **top blocks**. At the start of a top block the parser knows nothing about what came before, so after an edit it reads again only from the block before the edit until it meets a start it already knew. Typing in a file of 5 MB therefore costs a few blocks, not 5 MB. When the change reaches further than 200,000 signs (a fence opened in the middle, say), the whole text is read again on a thread of its own, and until it is ready the old view stays.

Colours in the editor are put only on what is seen. The preview replaces only the blocks that changed; a long page that has to be made anew is built on a thread of its own, once the typing pauses, and handed over whole.

Measured in the slower debug version, from the key to the finished screen, middle value: 6 ms in a short text; 18 to 22 ms in a file of 5 MB with the preview, 6 to 8 ms without; 6 ms beside a folder of 10,000 files, which is listed in about a second and searched in one to two. **Slow by nature** is one single line of many signs, because macOS lays out a whole line for every key: about 90 ms at 100,000 signs.

### Work has a limit too

Every step of the parser is at most proportional to the length of the text: unmatched brackets, backticks, stars and comments are never searched for twice. Nothing calls itself once for each sign, so a million open brackets cannot fill the stack. Tests measure this with a list of nasty texts.

Patterns in Find (regular expressions) can take for ever by nature. They run on a thread of their own and are stopped after two seconds, with a word about it.

## Window

One window. On the left the folder, the outline or the search; above the text the tabs; in the middle the editor, the preview or both; below, one quiet line with words, reading time, line ends and character set.

- **Editor**: an AppKit text view (TextKit 1, laid out only where it is seen). Signs are pale, headings and strong words are bold, all in one size, so nothing jumps while writing. Focus on the sentence or paragraph, typewriter mode, line width, font and size, light and dark.
- **Preview**: a second text view, made by us from the parsed document; no web view. It scrolls along by blocks.
- **Pictures** in the preview come only from the folder of the file or the open folder. A file in the home folder opens only what lies right beside it, not everything below. Others are named with a button to show them; the choice is kept. From the web nothing is fetched. At most 50 MB and 100 million pixels, drawn at the size that is needed.
- **Links**: `#heading` jumps, a link to a Markdown file opens it in a tab, a web or mail link asks with its full address, anything else is only shown in the Finder after a question.

**Help while writing**: ↩ goes on with a list, a task, a quote; on an empty point it ends it. Tab moves a point deeper; in a table it goes to the next cell and lines the table up. ⌘B, ⌘I, ⌘K, headings up and down. Pictures that are dropped or pasted are copied beside the file or linked, as set. Every one of these is one step of undo.

**Folder**: Markdown and text files, folders first, up to 50,000 files and 32 levels. Links in the file system are not followed, hidden folders are left out. Search looks in names and texts and stops at 1,000 places.

## Styles of the page

A page style has fonts, sizes, colours and distances. The preview, the exported page, the PDF and the Word file all use the same one. Four to choose from: Clean, Book, Report, Compact.

## Exports

Nothing takes files from a server on the main thread, and a server that does not answer holds up only its own text. Pictures of one page may fill 600 MB of memory together; the rest are named only.

- **HTML**: one file, everything inside, pictures from the folder too. No scripts. A rule in the page (Content-Security-Policy) forbids loading anything. Raw HTML is shown as text, web pictures become links; the user can choose to keep both as they are.
- **PDF**: A4 or Letter. Lines, table rows and pictures are not cut; a heading stays with what follows; no single line of a paragraph is left alone at the edge of a page. Links work, and the headings are the outline in the side bar of the reader.
- **Word**: paragraphs, headings, lists, tables, code, quotes, links, pictures and real footnotes, with styles that can be changed in Word. The file is written part by part as in Novrin Write.
- **Formatted text** on the clipboard (RTF and HTML), and printing.

Exports never write over a file without the question of the save panel, and an old file goes to the Trash.

## Parts

`MarkdownCore` (no window, tested) and `NovrinMarkdown` (the app, on NovrinKit and NovrinUI).

| In Core | Does |
|---|---|
| `Letters`, `Keeper`, `SafetyBox`, `Apart` | reading and saving, safety copies, work on threads of its own |
| `Blocks`, `Inlines`, `Scan`, `Entities`, `Paper` | the parser, and the document that follows edits |
| `Writing`, `TableWork` | help while writing: each takes text and selection and gives one change |
| `PageStyle`, `Render`, `CodeColours`, `Pictures`, `Links` | the preview |
| `HTMLWriter`, `Pager`, `WordWriter`, `Zip` | exports |
| `Folder`, `Finder` | files of a folder, finding |

## Later

Formulas and diagrams, moving blocks by drag, a menu for the character set, comparing with an earlier version, own page styles made by the user, a table of contents written into the text. Windows, Linux, Android and the web.
