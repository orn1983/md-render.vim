vim9script
# Block structure of a markdown buffer (CommonMark + GFM tables, simplified).
#
# Parse() returns:
#   blocks   list of block dicts in document order (containers before their content)
#   inlines  list of inline runs; each is a list of [row, start_col, end_col] spans
#            that the inline parser treats as one piece of text
#   refs     link reference labels (normalized) defined in the document
# Rows and columns are 0-based; columns are byte offsets.

const ATX = '^ \{0,3}\zs#\{1,6}\ze\%(\s\|$\)'
const FENCE = '^ \{0,3}\zs\%(`\{3,}\|\~\{3,}\)'
const HR = '^ \{0,3}\([-*_]\)\%(\s*\1\)\{2,}\s*$'
const QUOTE = '^ \{0,3}>'
const ITEM = '^ \{0,3}\zs\%([-+*]\|\d\{1,9}[.)]\)\ze\%(\s\|$\)'
const SETEXT = '^ \{0,3}\%(=\+\|-\+\)\s*$'
const DELIM_ROW = '^\s*|\=\s*:\=-\+:\=\s*\%(|\s*:\=-\+:\=\s*\)*|\=\s*$'
const HTML = '^ \{0,3}<\%(\a\|/\a\|!--\)'
const REFDEF = '^ \{0,3}\[\zs\%(\\.\|[^\]\\]\)\+\ze\]:'

export def NormLabel(label: string): string
  return tolower(substitute(trim(label), '\s\+', ' ', 'g'))
enddef

def Blank(text: string): bool
  return text =~ '^\s*$'
enddef

# Columns of leading whitespace (tabs advance to the next multiple of 4).
def Indent(text: string): number
  var cols = 0
  for ch in split(matchstr(text, '^\s*'), '\zs')
    cols = ch == "\t" ? (cols / 4 + 1) * 4 : cols + 1
  endfor
  return cols
enddef

# Bytes of leading whitespace that make up `cols` columns.
def IndentBytes(text: string, cols: number): number
  var c = 0
  var i = 0
  while c < cols && i < len(text)
    var ch = strpart(text, i, 1)
    if ch == ' '
      c += 1
    elseif ch == "\t"
      c = (c / 4 + 1) * 4
    else
      break
    endif
    i += 1
  endwhile
  return i
enddef

def SegText(lines: list<string>, seg: list<number>): string
  return strpart(lines[seg[0]], seg[1])
enddef

# Does `text` start a block that interrupts a paragraph?
def BlockStart(text: string): bool
  if text =~ ATX || text =~ FENCE || text =~ HR || text =~ QUOTE || text =~ HTML
    return true
  endif
  var m = matchstrpos(text, ITEM)
  return m[0] != '' && !Blank(strpart(text, m[2]))
enddef

# Split a table row into cells at unescaped pipes.
export def ParseRow(line: string, row: number, sc: number): dict<any>
  var n = len(line)
  var pipes: list<number> = []
  var i = sc
  while i < n
    var ch = strpart(line, i, 1)
    if ch == '\'
      i += 2
      continue
    endif
    if ch == '|'
      pipes->add(i)
    endif
    i += 1
  endwhile
  var start = sc + len(matchstr(strpart(line, sc), '^\s*'))
  var leading = !empty(pipes) && pipes[0] == start
  var bounds: list<number> = leading ? [] : [start - 1]
  bounds += pipes
  var trailing = !empty(pipes) && strpart(line, pipes[-1] + 1) =~ '^\s*$'
  if !trailing
    bounds->add(n)
  endif
  var cells = []
  for k in range(len(bounds) - 1)
    var s = bounds[k] + 1
    var e = bounds[k + 1]
    var text = strpart(line, s, e - s)
    var ls = len(matchstr(text, '^\s*'))
    var te = match(text, '\s*$')
    cells->add({s: s, e: e, cs: s + ls, ce: s + max([te, ls])})
  endfor
  return {row: row, sc: sc, line: line, pipes: pipes, leading: leading, trailing: trailing, cells: cells, header: false}
enddef

def FlushPara(lines: list<string>, para: list<list<number>>, doc: dict<any>)
  if !empty(para)
    doc.inlines->add(para->mapnew((_, s) => [s[0], s[1], len(lines[s[0]])]))
  endif
enddef

def ParseBlocks(lines: list<string>, segs: list<list<number>>, doc: dict<any>, qdepth: number, ldepth: number)
  var para: list<list<number>> = []
  var n = len(segs)
  var i = 0
  while i < n
    var row = segs[i][0]
    var col = segs[i][1]
    var text = strpart(lines[row], col)

    if Blank(text)
      FlushPara(lines, para, doc)
      para = []
      i += 1
      continue
    endif

    # indented code
    if empty(para) && Indent(text) >= 4
      var last = i
      var j = i + 1
      while j < n
        var t = SegText(lines, segs[j])
        if !Blank(t)
          if Indent(t) < 4
            break
          endif
          last = j
        endif
        j += 1
      endwhile
      doc.blocks->add({type: 'icode', sr: row, er: segs[last][0], col: col})
      i = last + 1
      continue
    endif

    # fenced code
    var fm = matchstrpos(text, FENCE)
    if fm[0] != '' && !(fm[0][0] == '`' && strpart(text, fm[2]) =~ '`')
      FlushPara(lines, para, doc)
      para = []
      var info = trim(strpart(text, fm[2]))
      var close_pat = '^ \{0,3}' .. (fm[0][0] == '`' ? '`' : '\~') .. '\{' .. len(fm[0]) .. ',}\s*$'
      var close = -1
      var j = i + 1
      while j < n
        if SegText(lines, segs[j]) =~ close_pat
          close = j
          break
        endif
        j += 1
      endwhile
      var endi = close >= 0 ? close : n - 1
      var fences = [[row, col + fm[1]]]
      if close >= 0
        var ct = SegText(lines, segs[close])
        fences->add([segs[close][0], segs[close][1] + match(ct, '[`~]')])
      endif
      var body = close >= 0 ? (close > i + 1 ? segs[i + 1 : close - 1] : []) : (endi > i ? segs[i + 1 : endi] : [])
      doc.blocks->add({
        type: 'code',
        sr: row,
        er: segs[endi][0],
        col: col + fm[1],
        fences: fences,
        first: row + 1,
        last: close >= 0 ? segs[close][0] - 1 : segs[endi][0],
        lang: matchstr(info, '^[^ \t{}`]\+'),
        body: body,
      })
      i = endi + 1
      continue
    endif

    # ATX heading
    var hm = matchstrpos(text, ATX)
    if hm[0] != ''
      FlushPara(lines, para, doc)
      para = []
      var sc = col + hm[1]
      var ec = col + hm[2]
      doc.blocks->add({type: 'atx', row: row, level: len(hm[0]), sc: sc, ec: ec})
      var line = lines[row]
      var tail = match(line, '\%(\s\+#\+\)\=\s*$', ec)
      if tail > ec
        doc.inlines->add([[row, ec, tail]])
      endif
      i += 1
      continue
    endif

    # setext heading underline
    if !empty(para) && text =~ SETEXT
      doc.blocks->add({type: 'setext', sr: para[0][0], ur: row, level: text =~ '^\s*=' ? 1 : 2})
      FlushPara(lines, para, doc)
      para = []
      i += 1
      continue
    endif

    # thematic break
    if text =~ HR
      FlushPara(lines, para, doc)
      para = []
      doc.blocks->add({type: 'hr', row: row, col: col + len(matchstr(text, '^\s*'))})
      i += 1
      continue
    endif

    # block quote
    if text =~ QUOTE
      FlushPara(lines, para, doc)
      para = []
      var inner: list<list<number>> = []
      var rowcols: list<list<number>> = []
      var prev = ''
      var j = i
      while j < n
        var t = SegText(lines, segs[j])
        if t =~ QUOTE
          var off = matchend(t, '^ \{0,3}> \=')
          inner->add([segs[j][0], segs[j][1] + off])
          prev = strpart(t, off)
        elseif j > i && !Blank(t) && !Blank(prev) && !BlockStart(t)
          # lazy continuation of a paragraph
          inner->add(segs[j])
          prev = t
        else
          break
        endif
        rowcols->add(segs[j])
        j += 1
      endwhile
      doc.blocks->add({type: 'quote', sr: row, er: segs[j - 1][0], rowcols: rowcols, nested: qdepth > 0})
      ParseBlocks(lines, inner, doc, qdepth + 1, ldepth)
      i = j
      continue
    endif

    # list item
    var im = matchstrpos(text, ITEM)
    if im[0] != ''
      var after = strpart(text, im[2])
      var empty_item = Blank(after)
      var ordered = im[0] =~ '\d'
      if empty(para) || (!empty_item && (!ordered || str2nr(im[0]) == 1))
        FlushPara(lines, para, doc)
        para = []
        var spaces = len(matchstr(after, '^ *'))
        var width = empty_item || spaces > 4 ? im[2] + 1 : im[2] + spaces
        var first_col = col + min([width, len(text)])
        var inner: list<list<number>> = [[row, first_col]]
        var task = {}
        var ftext = strpart(lines[row], first_col)
        if ftext =~ '^\[[ xX]\]\%(\s\|$\)'
          task = {sc: first_col, ec: first_col + 3, checked: ftext[1] != ' '}
          inner[0][1] = first_col + 3
        endif
        var last = i
        var prev = ftext
        var j = i + 1
        while j < n
          var t = SegText(lines, segs[j])
          if Blank(t)
            inner->add([segs[j][0], segs[j][1] + len(t)])
            prev = ''
          elseif Indent(t) >= width
            inner->add([segs[j][0], segs[j][1] + IndentBytes(t, width)])
            prev = t
            last = j
          elseif !Blank(prev) && !BlockStart(t)
            # lazy continuation of a paragraph
            inner->add(segs[j])
            prev = t
            last = j
          else
            break
          endif
          j += 1
        endwhile
        inner = inner[0 : last - i]
        doc.blocks->add({
          type: 'item',
          row: row,
          msc: col + im[1],
          mec: col + im[2],
          content: first_col,
          ordered: ordered,
          depth: ldepth + 1,
          task: task,
          er: segs[last][0],
        })
        ParseBlocks(lines, inner, doc, qdepth, ldepth + 1)
        i = last + 1
        continue
      endif
    endif

    # pipe table: a row with pipes followed by a delimiter row
    if text =~ '|' && i + 1 < n
      var dtext = SegText(lines, segs[i + 1])
      if dtext =~ DELIM_ROW && dtext =~ '|'
        var header = ParseRow(lines[row], row, col)
        var delim = ParseRow(lines[segs[i + 1][0]], segs[i + 1][0], segs[i + 1][1])
        if len(header.cells) == len(delim.cells)
          FlushPara(lines, para, doc)
          para = []
          header.header = true
          var rows = [header]
          var j = i + 2
          while j < n
            var t = SegText(lines, segs[j])
            # (unlike GFM, a line without a pipe ends the table, as with treesitter)
            if Blank(t) || BlockStart(t) || t !~ '|'
              break
            endif
            rows->add(ParseRow(lines[segs[j][0]], segs[j][0], segs[j][1]))
            j += 1
          endwhile
          var aligns = []
          for c in delim.cells
            var ct = strpart(delim.line, c.cs, c.ce - c.cs)
            var left = ct =~ '^:'
            var right = ct =~ ':$'
            aligns->add(left && right ? 'center' : right ? 'right' : 'left')
          endfor
          for r in rows
            for c in r.cells
              if c.ce > c.cs
                doc.inlines->add([[r.row, c.cs, c.ce]])
              endif
            endfor
          endfor
          doc.blocks->add({type: 'table', sr: row, er: segs[j - 1][0], rows: rows, delim: delim, aligns: aligns})
          i = j
          continue
        endif
      endif
    endif

    if empty(para)
      # HTML block: left alone
      if text =~ HTML
        var j = i
        while j < n && !Blank(SegText(lines, segs[j]))
          j += 1
        endwhile
        i = j
        continue
      endif
      # link reference definition
      var label = matchstr(text, REFDEF)
      if label != ''
        doc.refs[NormLabel(label)] = true
        i += 1
        continue
      endif
    endif

    para->add(segs[i])
    i += 1
  endwhile
  FlushPara(lines, para, doc)
enddef

export def Parse(lines: list<string>): dict<any>
  var doc = {blocks: [], inlines: [], refs: {}}
  var segs = range(len(lines))->mapnew((_, r) => [r, 0])
  ParseBlocks(lines, segs, doc, 0, 0)
  return doc
enddef
