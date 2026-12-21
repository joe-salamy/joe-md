# joe-md

A terminal markdown viewer with vim keys, a table of contents, editing in
[micro](https://micro-editor.github.io) on the line you are reading, ripgrep
search, tabs, split panes and a pop-up file menu.

Rendering uses [glamour](https://github.com/charmbracelet/glamour), the
library behind glow, so documents look the same as they do in glow.
Plain-text `.txt` files are shown as written, line for line and wrapped to
the window, not rendered as markdown: their line breaks are kept and
characters like `*` and `#` stay as they are.

## Install

```sh
git clone https://github.com/joe-salamy/joe-md.git ~/Code/joe-md
go -C ~/Code/joe-md install .
```

This needs Go 1.27 or newer and puts `joe-md` in `$GOBIN` (`~/go/bin` by
default), which should be on your `PATH`. To update, `git pull` and run the
same `go install` again; `joe-md -version` shows what you have.

`go install github.com/joe-salamy/joe-md@latest` does not work: joe-md builds
against a patched copy of glamour in `third_party/glamour` through a `replace`
line in `go.mod`, and `go install pkg@version` refuses modules with `replace`.
The patch (`third_party/glamour/ansi/elements.go`, marked `joe-md patch`) shows
a link `[name](url)` as just `name`, clickable in terminals with OSC 8
hyperlinks, instead of `name url`; `[](url)` still shows the URL. It is
glamour v2.0.1 without its tests, examples and gallery; to move to a newer
glamour, copy the new release over it and re-apply the patch.

The repository is private, so cloning needs your GitHub login
(`gh auth setup-git` lets git use the gh CLI's login for github.com).

joe-md also runs two programs, which it expects on your `PATH`:

- [ripgrep](https://github.com/BurntSushi/ripgrep) (`rg`) for search
- [micro](https://micro-editor.github.io) for editing (`e`)

To build from a clone instead: `go build` in the repository puts `joe-md` in
the current directory.

## Usage

```sh
joe-md [flags] [FILE.md]... [DIR]
```

Each file opens in its own tab. Given a directory (at most one), or nothing at
all, joe-md starts with the file menu open there (the current directory by
default); closing the menu with nothing open leaves the empty screen.

| Flag         | Default | Meaning                                              |
|--------------|---------|------------------------------------------------------|
| `-style`     | `auto`  | glamour style name or JSON path; honours `$GLAMOUR_STYLE` |
| `-width`     | `120`   | maximum word-wrap width                              |
| `-no-toc`    | off     | start with the table of contents hidden             |
| `-no-search-bar` | off | start with the search bar hidden (it still appears while typing) |
| `-no-tabs`   | off     | start with the tab bar hidden                        |
| `-hide-ignored` | off  | start with git-ignored files hidden                  |
| `-dim-ignored`  | off  | gray out git-ignored file names in the menu    |
| `-config`    | see below | read this settings file instead (it must exist)    |
| `-dump-config` |       | print a settings file with every setting at its default |
| `-version`   |         | print the version                                    |

Flags override the settings file, which overrides the defaults.

## Settings

joe-md reads `$XDG_CONFIG_HOME/joe-md/config.toml` (`~/.config/joe-md/config.toml`
by default) if it exists. Start from the full template, where every setting is
commented out at its default:

```sh
mkdir -p ~/.config/joe-md
joe-md -dump-config > ~/.config/joe-md/config.toml
```

```toml
style = "tokyo-night"   # glamour style, as -style
width = 100             # maximum word-wrap width, as -width

[startup]               # what's shown at start-up
toc = true
search_bar = false
tabs = true

[search]
scope = "dir"           # where ? starts: file, open, dir or repo
literal = true          # one phrase of plain text; false: one regex (ctrl+r toggles)
case = "smart"          # ignore (rg -i), smart (rg -S) or sensitive
exclude = []            # skip these gitignore-style globs in dir/repo/open searches

[menu]
hide_ignored = false    # hide files ignored by git (alt+. toggles)
dim_ignored = false     # gray out files ignored by git in the menu (i toggles)

[theme]                 # ANSI 0-255, "#rgb" or "#rrggbb"; see -dump-config for all
accent = "#7aa2f7"
match = "186"

[keys.normal]           # replace an action's keys; [] unbinds it
scroll_down = ["j", "down", "ctrl+e"]
open_menu = ["o", "ctrl+o"]

[keys.window]           # the key after ctrl+w (normal.window)
split_vertical = ["v", "|"]
```

The UI colours (sidebar, tabs, status line, search bar, menu, match
highlights) follow `style`: dracula, tokyo-night and pink come with matching
colours, and the other styles use defaults that suit the terminal's background.
Colours set under `[theme]` win over both.

Unknown settings, bad values, unknown key names and key conflicts stop joe-md
with a message (naming the line for unknown settings and wrong types), so typos
don't go unnoticed. Flags are checked the same way.

Every key belongs to a named action in a context: `normal` (the document,
and keys that work everywhere), `toc` and `results` (when focused; other keys
fall through to `normal`), `toc_filter` (the sidebar's heading filter),
`window` (after `ctrl+w`), `search` (the search bar), `menu`, `filter` (the
menu's name filter), `new_file` (the menu's new file name), `help` and
`help_search`. [KEYS.md](KEYS.md)
lists each action's name and keys. Keys are spelled as joe-md sees them
(`j`, `G`, `ctrl+d`, `alt+t`, `shift+tab`, `enter`, `space`, `f1`); a
sequence is keys separated by spaces (`"g g"`, `"] q"`). Giving a key to one
action takes it from any other action in the same context. A key can't be
both an action and the start of a sequence (`g` alone while `g g` exists),
and digits are always counts.

## Keys

Counts work like vim: `5j`, `3]]`, `42G`. [KEYS.md](KEYS.md) has every key on
one page, and `f1` (or `g?`) shows them inside joe-md, as currently bound:
`j` `k` scroll, `/` searches the keys (`tab` cycles the scope: all, actions,
keys; `enter` keeps the filter), `esc` clears the search, then closes; `q` closes.

### Document

| Key                          | Action                              |
|------------------------------|-------------------------------------|
| `j` `k` `↓` `↑`              | scroll one line                     |
| `d` `u` `ctrl+d` `ctrl+u`    | half page down / up                 |
| `ctrl+f` `ctrl+b` `space` `b` | page down / up                     |
| `gg` `G`                     | top / bottom                        |
| `{n}G` `{n}gg`               | go to source line *n*               |
| `]]` `[[` (or `}` `{`)       | next / previous heading             |
| `e`                          | edit in micro at the top line       |
| `r`                          | reload the file from disk           |
| `/`                          | search this file                    |
| `g b`                        | search the open files               |
| `g c`                        | search the table of contents (shows the sidebar and filters it) |
| `?`                          | search across files (last used scope, repo at first) |
| `n` `N`                      | next / previous match               |
| `]q` `[q`                    | open next / previous search result  |
| `gr`                         | open / close the results list       |
| `esc`                        | kill the search: no more highlights or results |
| `alt+s`                      | show / hide the search bar          |
| `tab` `shift+tab`            | cycle focus: sidebar, each pane, results |
| `ctrl+g`                     | show the file's full path           |
| `yn` `yp` `yf`               | copy the file's name / full path / contents to the clipboard |
| `o`                          | open the file menu                  |
| `q`                          | kill the search if there is one; else close the pane, else the tab; on the empty screen, quit (`Q` and `ctrl+c` always quit) |
| `Q` `ctrl+c`                 | quit                                |

### Tabs

| Key                          | Action                              |
|------------------------------|-------------------------------------|
| `gt` `gT`                    | next / previous tab (wraps)         |
| `{n}gt` `alt+1`…`alt+9`      | go to tab *n*                       |
| `{n}gT`                      | *n* tabs back                       |
| `<<` `>>`                     | move the tab left / right (`{n}>>` moves *n* places; stops at the ends) |
| `x`                          | close the tab and all its panes     |
| `X` `{n}X`                   | reopen the last closed tab or pane (or the last *n*) where it was |
| `alt+t`                      | show / hide the tab bar             |

Opening a file that is already open (from the menu or a search result)
switches to the tab and pane showing it; only splits open a file twice. New
tabs go right after the current one, and a tab is labelled with its focused
pane's file, plus `+n` for its other panes.
Click a tab to switch to it, middle-click to close it, or scroll the wheel over
the bar to step through them. With the bar hidden, the status line shows
`[n/total]`.

Closing the last tab leaves an empty screen listing the keys to open a file,
reopen the tab, show the keys or quit; `q` there quits.

`X` reopens closed tabs and panes newest first, each where it was: a tab at
its old place in the bar, a pane back beside the pane that took its space, at
its old size. After `ctrl+w o`, one `X` brings all the other panes back. A
reopened pane keeps its scroll position and re-reads its file; one whose file
has been deleted is skipped. The last 20 closes are kept, for this session only.

### Panes

Each tab can be split into panes, like vim's windows. A new split shows the
same file at the same place, so you can read two parts of one file; press `o`
in it to open something else, or use `v` / `s` in the file menu or results
list to open a file straight into a split. With more than one pane, each gets
its own status row, highlighted on the focused one.

| Key                          | Action                              |
|------------------------------|-------------------------------------|
| `ctrl+w v` `ctrl+w s`        | split side by side / stacked        |
| `ctrl+w h` `j` `k` `l`       | focus the pane left / below / above / right |
| `ctrl+w w` `ctrl+w W`        | next / previous pane (then results and sidebar) |
| `ctrl+w o`                   | close every other pane              |
| `ctrl+w =`                   | make all panes the same size        |
| `{n}ctrl+w >` `<`            | *n* columns wider / narrower (or `ctrl+w {n} >`) |
| `{n}ctrl+w +` `-`            | *n* rows taller / shorter           |
| `ctrl+w b`                   | scrollbind on / off for the pane    |

`ctrl+w h` from the leftmost pane moves to the sidebar, and `ctrl+w j` from
the bottom pane to the results list. Panes with scrollbind on scroll together
by the same number of source lines, like vim, which helps when comparing two
files; panes showing the same file at the same width move by exactly the same
rendered lines.

Click a pane to focus it; the wheel scrolls the pane under the mouse. Drag a
`│` separator, or the status row between stacked panes, to resize.

### Table of contents

The sidebar shows the focused pane's headings; each pane keeps its own place
in it.

| Key                          | Action                              |
|------------------------------|-------------------------------------|
| `ctrl+t`                     | show / hide the sidebar             |
| `tab`, `ctrl+w h` / `ctrl+w l` | move focus between sidebar and document |
| `j` `k`                      | select heading (the document follows) |
| `gg` `G` `{n}G`              | first / last / *n*-th heading       |
| `/`                          | filter the headings by title        |
| `enter` `esc` `l` `h`        | back to the document                |

`/` in the sidebar, or `g c` from anywhere, filters the headings as you type,
with the file menu's rule: every space-separated word must appear in the
title, ignoring case. The shown headings keep their indentation, and the
cursor and document follow the first match (or stay on the heading they were
on, if it still matches). `↑` `↓` move through the matches, and the search
bar's line-editing keys work. `enter` goes back to the document at the
heading, hiding the sidebar again if `g c` showed it; `esc` clears the filter
and stays in the sidebar; `ctrl+c` clears the filter (again to stop).

### File menu

`o` pops up a file browser at the current file's directory, with the cursor
on that file. It lists one directory at a time, like lf: directories first,
then markdown and `.txt` files, including files ignored by git. Hidden files and other
files are left out until you press `.`, which shows them dimmed. `alt+.`
hides files ignored by git again. Press `i` to gray out the names of files
ignored by git (off by default; `menu.dim_ignored` turns it on). A `•` marks
files that are already open, and the files you picked are highlighted.

| Key                          | Action                              |
|------------------------------|-------------------------------------|
| `j` `k` `d` `u` `ctrl+d` `ctrl+u` | move                                |
| `shift+j` `shift+k` (`J` `K`) | mark to the next / previous entry   |
| `ctrl+j` `ctrl+k`            | move, keeping the marks             |
| `space` `t`                  | mark / unmark the file              |
| `gg` `G`                     | first / last entry                  |
| `l` `enter` `→`              | enter the directory, or open the marked files in new tabs |
| `O`                          | open the file under the cursor in the focused pane |
| `v` `s`                      | open the marked files in a new pane beside / below |
| `h` `-` `backspace` `←`      | parent directory                    |
| `~` `gh`                     | home directory                      |
| `gr`                         | root of the git repository          |
| `.`                          | show / hide hidden and other files |
| `alt+.`                      | show / hide files ignored by git |
| `i`                          | gray / un-gray files ignored by git |
| `/`                          | filter names (`enter` opens the selection, `esc` clears) |
| `n` `a`                      | make a new file here, open it and edit it |
| `r`                          | re-read the directory               |
| `esc` `q` `o`                | close the menu (`esc` clears the marks first) |

Only files can be marked; moving without `shift` or `ctrl` clears the marks.
After a `ctrl` move, `shift` starts a new range from the cursor and keeps the
marks you already have. `enter` opens every marked file (plus the one under
the cursor), each in its own tab. `esc` clears the marks before it closes the
menu.

The filter matches as you type. That is safe here, unlike searching file
contents, because it only compares the names in one directory. Space-separated
words must all appear in the name, ignoring case. While filtering, `↑` `↓`
move the selection and the search bar's line-editing keys work.

`n` (or `a`) makes a new file in the menu's directory. Type its name in the
footer; the right side says what `enter` will do as you type (`create
notes.md`, `exists: open notes.md`, or what is wrong with the name). `.md` is
added unless the name already ends in a markdown extension or `.txt`, and a
name like `ideas/today` makes the missing `ideas/` directory too. `enter`
creates the file with a title made from its name (`meeting-notes` starts as
`# Meeting notes`), opens it in a new tab and starts micro below the title;
a name that is already a file just opens it. `esc` gives up. While filtering,
`ctrl+n` starts the name from the filter, so a name that matched nothing is
one key away from existing.

Click an entry to open it, click outside the menu to close it, and scroll
with the wheel. `shift`-click marks to the entry, `ctrl`-click marks just
it.

The mouse wheel scrolls whichever side it is over, and clicking a heading
jumps to it. Hold `shift` while dragging to select text in most terminals.

## Search

Searching uses [ripgrep](https://github.com/BurntSushi/ripgrep). A query is
plain text (literal mode) by default; `ctrl+r` in the search bar switches to
a regex and back, shown by the `literal` / `regex` chip, and the choice
sticks for later searches (`search.literal = false` in the settings file
starts in regex mode). Case is ignored unless the settings file says
otherwise. It runs only
when you press `enter`, never while you type, and in the background, so big
files and repos never make typing lag. Placing the matches in the rendered
text happens in the background too (a resize re-indexes the pane before its
next frame).

| Key in the search bar        | Action                              |
|------------------------------|-------------------------------------|
| `enter`                      | search (empty repeats the last search) |
| `tab` `shift+tab`            | cycle scope: file → open → dir → repo |
| `ctrl+r`                     | regex / literal text                |
| `ctrl+c`                     | clear the input (again to cancel)   |
| `esc`                        | cancel and kill the search          |
| `ctrl+w` `ctrl+u` `ctrl+k`   | delete word / to start / to end     |
| `ctrl+a` `ctrl+e`            | start / end of line                 |
| `ctrl+h` `ctrl+d`            | delete backwards / forwards         |
| `alt+b` `alt+f`              | word left / right                   |
| `↑` `↓`                      | previous / next search in history   |

Scopes: **file** is the open file; **open** is every open file, in tab order
(`g b` starts one directly); **dir** is its directory, recursively;
**repo** is the enclosing git repository (the nearest `.git`), or the directory
outside one. Directory scopes search markdown and `.txt` files only (extensions
in any case, e.g. `README.MD`), including files ignored by git; `search.exclude`
in the settings file skips paths (gitignore globs matched without regard to
case, e.g. `node_modules`) in dir/repo/open searches. Hidden files stay
skipped.

A **file** search works like vim's `/`: it jumps to the first match below the
view and `n` / `N` step through the rest. An **open**, **dir** or **repo** search opens a
results list (`j` `k` to move, `enter` to open in a tab, `O` to open in the
focused pane, `v` / `s` to open in a split, `q` or `esc` to close, killing the
search either way). `]q` / `[q` step through results in the focused pane, like
vim's quickfix, instead of opening a tab each. The opened file's matches are
highlighted and `n` / `N` step through them. A file search belongs to the pane
it was typed in.

In literal mode (the default) the whole query is one phrase of plain text
(trimmed at the ends): `people v.` matches only those words side by side,
with a real period. Any run of spaces between the words matches, and so does
inline markup around the spaces: `one fixed string` finds
`one **fixed** string`, ``one `fixed` string`` and `one [fixed](a.md) string`.
Straight and curly quotes match each other (`don't` finds `don’t`), and so do
`-`, `–` and `—`. In regex mode the whole query is one regex, spaces
included: `alpha needle` matches those words side by side, `alpha|needle`
either, and `alpha.*needle` both in that order. ripgrep searches one line at
a time, so a phrase broken across two source lines is not found.

Matches are found in the markdown source but you read the rendered text, so
joe-md runs the query again (as a Go regexp, with the same case rule) over the
rendered lines of each block ripgrep matched, and highlights what it finds
there, with the current match in a stronger colour. The block's lines are
searched as one text, so a phrase that wraps onto the next line is highlighted
on both. So `\bup\b` leaves the
"up" in "setup" alone, and a case-sensitive search leaves other cases alone.
Highlights cover the whole block, so a paragraph whose source line 3 matches
also highlights the query on line 1. When the query matches nothing in the
rendering (it is anchored with `^`, say), the text ripgrep matched is looked
up instead, ignoring case. When that text is not visible either (an HTML
attribute, say, or a phrase around a link, which glamour renders as its
text and then its URL), the line gets a mark in the left margin instead.
After `r` or an edit in micro the search re-runs so the highlights follow the
new text.

## How line tracking works

Each top-level markdown block (paragraph, list, code block, table, …) is
rendered on its own, and joe-md records which source lines produced which
rendered lines. That map drives the table of contents, `{n}G`, keeping your
place across resizes and reloads, and the micro round trip.

## Editing in micro

`e` suspends joe-md and runs `micro +LINE FILE`, where LINE is the source line
at the top of the view (the `Ln` in the status bar). When micro exits, joe-md
reloads the file and puts micro's final cursor line back at the top of the
view. If the cursor never moved, the view is left exactly as it was.

The cursor line comes back through a small plugin, `joemd`, which joe-md
installs into micro's config directory (`$MICRO_CONFIG_HOME`, else
`$XDG_CONFIG_HOME/micro`, else `~/.config/micro`) under `plug/joemd/`. It does
nothing unless micro was started by joe-md.

## Tern plugin

`tern-plugin/` is joe-md as a [Tern](https://github.com/stencil-hq/tern)
plugin. It draws files with Tern's own Markdown view (proportional type,
Mermaid, math, images) instead of glamour, and reads them with joe-md's keys.
Link it once; Tern watches the folder, so a `git pull` reloads it:

```sh
tern plugin link ~/Code/joe-md/tern-plugin
```

Markdown files opened from Tern's Files pane, the palette, a link or the
system then open in a joe-md block; the palette command "Toggle joe-md for
markdown opens" switches that off, and "Open With › joe-md" in a file's menu
still works. `tern open` keeps Tern's editor. `f1` lists the keys.

What differs from the terminal app:

- Tabs and panes are Tern's. `gt` `gT` `{n}gt` `<<` `>>` `x` `X` and the
  `ctrl+w` keys run Tern's tab and pane actions; `ctrl+w v` / `s` open the
  file in a new joe-md block beside / below. `ctrl+w o`, scrollbind and the
  tab bar toggle are gone.
- `e` opens micro in a split below at the top line, and the split closes
  when micro exits. The block reloads the file whenever it changes on disk
  (checked every 1.5 s), so edits show as you save; micro's cursor line is
  not carried back.
- The table of contents and the results list are sheets over the document;
  the file menu is a pop-up. Marking several files, git-ignore dimming and
  the "open" search scope are not there.
- Which line is at the top of the view (`Ln`, `e`, `]]`, `n`) is exact after
  a jump and estimated after scrolling, since Tern lays out the text.
- There is no settings file: search is literal (`ctrl+r` for regex), case is
  ignored, `?` starts in the repo scope, and keys are not rebindable.

Its pure modules have tests: `luau tern-plugin/tests/run.luau`.

## Roadmap

1. ~~Viewer, table of contents, vim scrolling~~
2. ~~Toggle to micro and back on the same line~~
3. ~~Search bar with ripgrep (file / directory / repo scopes, runs on enter)~~
4. ~~Tabs and the pop-up file menu~~
5. ~~Panes~~
6. ~~Settings file, key rebinding, help overlay, literal search~~
7. Maybe later: micro inside a pane (needs a PTY and a terminal emulator)
