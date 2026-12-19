<p align="center">
  <img src="docs/icon.png" width="128" alt="Noot icon">
</p>

<h1 align="center">Noot for Obsidian</h1>

<p align="center">A floating capture window that writes straight into an Obsidian vault.<br>
Double-tap <kbd>⌘</kbd> anywhere, write, and it is a note in your vault — named, templated and filed the way Obsidian would.</p>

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

**Stays out of the way of Properties.** Frontmatter draws as a quiet block, and never becomes
a note's title in the note switcher — the first real line does.

**Links back to Obsidian.** `[[Wiki links]]` read as links and open in Obsidian. ⌥⌘O opens the
note you are on in Obsidian.

**Leaves no litter.** A new note that you leave exactly as the template made it goes to the
Trash when you move on to another one. Turn this off in the menu if you would rather keep them.

**Captures the clipboard.** ⌥⌘C, from anywhere, turns the clipboard into a new note in the
stream without opening the window or touching the note you were on.

## Setup

1. Build and install (below), then open Noot from the menu bar.
2. **Obsidian Vault → Choose Vault…** and pick the vault folder — the one containing `.obsidian`.
3. Open the **Obsidian Vault** menu again: it shows what Noot read from the vault, for example:

   ```
   Vault: Brain
   New notes in: 00 – Stream
   Named: YYYYMMDDHHmm
   Template: 90 – Templates/Stream.md
   Attachments in: 99 – Attachments
   ```

   If any of that is not what you expect, override it from the same menu: *Choose Notes
   Folder…*, *Change Name Format…*, *Choose Template…*, *Choose Attachments Folder…*.
   *Use Obsidian's Settings* drops the overrides again.

### Where Noot reads Obsidian's settings

Noot keeps no copy of your setup; it reads the vault's own settings each time it creates
something, so a change made in Obsidian applies straight away.

| Setting | File | Keys |
|---|---|---|
| Unique note creator: folder, name format, template | `.obsidian/zk-prefixer.json` | `folder`, `format`, `template` |
| Templates: folder, date and time formats | `.obsidian/templates.json` | `folder`, `dateFormat`, `timeFormat` |
| Attachments location, link style | `.obsidian/app.json` | `attachmentFolderPath`, `useMarkdownLinks`, `newLinkFormat` |

Overrides set in Noot are stored in Noot's preferences, never in the vault.

### Good to know

- **Templater's "Trigger on new file creation"**: Noot writes the note already filled in.
  If Templater also has a folder template for the stream folder, check that it does not run
  a second time on notes Noot creates.
- **Vaults in iCloud Drive or Documents**: macOS asks once for access the first time Noot
  touches the folder. A rebuilt app can ask again, because it is ad-hoc signed.
- **Without a vault** Noot works as plain Noot: notes in `~/Noot`, attachments in
  `~/Noot/assets`. *Disconnect Vault* in the menu goes back to that.

## Keys

| Key | Action |
|---|---|
| double-tap ⌘ (configurable) or ⌥⌘N | Show / hide the window, from anywhere |
| ⌥⌘C | Capture the clipboard as a new note, from anywhere |
| ⌘N | New unique note |
| ⌘P | Find a note by title or content |
| ⌥⌘O | Open this note in Obsidian |
| ⌘O | Open the notes folder in Finder |
| ⌘F | Find in note |
| ⌘B ⌘I ⌘E ⇧⌘X | Bold, italic, inline code, strikethrough |
| ⌘K | Link |
| ⌥⌘1 / 2 / 3 / 0 | Heading 1–3 / plain text |
| ⇧⌘8 / ⇧⌘7 / ⇧⌘9 | Bullet / numbered / task list |
| ⇧⌘B | Quote |
| ⌥⌘T | Show / hide the formatting bar |
| esc / ⌘W | Hide the window |

Typing `[] ` at the start of a line makes a task; click a checkbox to tick it. The opening
shortcut, the double-tap modifier, the menu-bar icon and open-at-login are in the menu-bar menu.

## Build

Requires macOS 14 and the Swift toolchain (Xcode or the command-line tools).

```sh
git clone https://github.com/hanswug/noot.git
cd noot
./build-app.sh
open ~/Applications/Noot.app
```

`swift test` runs the tests. The global double-tap needs Accessibility permission
(menu → *Enable ⌘⌘ (Accessibility)…*); ⌥⌘N works without it.

### Code map

The Obsidian side is kept apart from the editor so it can be read, and tested, on its own:

| Where | What |
|---|---|
| `Sources/Notes/Obsidian/ObsidianVault.swift` | Reading `.obsidian`, note and attachment locations, link style, finding embeds |
| `Sources/Notes/Obsidian/ObsidianTemplate.swift` | Templates and Templater subset |
| `Sources/Notes/Obsidian/MomentFormat.swift` | Moment.js date formats |
| `Sources/Notes/Obsidian/NoteEmbed.swift` | Image embeds and frontmatter |
| `Sources/Notes/UI/VaultContext.swift` | The editor's link to the vault: images, paste and drop |
| `Sources/VaultMenu.swift` | The *Obsidian Vault* menu |

### Staying in step with Noot

The original project is the `upstream` remote:

```sh
git remote add upstream https://github.com/connect-kai/noot.git   # once
git fetch upstream
git merge upstream/main
```

## Credits

Built on [Noot](https://github.com/connect-kai/noot) by connect-kai, itself in the spirit of
Raycast Notes. Not affiliated with Obsidian or Raycast.

## License

MIT, as the original — see [LICENSE](LICENSE).
