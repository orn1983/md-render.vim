# md-render.vim

Markdown rendered **in the buffer**, with *emphasis*, `inline code`,
~~strikethrough~~ and [links](https://github.com/sigurdurf/md-render.vim).

## Lists and tasks

- Text properties and conceal, no external tools
  - Nested bullets get their own icon
- [x] Render headings, lists and quotes
- [ ] Ship it

> [!TIP]
> Enter insert mode to edit the raw source.

> [!WARNING]
> Long URLs can still make Vim wrap lines early.

### Code

```vim
let g:md_render = {
  \ 'max_width': 100,
  \ 'code': {'min_width': 40},
  \ }
```

| Feature    | Status  | Notes                       |
|------------|:-------:|-----------------------------|
| Headings   | **yes** | icon and tinted bar         |
| Tables     | **yes** | aligned to the visible text |
| Mermaid    | **yes** | via `mermaid-ascii`         |

