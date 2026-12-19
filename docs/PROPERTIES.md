# Properties panel — design

Goal: edit a note's Properties the way Obsidian does, inside Noot. Fill in `tags` and
`relationships` (links to other notes) that the template starts, picking from existing tags
and notes as you type.

## Why Noot needs its own

[Ray Notes](https://github.com/damyo/ray-notes) is an Obsidian *plugin*, so it can show
Obsidian's own Properties editor (⌘;). That editor gets its suggestions from Obsidian's
metadata cache. Noot is a separate app with no access to either, so it rebuilds the parts it
needs:

| Obsidian has | Noot's version | File |
|---|---|---|
| Properties editor | `Frontmatter`: ordered properties, edits that rewrite only what changed | `Sources/Notes/Obsidian/Properties.swift` |
| Property types (`.obsidian/types.json`) | `PropertyTypes`, `PropertyType`, conversion between types | `Sources/Notes/Obsidian/PropertyTypes.swift` |
| Metadata cache | `VaultCatalog`: notes, tags, keys, values per key | `Sources/Notes/Obsidian/VaultCatalog.swift` |

The core is done and tested (`Tests/NootTests/PropertiesTests.swift`). The panel UI below is
still to build.

## Rules the core keeps

- **The YAML in the note is the only source of truth.** The panel reads it and every edit
  writes it back. Nothing is stored elsewhere.
- **Edits are surgical.** Only the properties that changed are rewritten. Comments, nested
  maps and `|` blocks are kept byte for byte and shown read-only (`Value.raw`).
- **Values are written as Obsidian writes them:**
  - lists as `key:` followed by `  - item` lines;
  - links quoted, as in `"[[Note]]"`;
  - a value that is empty or that YAML would misread (`true`, `a: b`, `#x`) is double-quoted.
- **One edit is one undo step.** `Frontmatter.edit(for: source)` returns a single
  `(range, replacement)`. Apply it with `NoteTextView.performEdit(NoteEditPlan(...))`, so ⌘Z
  undoes it like typing would.

## The panel

A card at the top of the editor, like the Ray Notes screenshot. It shows whenever the note has
frontmatter, and ⌘; toggles it. While it shows, the YAML lines in the editor are hidden (not
removed), and the caret can't enter them. "Show source" in the card's menu switches back to the
raw block, which is how it renders today.

Each row has three parts: **icon**, **key** and **value**.

- **Icon:** the property type's symbol (`PropertyType.symbol`), with the type's name
  (`PropertyType.title`) as its tooltip. It shows the type and doesn't change it: types are
  set in Obsidian only (see Decisions).
- **Key:** shown as is. Right-click the row for *Rename* (`Frontmatter.rename`, refused if the
  name is taken) and *Remove* (`Frontmatter.remove`).
- **Value:** depends on the type:

| Type | Editor |
|---|---|
| Text | Single-line field. A `[[link]]` value shows as a link chip; typing `[[` opens note suggestions. |
| List (multitext) | Chips with ✕ and an input after them. Return or a comma adds a chip; ⌫ on an empty input removes the last one. Suggestions are the values other notes give this key (`suggestValues`). Typing `[[` switches to note suggestions (`suggestNotes`), and a picked note is written as `"[[Name]]"`. |
| Tags | Chips without `#`. Suggestions come from `suggestTags`, excluding tags the note already has. |
| Aliases | Like List, without suggestions. |
| Checkbox | Toggle. |
| Number | Field that accepts only numbers. |
| Date / Date & time | Compact `NSDatePicker` plus the text, stored as `YYYY-MM-DD` / `YYYY-MM-DDTHH:mm`. |
| Raw | The YAML source, dimmed and read-only, with a hint to edit it in source. |

- **Link chips** (`PropertyLink`) show `displayName` (the alias, or the last part of the path).
  Click opens the note in Obsidian. When the target isn't in the catalog
  (`catalog.note(for:)` is nil), the chip is drawn dimmed, as Obsidian shows an unresolved link.
- **+ add property:** a key field with suggestions (`suggestKeys`, excluding keys the note
  already has). A known key brings its type (`types.type(of:value:)`); a new key is Text unless its first
  value makes it read as something else. To make a new key a List or Date for good, set its
  type in Obsidian.
  After the key, focus moves to the value.
- **Keys:** Tab / ⇧Tab move between values; ↑ ↓ Return choose a suggestion; Esc closes
  suggestions first, then returns to the editor body.

### Hans's relationships

His template starts `relationships:` (and `tags:`) empty. On ⌘N the panel already shows both
rows:

- `relationships` is List (or whatever `types.json` says). Typing a few letters suggests notes,
  and Return adds `"[[Note]]"`.
- Optional: on a new note, put focus in the first empty property instead of the body.

## Wiring

- **`VaultContext`:**
  - holds `catalog: VaultCatalog` and `types: PropertyTypes`;
  - scans in the background when a vault is connected;
  - rescans when the panel opens if the scan is over a minute old;
  - updates the current note's own entries on save.
- **`NotesCoordinator`:** `frontmatter` is derived from `store.source` (cheap to parse).
  `applyProperties(_ new: Frontmatter)` computes `new.edit(for: source)` and hands it to the
  editor as an edit plan.
- **`NotesView`:** `PropertiesPanel` sits above `NoteEditorView`, and only in vault mode or when
  the note has frontmatter.
- **`NoteMarkdownStyler`:** while the panel is shown, frontmatter lines (`markdown.frontmatter`)
  get the hidden look (0.01 pt clear font) and no block decoration. The renderer restyles when
  the panel toggles.
- **`NoteTextView`:** while the panel is shown, a selection that falls inside the frontmatter
  range is moved to just after it.

## Decisions and open questions

- **Property types are set in Obsidian only (decided).** The panel is for filling in
  values. It reads types from `.obsidian/types.json` (falling back to Obsidian's built-ins and
  a guess from the value), never changes a type, and never writes `types.json`.
- **Note names that are ambiguous** (the same name in two folders): write the shortest path
  that is unique, as Obsidian does. `VaultCatalog.notes` has the paths to work it out.
