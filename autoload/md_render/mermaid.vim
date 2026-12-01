vim9script
# Mermaid diagrams: ```mermaid blocks are piped through an external text renderer
# (mermaid-ascii by default) and the result replaces the block, like a wide table.
# Rendering runs as a job and is cached by diagram text; the buffer is
# re-rendered once the output arrives.

import autoload 'md_render/draw.vim'

var cache: dict<dict<any>> = {}

export def ClearCache()
  cache = {}
enddef

# Where `go install` puts binaries, for when Vim runs without the shell's PATH (GUIs).
def GoBin(name: string): string
  var dirs = []
  if !empty($GOBIN)
    dirs->add($GOBIN)
  endif
  for p in split($GOPATH, ':')
    dirs->add(p .. '/bin')
  endfor
  dirs->add(expand('~/go/bin'))
  for d in dirs
    if executable(d .. '/' .. name)
      return d .. '/' .. name
    endif
  endfor
  return ''
enddef

def Command(opts: dict<any>): list<string>
  var cmd = copy(opts.mermaid.command)
  if !empty(cmd) && cmd[0] !~ '/' && !executable(cmd[0])
    var found = GoBin(cmd[0])
    if found != ''
      cmd[0] = found
    endif
  endif
  return cmd
enddef

export def Available(opts: dict<any>): bool
  if !get(opts.mermaid, 'enabled', false)
    return false
  endif
  var cmd = Command(opts)
  return !empty(cmd) && !!executable(cmd[0])
enddef

def ParseOutput(stdout: string): dict<any>
  var out = substitute(stdout, "\e\\[[0-9;]*m", '', 'g')
  out = substitute(out, "\r", '', 'g')
  var lines = split(out, "\n", true)->mapnew((_, l) => substitute(l, '\s\+$', '', ''))
  while !empty(lines) && lines[-1] =~ '^\s*$'
    remove(lines, -1)
  endwhile
  while !empty(lines) && lines[0] =~ '^\s*$'
    remove(lines, 0)
  endwhile
  var width = 0
  for l in lines
    width = max([width, strdisplaywidth(l)])
  endfor
  return {lines: lines, width: width}
enddef

def Finish(entry: dict<any>)
  if !entry.pending || !entry.closed || entry.code < 0
    return
  endif
  entry.pending = false
  if entry.timer > 0
    timer_stop(entry.timer)
  endif
  if entry.code == 0 && entry.out =~ '\S'
    extend(entry, ParseOutput(entry.out))
  else
    entry.err = trim(entry.errtxt) != '' ? trim(entry.errtxt) : 'exit code ' .. entry.code
  endif
  md_render#Refresh()
enddef

# Cached render result for `text`, starting a render if there is none yet.
export def Get(opts: dict<any>, text: string): dict<any>
  var cmd = Command(opts)
  var key = join(cmd, "\x01") .. "\x02" .. text
  if has_key(cache, key)
    return cache[key]
  endif
  var entry: dict<any> = {pending: true, closed: false, code: -1, out: '', errtxt: '', timer: 0}
  cache[key] = entry
  var job = job_start(cmd, {
    in_io: 'pipe',
    out_mode: 'raw',
    err_mode: 'raw',
    out_cb: (_, msg) => {
      entry.out ..= msg
    },
    err_cb: (_, msg) => {
      entry.errtxt ..= msg
    },
    close_cb: (_) => {
      entry.closed = true
      Finish(entry)
    },
    exit_cb: (_, code) => {
      entry.code = code
      Finish(entry)
    },
  })
  if job_status(job) == 'fail'
    entry.pending = false
    entry.err = 'failed to start ' .. get(cmd, 0, '')
    return entry
  endif
  entry.timer = timer_start(get(opts.mermaid, 'timeout', 5000), (_) => {
    if entry.pending
      job_stop(job, 'kill')
      entry.pending = false
      entry.err = 'timed out'
      md_render#Refresh()
    endif
  })
  ch_sendraw(job, text)
  ch_close_in(job)
  return entry
enddef

# Box drawing, block elements and arrows are the diagram's lines; everything else
# (node labels, messages) is text.
def IsLineChar(ch: string): bool
  var cp = char2nr(ch)
  return (cp >= 0x2190 && cp <= 0x21FF) || (cp >= 0x2500 && cp <= 0x25FF)
enddef

def ChunksFor(line: string, indent: string): list<any>
  var chunks: list<any> = indent == '' ? [] : [[indent, '']]
  var cur = ''
  var cur_hl = ''
  for ch in split(line, '\zs')
    var hl = IsLineChar(ch) ? 'MdRenderMermaid' : 'MdRenderMermaidText'
    if hl != cur_hl && cur != ''
      chunks->add([cur, cur_hl])
      cur = ''
    endif
    cur_hl = hl
    cur ..= ch
  endfor
  if cur != ''
    chunks->add([cur, cur_hl])
  endif
  return chunks
enddef

# Try to replace the mermaid block [sr, er] with its rendered diagram.
# Returns [drawn, status]: drawn when the diagram (or the revealed source) took
# the block's place, status a short note for the code label otherwise.
export def Render(sr: number, er: number, text: string, indent_col: number): list<any>
  var ctx = draw.Ctx()
  var entry = Get(ctx.opts, text)
  if entry.pending
    return [false, 'rendering…']
  endif
  if has_key(entry, 'err') || empty(get(entry, 'lines', []))
    return [false, 'error']
  endif
  var indent = repeat(' ', strdisplaywidth(strpart(ctx.lines[sr], 0, indent_col)))
  if len(indent) + entry.width > ctx.win_width
    return [false, 'too wide · :MdRender preview']
  endif
  if ctx.cursor_row >= sr && ctx.cursor_row <= er
    # cursor on the source: show it, like insert mode
    ctx.hidden_ranges->add({sr: sr, er: er, revealed: true})
    return [false, '']
  endif
  var lines = entry.lines->mapnew((_, l) => ChunksFor(l, indent))
  draw.ReplaceRows(sr, er, lines, 'MdRenderMermaid', 'MdRenderMermaid')
  ctx.hidden_ranges->add({sr: sr, er: er})
  return [true, '']
enddef

# The ```mermaid block around the cursor, as text (or '' when there is none).
def BlockAtCursor(): string
  var lines = getline(1, '$')
  var cur = line('.')
  var open_row = 0
  var fence = ''
  for i in range(cur, 1, -1)
    var f = matchstr(lines[i - 1], '^\s*\zs\%(`\{3,}\|\~\{3,}\)\ze\s*mermaid')
    if f != ''
      open_row = i
      fence = f
      break
    endif
    # another fence above the cursor (the cursor's own line may be the closing fence)
    if i < cur && lines[i - 1] =~ '^\s*\%(```\|\~\~\~\)'
      return ''
    endif
  endfor
  if open_row == 0
    return ''
  endif
  var close_pat = '^\s*' .. (fence[0] == '`' ? '`' : '\~') .. '\{' .. len(fence) .. ',}\s*$'
  for i in range(open_row + 1, len(lines))
    if lines[i - 1] =~ close_pat
      if cur > i
        return ''
      endif
      return i - 1 > open_row ? join(lines[open_row : i - 2], "\n") .. "\n" : "\n"
    endif
  endfor
  return ''
enddef

# Open the diagram under the cursor in a popup without wrapping, for diagrams too
# wide to show inline. h/l (or zh/zl) scroll sideways, H/L by half a screen,
# j/k up and down, q or <Esc> closes.
export def Preview(opts: dict<any>)
  var text = BlockAtCursor()
  if text == ''
    echohl WarningMsg | echo 'MdRender: cursor is not in a ```mermaid block' | echohl None
    return
  endif
  if !Available(opts)
    echohl ErrorMsg | echo 'MdRender: mermaid renderer not found: ' .. get(Command(opts), 0, '') | echohl None
    return
  endif
  var entry = Get(opts, text)
  var start = reltime()
  var timeout = get(opts.mermaid, 'timeout', 5000) + 500
  while entry.pending && reltimefloat(reltime(start)) * 1000 < timeout
    sleep 20m
  endwhile
  if entry.pending || has_key(entry, 'err') || empty(get(entry, 'lines', []))
    echohl ErrorMsg | echo 'MdRender: mermaid render failed: ' .. get(entry, 'err', 'timed out') | echohl None
    return
  endif

  var lines: list<string> = entry.lines
  var width = max([min([entry.width, &columns - 6]), 20])
  var height = max([min([len(lines), &lines - 6]), 1])
  var state = {left: 0}

  var View = () => lines->mapnew((_, l) => {
    var shown = strcharpart(l, state.left, width)
    var props = []
    var col = 1
    for ch in split(shown, '\zs')
      if IsLineChar(ch)
        props->add({col: col, length: len(ch), type: 'mdr_preview_line'})
      endif
      col += len(ch)
    endfor
    return {text: shown, props: props}
  })

  if empty(prop_type_get('mdr_preview_line'))
    prop_type_add('mdr_preview_line', {highlight: 'MdRenderMermaid'})
  endif

  var Filter = (id: number, key: string): bool => {
    var maxleft = max([entry.width - width, 0])
    if key == 'q' || key == "\<Esc>"
      popup_close(id)
    elseif key == 'l' || key == "\<Right>"
      state.left = min([state.left + 1, maxleft])
    elseif key == 'h' || key == "\<Left>"
      state.left = max([state.left - 1, 0])
    elseif key == 'L'
      state.left = min([state.left + width / 2, maxleft])
    elseif key == 'H'
      state.left = max([state.left - width / 2, 0])
    elseif key == 'j' || key == "\<Down>"
      var first = popup_getoptions(id).firstline
      popup_setoptions(id, {firstline: min([first + 1, max([len(lines) - height + 1, 1])])})
      return true
    elseif key == 'k' || key == "\<Up>"
      var first = popup_getoptions(id).firstline
      popup_setoptions(id, {firstline: max([first - 1, 1])})
      return true
    elseif key == 'z'
      return true
    else
      return false
    endif
    popup_settext(id, View())
    return true
  }

  popup_create(View(), {
    title: ' mermaid  q close · h/l j/k scroll ',
    border: [],
    borderchars: ['─', '│', '─', '│', '╭', '╮', '╯', '╰'],
    padding: [0, 1, 0, 1],
    minwidth: width,
    maxwidth: width,
    minheight: height,
    maxheight: height,
    firstline: 1,
    wrap: false,
    mapping: false,
    highlight: 'Normal',
    filter: Filter,
  })
enddef
