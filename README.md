# md-render.vim

Renders Markdown inside the buffer in Vim 9, using text properties and
conceal. When you enter insert mode the decorations disappear and you edit the
raw source; leaving insert mode renders it again.

The Vim version of [md-render.nvim](https://github.com/sigurdurf/md-render.nvim),
written in Vim9 script. Vim has no treesitter or extmarks, so it has its own
Markdown parser (CommonMark blocks and inlines, GFM tables) and draws with
`prop_add()` virtual text and `matchaddpos()` conceal.

Rendered:

- headings (icon + tinted bar, capped at `max_width`), setext headings
- bullets (by nesting depth) and task-list checkboxes (checked items dimmed)
- block quotes, horizontal rules
- GitHub-style callouts: `> [!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]`, `[!CAUTION]`
- fenced/indented code blocks drawn as a box sized to the code (not the window),
  with padding and a language label at the box's right edge, and the code
  highlighted with its language's syntax (Vim's own syntax files, loaded on
  demand; common fence names like `js`, `py`, `sh`, `ts`, `yml` are mapped)
- inline code, bold/italic/strikethrough delimiters hidden, backslash escapes, HTML entities
- links and images (only the text is shown, with an icon when using a nerd font),
  autolinks, reference links
- pipe tables: columns aligned to the *rendered* width of their contents (after
  `**`, backticks and link URLs are hidden), `:--:` alignment respected, missing
  cells filled in, box-drawing borders all round
- tables too wide for the window (e.g. paragraphs in cells) are redrawn with the
  cell text word-wrapped inside each column, keeping inline highlighting. Moving
  the cursor onto the table shows its source.
- mermaid diagrams: ```` ```mermaid ```` blocks are drawn as text diagrams by
  [mermaid-ascii](https://github.com/AlexanderGrooff/mermaid-ascii). The diagram
  replaces the block and the cursor on it shows the source, like wide tables.
  Rendering runs as a job and is cached; until it's done, or if it fails or is
  wider than the window, the block shows as code with a note on its label.
  `:MdRender preview` (cursor in the block) opens the diagram in a popup that
  scrolls sideways (`h`/`l`, `H`/`L`) and up and down (`j`/`k`).

### Differences from the Neovim version

Vim can't hide whole lines, and it sizes a line by its raw (concealed) width:

- A wide table or diagram is drawn in its own source rows. If a source row is
  longer than the window, a few blank screen lines are left below the drawing.
- With `nowrap`, `showbreak` or `breakindent` set, the drawing is shown as
  virtual lines above the source rows, with one highlight per line.
- As in Neovim, with `wrap` on a line that hides a long URL can still wrap even
  though the rendered text would fit.

## Requirements

- Vim 9.1+ with `+textprop`, `+conceal` and `+popupwin` (`vim --version`)
- `encoding=utf-8`

In Neovim the plugin does nothing (use md-render.nvim there). If `vim` is an
alias for `nvim` in your shell, start Vim as `command vim` or by its path.
- Optional: a [Nerd Font](https://www.nerdfonts.com/) (`let g:have_nerd_font = 1`) for icons
- Optional: [vim-devicons](https://github.com/ryanoasis/vim-devicons) for code block language icons
- Optional: [mermaid-ascii](https://github.com/AlexanderGrooff/mermaid-ascii) for mermaid diagrams
  (`go install github.com/AlexanderGrooff/mermaid-ascii@latest`)

## Install

Vim's built-in packages:

```bash
git clone https://github.com/sigurdurf/md-render.vim ~/.vim/pack/plugins/start/md-render.vim
vim -u NONE -c 'helptags ~/.vim/pack/plugins/start/md-render.vim/doc' -c q
```

[vim-plug](https://github.com/junegunn/vim-plug):

```vim
Plug 'sigurdurf/md-render.vim'
```

It works with the defaults; no setup call needed.

## Options

Set `g:md_render` in your vimrc (before the plugin loads), or call
`md_render#Setup()` at any time. Anything you leave out keeps its default.

```vim
let g:md_render = {
  \ 'filetypes': ['markdown'],
  \ 'enabled': v:true,          " render on attach
  \ 'debounce': 40,             " ms after a text change
  \ 'max_width': 100,           " cap for heading bars / rules (0 = window width)
  \ 'icons': {
  \   'headings': ['◉', '○', '✸', '✿', '◆', '◇'],
  \   'bullets': ['●', '○', '◆', '◇'],
  \   'unchecked': '☐',
  \   'checked': '☑',
  \   'link': '',               " prefix for links (nerd-font icon with g:have_nerd_font)
  \   'image': '',              " prefix for images
  \ },
  \ 'headings': {'background': v:true, 'width': 'block'},
  \ 'code': {'background': v:true, 'label': v:true, 'icon': v:true, 'padding': 1, 'min_width': 30,
  \          'syntax': v:true},   " highlight code with its language's syntax
  \ 'hr': '─',
  \ 'quote': '▎',
  \ 'tables': v:true,
  \ 'table_borders': v:true,    " top/bottom border lines
  \ 'table_wrap': v:true,       " wrap cells of tables wider than the window
  \ 'table_max_width': 160,     " max width of a wrapped table (0 = window)
  \ 'mermaid': {'enabled': v:true, 'command': ['mermaid-ascii', '-y', '2'], 'timeout': 5000},
  \ 'callouts': {'note': {'title': 'Note', 'icon': 'ⓘ', 'hl': 'MdRenderNote'}},
  \ 'links': v:true,
  \ 'dim_checked': v:true,
  \ }

" or, later:
call md_render#Setup({'max_width': 80})
```

Set `'callouts'` to `v:false` to turn callouts off, or a single kind to
`v:false` to drop it. `headings.width` `'full'` makes heading bars span the
whole window.

Languages listed in `g:markdown_fenced_languages` are left to Vim's markdown
syntax, which highlights those itself.

The plugin sets `g:markdown_syntax_conceal = 0` (unless you set it) so Vim's
markdown syntax doesn't conceal emphasis on its own.

## Commands

`:MdRender [toggle|enable|disable|refresh]` acts on the current buffer
(default `toggle`). `:MdRender preview` opens the mermaid diagram under the
cursor in a popup (`q` closes it).

## Highlights

All groups are defined with `default`, so you can override them:
`MdRenderH1`..`MdRenderH6`, `MdRenderH1Bg`..`MdRenderH6Bg`, `MdRenderCode`,
`MdRenderCodeInline`, `MdRenderCodeLabel`, `MdRenderBullet`,
`MdRenderUnchecked`, `MdRenderChecked`, `MdRenderCheckedText`,
`MdRenderQuote`, `MdRenderHr`, `MdRenderTable`, `MdRenderTableHead`,
`MdRenderLink`, `MdRenderBold`, `MdRenderItalic`, `MdRenderStrike`,
`MdRenderMermaid` (diagram lines), `MdRenderMermaidText` (diagram labels),
and per callout `MdRenderNote`/`MdRenderNoteTitle` (also `Tip`, `Important`,
`Warning`, `Caution`).

Heading bars and code backgrounds are blended from your colorscheme with
`termguicolors` (or in the GUI), and use 256-colour greys otherwise.

## Tests

```bash
./tests/run.sh
```

Runs `tests/run.vim` in a headless Vim and checks what is actually drawn on
screen, then `tests/startup.vim`, which starts Vim on each demo file in a
terminal window and fails if it stops at "Press ENTER".

## License

MIT
