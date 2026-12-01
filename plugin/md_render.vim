vim9script
# md-render.vim: render markdown in the buffer, show the source in insert mode.

if exists('g:loaded_md_render') || v:version < 901 || !has('textprop') || !has('conceal')
  finish
endif
g:loaded_md_render = 1

# Vim's markdown syntax conceals emphasis delimiters itself; md-render does that
# (and measures the result), so turn the syntax's version off unless the user chose.
if !exists('g:markdown_syntax_conceal')
  g:markdown_syntax_conceal = 0
endif

command! -nargs=? -complete=customlist,md_render#Complete MdRender md_render#Command(<q-args>)

augroup MdRender
  autocmd!
augroup END

augroup MdRenderSetup
  autocmd!
  autocmd FileType * {
    var fts = get(get(g:, 'md_render', {}), 'filetypes', ['markdown'])
    if index(fts, expand('<amatch>')) >= 0
      md_render#Attach(str2nr(expand('<abuf>')))
    endif
  }
augroup END
