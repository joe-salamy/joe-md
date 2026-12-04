# joe-md keys

<!-- Generated from the action table in internal/ui/actions.go; don't edit by hand.
     Regenerate with: UPDATE_KEYS_MD=1 go test ./internal/ui -run TestKeysMD -->

Counts work like vim (`5j`, `3]]`, `42G`, `3 ctrl+w >`). Inside joe-md, `f1` or
`g?` shows this list. Every key can be changed in the settings file
(`joe-md -dump-config` prints one to start from): the Name column is the
action's name there, under `[keys.<context>]`. The [README](README.md)
explains each feature.

## Scrolling

| Key                                                | Action                         | Name                                     |
|----------------------------------------------------|--------------------------------|------------------------------------------|
| `j/k` `down/up`                                    | one line down / up             | `normal.scroll_down` / `scroll_up`       |
| `ctrl+d/u` `d/u`                                   | half a page down / up          | `normal.half_page_down` / `half_page_up` |
| `ctrl+f/b` `pgdown/pgup` `space/shift+space` `f/b` | a page down / up               | `normal.page_down` / `page_up`           |
| `gg/G` `home/end`                                  | top / bottom, or source line n | `normal.top` / `bottom`                  |
| `]]/[[` `}/{`                                      | next / previous heading        | `normal.next_heading` / `prev_heading`   |

`{n}gg` and `{n}G` go to source line *n*.

## File

| Key        | Action                                      | Name                                               |
|------------|---------------------------------------------|----------------------------------------------------|
| `e`        | edit in micro at the top line               | `normal.edit`                                      |
| `r`        | reload from disk                            | `normal.reload`                                    |
| `ctrl+g`   | show the file's full path                   | `normal.show_path`                                 |
| `yn/yp/yf` | copy the file's name / full path / contents | `normal.copy_name` / `copy_path` / `copy_contents` |
| `o`        | open the file menu                          | `normal.open_menu`                                 |

## Search

| Key     | Action                                                       | Name                                 |
|---------|--------------------------------------------------------------|--------------------------------------|
| `/`     | search this file                                             | `normal.search_file`                 |
| `gb`    | search the open files                                        | `normal.search_open`                 |
| `gc`    | search the table of contents: show the sidebar and filter it | `normal.search_toc`                  |
| `?`     | search the directory or repo                                 | `normal.search_files`                |
| `n/N`   | next / previous match                                        | `normal.next_match` / `prev_match`   |
| `gr`    | open / close the results list                                | `normal.toggle_results`              |
| `]q/[q` | next / previous result, in the focused pane                  | `normal.next_result` / `prev_result` |
| `esc`   | kill the search: no more highlights or results               | `normal.clear_search`                |
| `alt+s` | show / hide the search bar                                   | `normal.toggle_search_bar`           |

## Search bar

| Key             | Action                                          | Name                                   |
|-----------------|-------------------------------------------------|----------------------------------------|
| `enter`         | search (empty repeats the last search)          | `search.submit`                        |
| `esc`           | cancel and kill the search                      | `search.cancel`                        |
| `ctrl+c`        | clear the input (again to cancel)               | `search.clear`                         |
| `tab/shift+tab` | next / previous scope: file → open → dir → repo | `search.scope_next` / `scope_prev`     |
| `ctrl+r`        | regex / literal text                            | `search.toggle_literal`                |
| `up/down`       | previous / next search in history               | `search.history_prev` / `history_next` |
| `ctrl+w`        | delete the word before the cursor               | (fixed)                                |
| `ctrl+u/k`      | delete to the start / end                       | (fixed)                                |
| `ctrl+a/e`      | go to the start / end                           | (fixed)                                |
| `ctrl+h/d`      | delete backwards / forwards                     | (fixed)                                |
| `alt+b/f`       | a word left / right                             | (fixed)                                |

## Results list

| Key               | Action                                 | Name                                  |
|-------------------|----------------------------------------|---------------------------------------|
| `j/k` `down/up`   | next / previous result                 | `results.down` / `up`                 |
| `ctrl+d/u` `d/u`  | half a page down / up                  | `results.half_down` / `half_up`       |
| `gg/G` `home/end` | first / last result, or result n       | `results.first` / `last`              |
| `enter` `l`       | open in a new tab                      | `results.open`                        |
| `O`               | open in the focused pane               | `results.open_here`                   |
| `v/s`             | open in a new pane beside / below      | `results.open_vsplit` / `open_hsplit` |
| `q` `esc`         | close the list, killing the search too | `results.close`                       |

`{n}gg` and `{n}G` go to result *n*.

## Tabs

| Key       | Action                                                         | Name                                      |
|-----------|----------------------------------------------------------------|-------------------------------------------|
| `gt/gT`   | next / previous tab, or tab n                                  | `normal.next_tab` / `prev_tab`            |
| `alt+1…9` | tab 1 … 9                                                      | `normal.tab_n`                            |
| `<</>>`   | move the tab n places left / right                             | `normal.move_tab_left` / `move_tab_right` |
| `x`       | close the tab                                                  | `normal.close_tab`                        |
| `X`       | reopen the last closed tab or pane where it was, or the last n | `normal.reopen`                           |
| `alt+t`   | show / hide the tab bar                                        | `normal.toggle_tab_bar`                   |

`{n}gt` goes to tab *n*; `3>>` moves the tab three places, stopping at the ends. `tab_n` goes to the tab numbered by the last digit of its key.

## Panes

| Key              | Action                                                                         | Name                                                            |
|------------------|--------------------------------------------------------------------------------|-----------------------------------------------------------------|
| `ctrl+w`         | prefix for the pane keys below                                                 | `normal.window`                                                 |
| `ctrl+w v/s`     | split side by side / stacked                                                   | `window.split_vertical` / `split_horizontal`                    |
| `ctrl+w h/j/k/l` | focus the pane left / below / above / right (past the edge: sidebar / results) | `window.focus_left` / `focus_down` / `focus_up` / `focus_right` |
| `ctrl+w w/W`     | next / previous pane, then results and sidebar                                 | `window.next_pane` / `prev_pane`                                |
| `ctrl+w o`       | close every other pane                                                         | `window.only`                                                   |
| `ctrl+w =`       | make all panes the same size                                                   | `window.equalize`                                               |
| `ctrl+w >/<`     | n columns wider / narrower                                                     | `window.wider` / `narrower`                                     |
| `ctrl+w +/-`     | n rows taller / shorter                                                        | `window.taller` / `shorter`                                     |
| `ctrl+w b`       | scrollbind on / off for the pane                                               | `window.scrollbind`                                             |

These follow the window prefix. A count before the prefix or after it resizes by that much: `5 ctrl+w >` or `ctrl+w 5 >`.

## Focus and layout

| Key             | Action                                           | Name                               |
|-----------------|--------------------------------------------------|------------------------------------|
| `tab/shift+tab` | cycle focus: sidebar, panes, results / backwards | `normal.focus_next` / `focus_prev` |
| `ctrl+t`        | show / hide the table of contents                | `normal.toggle_toc`                |

## Table of contents

| Key                   | Action                                         | Name                        |
|-----------------------|------------------------------------------------|-----------------------------|
| `j/k` `down/up`       | next / previous heading (the document follows) | `toc.down` / `up`           |
| `ctrl+d/u` `d/u`      | half a page down / up                          | `toc.half_down` / `half_up` |
| `gg/G` `home/end`     | first / last heading, or heading n             | `toc.first` / `last`        |
| `/`                   | filter the headings by title                   | `toc.filter`                |
| `enter` `l` `esc` `h` | back to the document                           | `toc.back`                  |

`{n}gg` and `{n}G` go to heading *n*.

## TOC filter

| Key       | Action                                                    | Name                     |
|-----------|-----------------------------------------------------------|--------------------------|
| `enter`   | stop filtering and go back to the document at the heading | `toc_filter.accept`      |
| `esc`     | clear the filter and stop, staying in the sidebar         | `toc_filter.cancel`      |
| `ctrl+c`  | clear the filter (again to stop)                          | `toc_filter.clear`       |
| `down/up` | next / previous heading (the document follows)            | `toc_filter.down` / `up` |

Other keys edit the filter, which matches as you type; the search bar's line-editing keys work here too.

## Quitting

| Key          | Action                                                                        | Name              |
|--------------|-------------------------------------------------------------------------------|-------------------|
| `q`          | kill the search if there is one, else close the pane, then the tab, else quit | `normal.quit`     |
| `Q` `ctrl+c` | quit                                                                          | `normal.quit_all` |

## Help

| Key       | Action        | Name          |
|-----------|---------------|---------------|
| `f1` `g?` | show the keys | `normal.help` |

## File menu

| Key                                  | Action                                                    | Name                               |
|--------------------------------------|-----------------------------------------------------------|------------------------------------|
| `j/k` `down/up`                      | next / previous entry                                     | `menu.down` / `up`                 |
| `ctrl+d/u` `d/u` `pgdown/pgup`       | half a page down / up                                     | `menu.half_down` / `half_up`       |
| `gg/G` `home/end`                    | first / last entry                                        | `menu.first` / `last`              |
| `shift+j/k` `shift+down/up` `J/K`    | mark to the next / previous entry                         | `menu.down_extend` / `up_extend`   |
| `ctrl+j/k` `ctrl+n/p` `ctrl+down/up` | next / previous entry, keeping the marks                  | `menu.down_keep` / `up_keep`       |
| `l` `right` `enter`                  | enter the directory, or open the marked files in new tabs | `menu.open`                        |
| `space` `t`                          | mark / unmark the file                                    | `menu.toggle`                      |
| `ctrl+space` `ctrl+t`                | mark / unmark the file, staying put                       | `menu.toggle_here`                 |
| `ctrl+a`                             | mark / unmark every shown file                            | `menu.select_all`                  |
| `O`                                  | open the file in the focused pane                         | `menu.open_here`                   |
| `v/s`                                | open the file in a new pane beside / below                | `menu.open_vsplit` / `open_hsplit` |
| `h` `left` `-` `backspace`           | parent directory                                          | `menu.parent`                      |
| `~` `gh`                             | home directory                                            | `menu.home`                        |
| `gr`                                 | root of the git repository                                | `menu.repo_root`                   |
| `.`                                  | show / hide hidden and other files                        | `menu.toggle_all`                  |
| `alt+.`                              | show / hide files ignored by git                          | `menu.toggle_ignored`              |
| `i`                                  | gray / un-gray files ignored by git                       | `menu.toggle_dim`                  |
| `r`                                  | re-read the directory                                     | `menu.refresh`                     |
| `/`                                  | filter names                                              | `menu.filter`                      |
| `n` `a`                              | make a new file here, open it and edit it                 | `menu.new_file`                    |
| `esc` `q` `o` `ctrl+c`               | close the menu (esc clears the marks first)               | `menu.close`                       |
| `Q`                                  | quit                                                      | `menu.quit`                        |

## Menu filter

| Key       | Action                                | Name                 |
|-----------|---------------------------------------|----------------------|
| `enter`   | stop filtering and open the selection | `filter.accept`      |
| `esc`     | clear the filter and stop             | `filter.cancel`      |
| `ctrl+c`  | clear the filter (again to stop)      | `filter.clear`       |
| `down/up` | next / previous entry                 | `filter.down` / `up` |
| `ctrl+n`  | make a new file named by the filter   | `filter.new_file`    |

Other keys edit the filter, which matches as you type; the search bar's line-editing keys work here too.

## New file

| Key      | Action                                                                          | Name              |
|----------|---------------------------------------------------------------------------------|-------------------|
| `enter`  | create the file, open it in a new tab and edit it (an existing file just opens) | `new_file.accept` |
| `esc`    | stop, making nothing                                                            | `new_file.cancel` |
| `ctrl+c` | clear the name (again to stop)                                                  | `new_file.clear`  |

Other keys edit the name; the search bar's line-editing keys work here too. The name is relative to the menu's directory (or absolute, or `~/…`); missing directories in it are made, and `.md` is added unless it ends in a markdown extension or `.txt`. The footer shows what `enter` will do as you type.

## Help overlay

| Key                                                 | Action                                       | Name                         |
|-----------------------------------------------------|----------------------------------------------|------------------------------|
| `j/k` `down/up`                                     | scroll down / up                             | `help.down` / `up`           |
| `ctrl+d/u` `d/u` `ctrl+f/b` `pgdown/pgup` `space/b` | a page down / up                             | `help.page_down` / `page_up` |
| `gg/G` `home/end`                                   | top / bottom                                 | `help.top` / `bottom`        |
| `/`                                                 | search the keys                              | `help.search`                |
| `esc` `q` `f1` `g?`                                 | close the help (esc clears the search first) | `help.close`                 |

## Help search

| Key             | Action                                    | Name                                    |
|-----------------|-------------------------------------------|-----------------------------------------|
| `enter`         | stop typing, keeping the filter           | `help_search.done`                      |
| `esc`           | clear the search and stop                 | `help_search.cancel`                    |
| `ctrl+c`        | clear the search (again to stop)          | `help_search.clear`                     |
| `tab/shift+tab` | next / previous scope: all, actions, keys | `help_search.scope_next` / `scope_prev` |

Other keys edit the search, which matches as you type; the search bar's line-editing keys work here too. *all* matches either.

## Mouse

Click a tab to switch, middle-click to close it, and scroll over the tab bar
to step through tabs. Click a pane to focus it, drag a border to resize it,
and scroll to move the pane under the pointer. Click a heading in the sidebar
to jump to it. In the file menu, click an entry to open it, shift-click to
mark to it, ctrl-click to mark just it, and click outside to close it; the
same goes for the help.
