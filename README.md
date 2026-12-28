<p align="center">
  <img src="docs/icon.png" width="128" alt="Noot icon">
</p>

<h1 align="center">Noot for Obsidian</h1>

<p align="center">Think <strong>Raycast Notes</strong> for your Mac — wired straight into your Obsidian vault.<br>
Double-tap <kbd>⌘</kbd> anywhere, write, and it lands in your vault — named, templated, and filed the way Obsidian would.</p>

<p align="center"><em>Fair warning: this is super opinionated around my own stream workflow, though you can override folders, templates, and shortcuts from the menu — or tweak the Swift source to your liking.</em></p>

---

## Why

Obsidian is where my notes live, and one folder — `00 – Stream` — is my journal, logger and
inbox. On desktop and mobile I add to it the same way every time: *Create new unique note*.

What I missed was the speed of Raycast Notes: a window that is always one keystroke away,
floats over whatever I am doing and gets out of the way again. But Raycast Notes keeps its
notes to itself, and its pictures end up as links somewhere else.

This is a fork of [Noot](https://github.com/connect-kai/noot), an open-source take on the
Raycast Notes window, taught to speak Obsidian. Same summon-and-type feel; the notes land in
the vault, as unique notes, from my template, with attachments in my attachments folder.

## What it does

**Writes unique notes into the vault.** ⌘N makes the same note *Create new unique note* makes
in Obsidian: same folder, same name (`YYYYMMDDHHmm` or whatever format is set), same template.
Two notes in one minute become `202612190745.md` and `202612190745 2.md`, never a clash.

**Or standard notes, named by what you write.** The other kind of note starts as `Untitled` and
takes its file name from its first heading, or its first line without one, when you leave it:
switch notes or hide the window. That happens once, so links to the note keep working; rename it
by hand in ⌘P any time. It starts from Obsidian's *Default template for new notes*. A setting
picks which kind ⌘N makes, and ⇧⌘N always makes the other.

**Goes to any folder.** ⇧⌘P lists every folder in the vault, searchable like the note picker.
⏎ shows a folder and makes new notes there; ⌘⏎ files the note you are on into it.

**Highlights in Obsidian's colours.** ⇧⌘H highlights (`==text==`); the highlighter in the
formatting bar has Obsidian's six colours too, written the way Obsidian 1.16 does (`==🔴text==`).

**Fills the template.** Core Templates variables — `{{title}}`, `{{date}}`, `{{time}}`,
`{{date:FORMAT}}`, `{{time:FORMAT}}` — using the date and time formats set in Obsidian, and the
everyday Templater tags:

| Tag | Becomes |
|---|---|
| `tp.date.now("FORMAT", offset)`, `tp.date.today/tomorrow/yesterday` | the date, in Moment.js format |
| `tp.file.title` | the note's name |
| `tp.file.creation_date("FORMAT")` | when Noot created it |
| `tp.file.folder(true)` | the note's folder |
| `tp.file.cursor()` | where the caret starts (otherwise: the end of the note) |

Whitespace control (`<%-`, `-%>`) works. Anything Noot does not know — including `<%* … %>`
scripts — is left exactly as written, so nothing is silently lost.

**Puts attachments where Obsidian would.** Paste a screenshot and it is saved as
`Pasted image YYYYMMDDHHmmss.png`; paste or drop files from Finder and they are copied in. They
go to the vault's *Default location for new attachments* — the vault root, the note's folder,
a subfolder of it, or one global folder. The link is written in the vault's style: `![[…]]`
or `![](…)`, shortest, relative or absolute path. A file that is already in the vault is
linked where it is, not copied.

**Shows images, not links.** A line that is just `![[photo.png]]`, `![[photo.png|300]]` or
`![](photo.png)` renders as the picture. Put the caret on it to see and edit the source.
Embeds that do not say where the file is are found anywhere in the vault, by name.

**Draws tables.** A Markdown table reads as a table: columns sized to their content and wrapped
to the window, aligned, with bold, code, links and highlights in the cells. Click a cell to edit
it, and that table turns back into Markdown; tab and ⇧tab move between cells, and tab after the
last one adds a row.

**Fills in Properties.** A note's frontmatter shows as a card above the text, one row per
property its template made, edited the way Obsidian's Properties editor does: tag chips, link
chips that open in Obsidian, checkboxes, dates, numbers. As you type it suggests what the vault
already holds — notes after `[[`, tags, and the values other notes give that property. Which
editor and which suggestions a row gets follows from the property's type (set in Obsidian) and
how the vault fills it, never from its name, so a property you add to the template next month
just works. The YAML itself stays in the note, hidden; every change is written back in
Obsidian's style and undoes with ⌘Z like typing. ⌘; jumps between the text and the card.
Noot fills in values only: which properties exist is up to the template, and to Obsidian.

<p align="center">
  <img src="docs/properties.png" width="440" alt="A note with its Properties card: type, tags, relationships, source, a list and a checkbox">
</p>

In the note picker, unique notes go by their first real line, never frontmatter or an image;
every other note goes by its file name.

**Links back to Obsidian.** `[[Wiki links]]` read as links and open in Obsidian. ⌥⌘O opens the
note you are on in Obsidian.

**Leaves no litter.** A new note that you leave exactly as the template made it goes to the
Trash when you move on to another one. Turn this off in the menu if you would rather keep them.

**Captures the clipboard.** ⌥⌘C, from anywhere, turns the clipboard into a new note in the
stream without opening the window or touching the note you were on.

## Setup

1. Install (below), then open Noot from the menu bar.
2. **Obsidian Vault → Choose Vault…** and pick the vault folder — the one containing `.obsidian`.
3. Open the **Obsidian Vault** menu again: it shows what Noot read from the vault, for example:

   ```
   Vault: Brain
   New notes in: 00 – Stream
   Unique notes named: YYYYMMDDHHmm
   Unique note template: 90 – Templates/Stream.md
   Standard note template: none
   Attachments in: 99 – Attachments
   ```

   If any of that is not what you expect, override it from the same menu: *Choose Notes
   Folder…*, *Change Name Format…*, *Choose Unique Note Template…*,
   *Choose Standard Note Template…*, *Choose Attachments Folder…*.
   *Use Obsidian's Settings* drops the overrides again.

The same menu is under the gear in Noot's window, on ⌘, and on a right-click of the top bar, so
the menu-bar icon can stay hidden. Opening Noot.app again also brings the window back.

### Where Noot reads Obsidian's settings

Noot keeps no copy of your setup; it reads the vault's own settings each time it creates
something, so a change made in Obsidian applies straight away.

| Setting | File | Keys |
|---|---|---|
| Unique note creator: folder, name format, template | `.obsidian/zk-prefixer.json` | `folder`, `format`, `template` |
| Templates: folder, date and time formats | `.obsidian/templates.json` | `folder`, `dateFormat`, `timeFormat` |
| New note: folder, default template | `.obsidian/app.json` | `newFileLocation`, `newFileFolderPath`, `newFileTemplate` |
| Attachments location, link style | `.obsidian/app.json` | `attachmentFolderPath`, `useMarkdownLinks`, `newLinkFormat` |
| Property types | `.obsidian/types.json` | `types` (read only — Noot never writes it) |

Overrides set in Noot are stored in Noot's preferences, never in the vault.

### Good to know

- **Templater's "Trigger on new file creation"**: Noot writes the note already filled in.
  If Templater also has a folder template for the stream folder, check that it does not run
  a second time on notes Noot creates.
- **Vaults in iCloud Drive or Documents**: macOS asks once for access the first time Noot
  touches the folder. A rebuilt app can ask again, because it is ad-hoc signed.
- **Notes made elsewhere**, in Obsidian or on your iPhone, appear as soon as they reach this Mac.
  If the open note changes elsewhere, it updates in place.
- **Upstream Noot and this fork** are both `Noot.app` with the same bundle identifier, so they
  share preferences and shortcuts. Keep one of them installed.
- **Without a vault** Noot works as plain Noot: notes in `~/Noot`, attachments in
  `~/Noot/assets`. *Disconnect Vault* in the menu goes back to that.

## Keys

| Key | Action |
|---|---|
| double-tap ⌘ (configurable) or ⌥⌘N | Show / hide the window, from anywhere |
| ⌥⌘C | Capture the clipboard as a new note, from anywhere |
| ⌘N | New note, of the kind set in the menu (unique by default) |
| ⇧⌘N | New note of the other kind |
| ⌘P | Find a note by title or content |
| ⇧⌘P | Change folder, or move this note (⌘⏎) |
| ⌘, | Settings |
| ⌥⌘O | Open this note in Obsidian |
| ⌘O | Open the notes folder in Finder |
| ⌘F | Find in note |
| ⌘; | Move between the text and the Properties card |
| ↑ ↓ ⏎, tab / ⇧tab, esc | In the card: choose a suggestion, next / previous value, back to the text |
| ⌘B ⌘I ⌘E ⇧⌘X | Bold, italic, inline code, strikethrough |
| ⇧⌘H | Highlight |
| ⌘K | Link |
| ⌥⌘1 / 2 / 3 / 0 | Heading 1–3 / plain text |
| ⇧⌘8 / ⇧⌘7 / ⇧⌘9 | Bullet / numbered / task list |
| ⇧⌘B | Quote |
| ⌥⌘T | Show / hide the formatting bar |
| esc / ⌘W | Hide the window |

Typing `[] ` at the start of a line makes a task; click a checkbox to tick it. The opening
shortcut, the double-tap modifier, the text size (12, 14, 16 or 18), the menu-bar icon and open-at-login are in the menu-bar menu.

## Install

Download `Noot-<version>.zip` from the [latest release](https://github.com/hanswug/noot/releases/latest),
unzip it and move `Noot.app` to `/Applications`. Requires macOS 14.

The app is ad-hoc signed, not notarized, so macOS blocks it the first time. Either open
**System Settings → Privacy & Security** and click **Open Anyway** next to Noot, or clear the
download's quarantine flag once:

```sh
xattr -dr com.apple.quarantine /Applications/Noot.app
```

### Updates

With **Auto-Update** on in the menu-bar menu (the default in `/Applications`), Noot checks this
repository's releases once a day and replaces itself with a newer one. It only ever updates from
here — never from upstream Noot or its Homebrew cask, which would remove the Obsidian features.
A build in `~/Applications` (see below) never updates itself.

## Build

Requires macOS 14 and the Swift toolchain (Xcode or the command-line tools).

```sh
git clone https://github.com/hanswug/noot.git
cd noot
./build-app.sh
open ~/Applications/Noot.app
```

The global double-tap needs Accessibility permission
(menu → *Enable ⌘⌘ (Accessibility)…*); ⌥⌘N works without it.

## Plays well with

- **[Stream for Bases](https://github.com/hanswug/obsidian-bases-stream)** — browse and edit your captured notes as a live stream inside Obsidian Bases (Desktop, iPad & iPhone).
- **[Obsidian Headless](https://help.obsidian.md/headless)** — run `ob sync --continuous` in the background so notes captured in Noot sync across your devices even when Obsidian isn't open.

## Credits

Built on [Noot](https://github.com/connect-kai/noot) by connect-kai, itself in the spirit of
Raycast Notes. Not affiliated with Obsidian or Raycast.

## License

MIT, as the original — see [LICENSE](LICENSE).
