vim9script
# Drawing primitives shared by the renderers.
#
# Renderers record conceals, inline virtual text, highlights and virtual lines in
# a context; Flush() then applies them as text properties (buffer-local) and
# conceal matches (window-local, re-applied to every window showing the buffer).
#
# Every single-row conceal / insertion / highlight is also recorded per row, so
# later passes (tables) can work out what a range of text looks like once rendered.
# Rows and columns are 0-based; columns are byte offsets.

import autoload 'md_render/highlights.vim'

export const PRIORITY = 120

var prop_types: dict<bool> = {}
# buffer number -> conceal positions for matchaddpos()
var conceal_pos: dict<list<any>> = {}
# The render in progress. Kept here (not passed around) because calls into
# another script with a large argument are slow in Vim9.
var ctx: dict<any> = {}

export def Begin(buf: number, lines: list<string>, opts: dict<any>, width: number, win_width: number, cursor_row: number): any
  var n = len(lines)
  ctx = {
    buf: buf,
    lines: lines,
    opts: opts,
    width: width,
    win_width: win_width,
    cursor_row: cursor_row,
    can_pack: true,
    adjust: range(n)->mapnew((_, _) => []),
    rowhls: range(n)->mapnew((_, _) => []),
    conceals: [],
    inserts: [],
    hls: [],
    vlines: [],
    hidden_ranges: [],
    hidden_rows: {},
    seq: 0,
  }
  return ctx
enddef

export def Ctx(): any
  return ctx
enddef

# A highlight group name for a string or a list of groups to layer.
export def Hl(hl: any): string
  if type(hl) == v:t_list
    return highlights.Combine(hl)
  endif
  return type(hl) == v:t_string ? hl : ''
enddef

export def ChunksWidth(chunks: list<any>): number
  var w = 0
  for c in chunks
    w += strdisplaywidth(c[0])
  endfor
  return w
enddef

# Hide [sc, ec) (possibly spanning rows).
export def Conceal(sr: number, sc: number, er: number, ec: number, keep: bool = false)
  if sr > er || (sr == er && sc >= ec)
    return
  endif
  ctx.conceals->add([sr, sc, er, ec, keep])
  if sr == er
    ctx.adjust[sr]->add([sc, ec, 0, []])
  endif
enddef

# Insert virtual text before `col`. `chunks` is a string or a list of [text, hl] chunks.
export def Inline(row: number, col: number, chunks: any, hl: any = '', priority: number = PRIORITY, keep: bool = false)
  var list: list<any> = type(chunks) == v:t_string ? [[chunks, hl]] : chunks
  list = list->mapnew((_, c) => [c[0], Hl(get(c, 1, ''))])
  var width = ChunksWidth(list)
  if width == 0
    return
  endif
  ctx.seq += 1
  ctx.inserts->add({row: row, col: col, chunks: list, prio: priority, seq: ctx.seq, keep: keep})
  ctx.adjust[row]->add([col, col, width, list])
enddef

# Hide [sc, ec) on `row` and show `chunks` in its place.
export def Replace(row: number, sc: number, ec: number, chunks: any, hl: any = '')
  Conceal(row, sc, row, ec)
  Inline(row, sc, chunks, hl)
enddef

export def Highlight(sr: number, sc: number, er: number, ec: number, hl: any, priority: number = PRIORITY)
  var group = Hl(hl)
  if group == '' || sr > er || (sr == er && sc >= ec)
    return
  endif
  ctx.hls->add([sr, sc, er, ec, group, priority])
  if sr == er
    ctx.rowhls[sr]->add([sc, ec, group])
  endif
enddef

# A virtual line above or below `row` (one highlight per line).
export def VLine(row: number, text: string, hl: any, above: bool = false, keep: bool = false)
  ctx.vlines->add({row: row, text: text, hl: Hl(hl), align: above ? 'above' : 'below', keep: keep})
enddef

# Text right-aligned in the window on `row`.
export def RightText(row: number, text: string, hl: any)
  ctx.vlines->add({row: row, text: text, hl: Hl(hl), align: 'right', keep: false})
enddef

# Display width of [a, b) on `row` once conceals and inline insertions are applied.
export def VisibleWidth(row: number, a: number, b: number): number
  if b <= a
    return 0
  endif
  var line = ctx.lines[row]
  var hidden = repeat([false], b - a)
  var extra = 0
  for adj in ctx.adjust[row]
    var [s, e, w] = adj[0 : 2]
    var lo = max([s, a])
    var hi = min([e, b]) - 1
    if s != e && lo <= hi
      for i in range(lo, hi)
        hidden[i - a] = true
      endfor
    endif
    if s >= a && s < b
      extra += w
    endif
  endfor
  var parts = ''
  for i in range(a, b - 1)
    if !hidden[i - a]
      parts ..= strpart(line, i, 1)
    endif
  endfor
  return strdisplaywidth(parts) + extra
enddef

# Width Vim uses when wrapping `row`: concealed text still counts, inline text is added.
export def WrapWidth(row: number): number
  var w = strdisplaywidth(ctx.lines[row])
  for adj in ctx.adjust[row]
    if adj[0] == adj[1]
      w += adj[2]
    endif
  endfor
  return w
enddef

# Draw `lines` (lists of [text, hl] chunks) in place of rows [sr, er].
#
# Vim cannot hide whole lines, so the source rows are concealed and the drawing
# is inserted into them as inline virtual text. With 'wrap' on, several drawing
# lines can share one source row: each is padded to the window width, so they
# wrap onto successive screen lines. Vim sizes a line by its raw (concealed)
# width, so long source rows leave blank screen lines behind; the drawing is
# packed into the rows before the first long one to keep it in one piece.
#
# Without 'wrap' (or with 'showbreak' / 'breakindent', which shift wrapped
# screen lines) the drawing is hung off a neighbouring row as virtual lines
# instead, one highlight per line: `line_hl` for lines of box drawing only,
# `text_hl` for lines with text.
export def ReplaceRows(sr: number, er: number, lines: list<any>, line_hl: string, text_hl: string)
  for r in range(sr, er)
    ctx.hidden_rows[string(r)] = true
    Conceal(r, 0, r, len(ctx.lines[r]), true)
  endfor
  var n = len(lines)

  if !ctx.can_pack
    var above = sr == 0 && er + 1 < len(ctx.lines)
    var anchor = sr > 0 ? sr - 1 : above ? er + 1 : sr
    for chunks in lines
      var text = join(chunks->mapnew((_, c) => c[0]), '')
      VLine(anchor, text, text =~ '[[:alnum:]]' ? text_hl : line_hl, above || anchor == sr, true)
    endfor
    return
  endif

  var w = ctx.win_width
  var t = 0
  var r = sr
  while t < n && r <= er
    var raw = strdisplaywidth(ctx.lines[r])
    if r == er || raw + ChunksWidth(lines[t]) > w
      var chunks = []
      for k in range(t, n - 1)
        chunks += lines[k]
        var pad = w - ChunksWidth(lines[k])
        if k < n - 1 && pad > 0
          chunks->add([repeat(' ', pad), ''])
        endif
      endfor
      Inline(r, 0, chunks, '', PRIORITY, true)
      return
    endif
    Inline(r, 0, lines[t], '', PRIORITY, true)
    t += 1
    r += 1
  endwhile
enddef

def HlType(group: string, priority: number): string
  var name = $'mdr_h_{group}_{priority}'
  if !has_key(prop_types, name)
    if empty(prop_type_get(name))
      prop_type_add(name, {highlight: group, priority: priority, combine: true})
    endif
    prop_types[name] = true
  endif
  return name
enddef

def VtType(group: string): string
  var name = 'mdr_v_' .. group
  if !has_key(prop_types, name)
    if empty(prop_type_get(name))
      prop_type_add(name, group == '' ? {} : {highlight: group})
    endif
    prop_types[name] = true
  endif
  return name
enddef

export def Clear(buf: number)
  if !bufexists(buf)
    return
  endif
  conceal_pos[string(buf)] = []
  for w in win_findbuf(buf)
    ClearWin(w)
  endfor
  if bufloaded(buf) && !empty(prop_types)
    prop_remove({types: keys(prop_types), bufnr: buf, all: true})
  endif
enddef

export def Forget(buf: number)
  if has_key(conceal_pos, string(buf))
    remove(conceal_pos, string(buf))
  endif
enddef

export def Flush()
  var buf = ctx.buf
  var lines = ctx.lines
  var hidden = ctx.hidden_rows
  var nlines = len(lines)

  # highlights, batched per property type
  var by_type: dict<list<any>> = {}
  for [sr, sc, er, ec, group, priority] in ctx.hls
    if has_key(hidden, string(sr)) || er >= nlines
      continue
    endif
    var end = min([ec, len(lines[er])])
    if sr == er && sc >= end
      continue
    endif
    var t = HlType(group, priority)
    if !has_key(by_type, t)
      by_type[t] = []
    endif
    by_type[t]->add([sr + 1, sc + 1, er + 1, end + 1])
  endfor
  for [t, pos] in items(by_type)
    prop_add_list({type: t, bufnr: buf}, pos)
  endfor

  # inline virtual text, ordered by position then priority then insertion order
  var inserts = sort(copy(ctx.inserts), (a, b) => a.row != b.row ? a.row - b.row
    : a.col != b.col ? a.col - b.col
    : a.prio != b.prio ? a.prio - b.prio
    : a.seq - b.seq)
  for ins in inserts
    if (!ins.keep && has_key(hidden, string(ins.row))) || ins.row >= nlines
      continue
    endif
    var col = min([ins.col, len(lines[ins.row])]) + 1
    for [text, group] in ins.chunks
      if text != ''
        prop_add(ins.row + 1, col, {type: VtType(group), text: text, bufnr: buf})
      endif
    endfor
  endfor

  for v in ctx.vlines
    if (!v.keep && has_key(hidden, string(v.row))) || v.row >= nlines
      continue
    endif
    prop_add(v.row + 1, 0, {type: VtType(v.hl), text: v.text, text_align: v.align, bufnr: buf})
  endfor

  var pos = []
  for [sr, sc, er, ec, keep] in ctx.conceals
    if !keep && has_key(hidden, string(sr))
      continue
    endif
    for r in range(sr, min([er, nlines - 1]))
      var s = r == sr ? sc : 0
      var e = r == er ? min([ec, len(lines[r])]) : len(lines[r])
      if e > s
        pos->add([r + 1, s + 1, e - s])
      endif
    endfor
  endfor
  conceal_pos[string(buf)] = pos
  for w in win_findbuf(buf)
    ApplyWin(w)
  endfor
enddef

export def ClearWin(winid: number)
  var m = getwinvar(winid, 'md_render_matches', {})
  for id in get(m, 'ids', [])
    try
      matchdelete(id, winid)
    catch
    endtry
  endfor
  if !empty(m)
    setwinvar(winid, 'md_render_matches', {})
  endif
enddef

# (Re)apply the buffer's conceal matches to window `winid`.
export def ApplyWin(winid: number)
  ClearWin(winid)
  var buf = winbufnr(winid)
  var pos = get(conceal_pos, string(buf), [])
  if empty(pos)
    return
  endif
  var ids = []
  var i = 0
  while i < len(pos)
    ids->add(matchaddpos('Conceal', pos[i : i + 999], 10, -1, {window: winid, conceal: ''}))
    i += 1000
  endwhile
  setwinvar(winid, 'md_render_matches', {buf: buf, ids: ids})
enddef

# The current window shows a different buffer than its matches belong to (or has none).
export def CheckWin()
  var winid = win_getid()
  var m = getwinvar(winid, 'md_render_matches', {})
  var buf = bufnr()
  if get(m, 'buf', -1) != buf
    if !empty(m) || !empty(get(conceal_pos, string(buf), []))
      ApplyWin(winid)
    endif
  endif
enddef
