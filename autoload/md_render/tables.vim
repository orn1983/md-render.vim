vim9script
# Pipe tables.
#
# Two layouts:
#  * aligned: the table fits the window. Cells are padded in place with inline
#    virtual text, so the source rows stay on screen and the cursor can move
#    through them normally.
#  * wrapped: the table is wider than the window (e.g. cells holding whole
#    paragraphs). The table is drawn with the cell text word-wrapped inside each
#    column, in place of the (concealed) source rows. When the cursor moves onto
#    the table it shows its source instead.

import autoload 'md_render/draw.vim'

const HL = 'MdRenderTable'
const MIN_COL = 6

def Border(widths: list<number>, l: string, m: string, r: string): string
  return l .. join(widths->mapnew((_, w) => repeat('─', w + 2)), m) .. r
enddef

def SplitPad(pad: number, align: string): list<number>
  var lp = align == 'right' ? pad : align == 'center' ? pad / 2 : 0
  return [lp, pad - lp]
enddef

# ---------------------------------------------------------------------------
# Aligned layout

# Width Vim will use to wrap row `r` once the aligned layout is applied.
def AlignedWrapWidth(ctx: any, r: dict<any>, widths: list<number>): number
  var w = draw.WrapWidth(r.row) + len(r.pipes)
  for i in range(len(r.cells))
    w += (widths[i] - r.cells[i].width) + 2
  endfor
  if !r.leading
    w += 1
  endif
  if !r.trailing
    w += 1
  endif
  for i in range(len(r.cells), len(widths) - 1)
    w += widths[i] + 3
  endfor
  return w
enddef

def RenderAligned(ctx: any, t: dict<any>)
  var widths = t.widths
  var aligns = t.aligns
  for r in t.rows
    # pipes become box-drawing bars, drawn after a cell's right padding (priority 205)
    for col in r.pipes
      draw.Conceal(r.row, col, r.row, col + 1)
      draw.Inline(r.row, col, '│', HL, 205)
    endfor
    for i in range(len(r.cells))
      var c = r.cells[i]
      var [lp, rp] = SplitPad(widths[i] - c.width, aligns[i])
      var left = [[' ' .. repeat(' ', lp), '']]
      if i == 0 && !r.leading
        left = [['│', HL]] + left
      endif
      draw.Conceal(r.row, c.s, r.row, c.cs)
      draw.Conceal(r.row, c.ce, r.row, c.e)
      # low priority: padding goes before anything else inserted at the cell start (e.g. link icons)
      draw.Inline(r.row, c.s, left, '', 50)
      draw.Inline(r.row, c.ce, repeat(' ', rp) .. ' ', '', 200)
      if r.header && c.ce > c.cs
        draw.Highlight(r.row, c.cs, r.row, c.ce, 'MdRenderTableHead', 110)
      endif
    endfor
    # close the row and fill in missing cells
    var tail = []
    if !r.trailing
      tail->add(['│', HL])
    endif
    for i in range(len(r.cells), len(widths) - 1)
      tail->add([repeat(' ', widths[i] + 2), ''])
      tail->add(['│', HL])
    endfor
    if !empty(tail)
      draw.Inline(r.row, len(r.line), tail, '', 210)
    endif
  endfor

  # delimiter row: redraw it entirely
  var d = t.delim
  draw.Conceal(d.row, d.sc, d.row, len(d.line))
  draw.Inline(d.row, d.sc, Border(widths, '├', '┼', '┤'), HL)

  if ctx.opts.table_borders
    draw.VLine(t.rows[0].row, t.indent .. Border(widths, '┌', '┬', '┐'), HL, true)
    draw.VLine(t.rows[-1].row, t.indent .. Border(widths, '└', '┴', '┘'), HL, false)
  endif
enddef

# ---------------------------------------------------------------------------
# Wrapped layout

# Share `target` columns between columns: narrow columns keep their natural
# width, the rest split what is left evenly.
def FitWidths(natural: list<number>, target: number): list<number>
  var n = len(natural)
  var widths = repeat([0], n)
  var open = repeat([true], n)
  var count = n
  var remaining = target
  while count > 0
    var cap = remaining / count
    var settled = false
    for i in range(n)
      if open[i] && natural[i] <= cap
        widths[i] = natural[i]
        open[i] = false
        remaining -= natural[i]
        count -= 1
        settled = true
      endif
    endfor
    if !settled
      var extra = remaining - cap * count
      for i in range(n)
        if open[i]
          widths[i] = cap + (extra > 0 ? 1 : 0)
          extra -= 1
        endif
      endfor
      break
    endif
  endwhile
  for i in range(n)
    widths[i] = max([widths[i], min([natural[i], MIN_COL])])
  endfor
  return widths
enddef

# What [a, b) on `row` looks like once rendered: a list of [char, groups, width].
def VisibleItems(ctx: any, row: number, a: number, b: number, base: string): list<any>
  var line = ctx.lines[row]
  var hidden = repeat([false], max([b - a, 0]))
  var inserts: dict<list<any>> = {}
  var replacements: dict<list<any>> = {}
  for [s, e, _, chunks] in ctx.adjust[row]
    if s == e
      if s >= a && s < b && !empty(chunks)
        inserts[string(s)] = get(inserts, string(s), []) + chunks
      endif
    else
      var lo = max([s, a])
      var hi = min([e, b]) - 1
      if lo <= hi
        for i in range(lo, hi)
          hidden[i - a] = true
        endfor
      endif
      if !empty(chunks) && s >= a && s < b
        replacements[string(s)] = chunks
      endif
    endif
  endfor
  var spans = ctx.rowhls[row]
  var bases = base == '' ? [] : [base]

  var out = []
  var PushChunks = (chunks) => {
    for [text, hl] in chunks
      for ch in split(text, '\zs')
        out->add([ch, hl == '' ? bases : bases + [hl], strdisplaywidth(ch)])
      endfor
    endfor
  }

  var i = a
  while i < b
    if has_key(inserts, string(i))
      PushChunks(inserts[string(i)])
    endif
    var ch = strpart(line, i, 1, true)
    if ch == ''
      break
    endif
    if hidden[i - a]
      if has_key(replacements, string(i))
        PushChunks(replacements[string(i)])
      endif
    else
      var groups = copy(bases)
      for [ss, se, hl] in spans
        if i >= ss && i < se
          groups->add(hl)
        endif
      endfor
      out->add([ch, groups, strdisplaywidth(ch)])
    endif
    i += len(ch)
  endwhile
  return out
enddef

# Word-wrap items into lines of at most `width` cells. Returns a list of {items, width}.
def Wrap(src: list<any>, width: number): list<any>
  var words = []
  var cur = {}
  for it in src
    var space = it[0] =~ '^\s$'
    if empty(cur) || cur.space != space
      cur = {space: space, items: [], width: 0}
      words->add(cur)
    endif
    cur.items->add(it)
    cur.width += it[2]
  endfor

  var lines = []
  var line = {items: [], width: 0}
  var pending = {}
  for word in words
    if word.space
      pending = line.width > 0 ? word : {}
    else
      var sw = empty(pending) ? 0 : pending.width
      if line.width > 0 && line.width + sw + word.width > width
        lines->add(line)
        line = {items: [], width: 0}
        pending = {}
        sw = 0
      endif
      if !empty(pending) && sw > 0
        line.items += pending.items
        line.width += pending.width
      endif
      pending = {}
      if word.width <= width - line.width
        line.items += word.items
        line.width += word.width
      else
        # longer than a whole line: break it anywhere
        for it in word.items
          if line.width + it[2] > width && line.width > 0
            lines->add(line)
            line = {items: [], width: 0}
          endif
          line.items->add(it)
          line.width += it[2]
        endfor
      endif
    endif
  endfor
  if line.width > 0 || empty(lines)
    lines->add(line)
  endif
  return lines
enddef

# A wrapped line's items as [text, hl] chunks, merging runs with the same highlight.
def ToChunks(src: list<any>): list<any>
  var chunks = []
  var key = '-'
  for [ch, groups, _] in src
    var k = join(groups, ',')
    if k == key
      chunks[-1][0] ..= ch
    else
      chunks->add([ch, groups])
      key = k
    endif
  endfor
  return chunks
enddef

def RenderWrapped(ctx: any, t: dict<any>)
  var n = len(t.widths)
  var overhead = 3 * n + 1
  var avail = ctx.win_width
  var cap = ctx.opts.table_max_width
  if cap > 0
    avail = min([avail, cap])
  endif
  var widths = FitWidths(t.widths, max([avail - len(t.indent) - overhead, n * MIN_COL]))

  var lines = []
  var Add = (chunks) => {
    lines->add(t.indent == '' ? chunks : [[t.indent, '']] + chunks)
  }

  if ctx.opts.table_borders
    Add([[Border(widths, '┌', '┬', '┐'), HL]])
  endif
  for ri in range(len(t.rows))
    var r = t.rows[ri]
    var base = r.header ? 'MdRenderTableHead' : ''
    var cell_lines = []
    var height = 1
    for i in range(n)
      var cell = i < len(r.cells) ? VisibleItems(ctx, r.row, r.cells[i].cs, r.cells[i].ce, base) : []
      cell_lines->add(Wrap(cell, widths[i]))
      height = max([height, len(cell_lines[i])])
    endfor
    for k in range(height)
      var chunks: list<any> = [['│', HL]]
      for i in range(n)
        var l = get(cell_lines[i], k, {})
        var [lp, rp] = SplitPad(widths[i] - get(l, 'width', 0), t.aligns[i])
        chunks->add([' ' .. repeat(' ', lp), ''])
        if !empty(l)
          chunks += ToChunks(l.items)
        endif
        chunks->add([repeat(' ', rp) .. ' ', ''])
        chunks->add(['│', HL])
      endfor
      Add(chunks)
    endfor
    if ri < len(t.rows) - 1
      Add([[Border(widths, '├', '┼', '┤'), HL]])
    endif
  endfor
  if ctx.opts.table_borders
    Add([[Border(widths, '└', '┴', '┘'), HL]])
  endif

  draw.ReplaceRows(t.sr, t.er, lines, HL, '')
  ctx.hidden_ranges->add({sr: t.sr, er: t.er})
enddef

# ---------------------------------------------------------------------------

export def Render(t: dict<any>)
  var ctx = draw.Ctx()
  if !ctx.opts.tables
    return
  endif
  t.indent = repeat(' ', strdisplaywidth(strpart(t.rows[0].line, 0, t.rows[0].sc)))

  # natural column widths from the visible (post-conceal) cell contents
  var widths = repeat([1], len(t.aligns))
  for r in t.rows
    for i in range(len(r.cells))
      var c = r.cells[i]
      c.width = draw.VisibleWidth(r.row, c.cs, c.ce)
      if i < len(widths)
        widths[i] = max([widths[i], c.width])
      else
        widths->add(max([1, c.width]))
        t.aligns->add('left')
      endif
    endfor
  endfor
  t.widths = widths

  # Does the aligned layout fit without Vim wrapping any row? (Vim wraps on the
  # raw width, so concealed text counts too.)
  var rendered = strdisplaywidth(Border(widths, '│', '│', '│'))
  var fits = draw.WrapWidth(t.delim.row) + rendered <= ctx.win_width
  for r in t.rows
    fits = fits && AlignedWrapWidth(ctx, r, widths) <= ctx.win_width
  endfor
  if !ctx.opts.table_wrap
    fits = true
  endif

  var cursor_inside = ctx.cursor_row >= t.sr && ctx.cursor_row <= t.er
  if fits
    RenderAligned(ctx, t)
  elseif cursor_inside
    # cursor is on the source: show it, like insert mode
    ctx.hidden_ranges->add({sr: t.sr, er: t.er, revealed: true})
  else
    RenderWrapped(ctx, t)
  endif
enddef
