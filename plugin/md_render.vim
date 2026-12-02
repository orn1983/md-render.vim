" md-render.vim: render markdown in the buffer, show the source in insert mode.
" Legacy script so Neovim (which can't parse Vim9 script) skips it quietly;
" the plugin itself lives in autoload/ and is Vim9 script.

if exists('g:loaded_md_render') || has('nvim') || v:version < 901 || !has('textprop') || !has('conceal')
  finish
endif
let g:loaded_md_render = 1

" Vim's markdown syntax conceals emphasis delimiters itself; md-render does that
" (and measures the result), so turn the syntax's version off unless the user chose.
if !exists('g:markdown_syntax_conceal')
  let g:markdown_syntax_conceal = 0
endif

command! -nargs=? -complete=customlist,md_render#Complete MdRender call md_render#Command(<q-args>)

augroup MdRender
  autocmd!
augroup END

augroup MdRenderSetup
  autocmd!
  autocmd FileType * if index(get(get(g:, 'md_render', {}), 'filetypes', ['markdown']), expand('<amatch>')) >= 0
        \ | call md_render#Attach(str2nr(expand('<abuf>')))
        \ | endif
augroup END
