vim9script
# Inline markdown: code spans, emphasis, links, images, autolinks, escapes and
# entities (CommonMark's delimiter algorithm, simplified).
#
# Parse() returns tokens with byte offsets into the text:
#   {k: 'conceal', s, e}           syntax to hide
#   {k: 'code', s, e}              code span (including its backticks)
#   {k: 'entity', s, e, ch}        HTML entity and its character
#   {k: 'link', s, ts, te, e, image}  link/image; [ts, te) is the visible text
#   {k: 'autolink', s, e}          <https://...> including the angle brackets
#   {k: 'em', s, e, kind}          bold / italic / strike content (delimiters excluded)

import autoload 'md_render/parse.vim'

const ENTITIES = {
  '&nbsp;': ' ', '&ensp;': ' ', '&emsp;': ' ', '&lt;': '<', '&gt;': '>',
  '&amp;': '&', '&quot;': '"', '&apos;': "'", '&copy;': '©', '&reg;': '®',
  '&trade;': '™', '&mdash;': '—', '&ndash;': '–', '&hellip;': '…', '&rarr;': '→',
  '&larr;': '←', '&times;': '×', '&middot;': '·', '&deg;': '°', '&bull;': '•',
}
const URI_AUTOLINK = '^<\a[a-zA-Z0-9.+-]\{1,31}:[^ <>\t\n]*>'
const EMAIL_AUTOLINK = '^<[a-zA-Z0-9.!#$%&''*+/=?^_`{|}~-]\+@[a-zA-Z0-9]\%([a-zA-Z0-9-]*[a-zA-Z0-9]\)\=\%(\.[a-zA-Z0-9]\%([a-zA-Z0-9-]*[a-zA-Z0-9]\)\=\)*>'

def IsWs(c: string): bool
  return c == '' || c =~ '^\_s$'
enddef

def IsPunct(c: string): bool
  return len(c) == 1 && c =~ '[[:punct:]]'
enddef

def CharBefore(text: string, i: number): string
  if i <= 0
    return ''
  endif
  var b = strpart(text, i - 1, 1)
  if char2nr(b) < 0x80
    return b
  endif
  return matchstr(strpart(text, 0, i), '.$')
enddef

def SkipWs(text: string, j: number): number
  var k = j
  while k < len(text) && strpart(text, k, 1) =~ '\_s'
    k += 1
  endwhile
  return k
enddef

# End (exclusive) of an inline link's `(destination "title")` starting at `p`, or -1.
def LinkTail(text: string, p: number): number
  var n = len(text)
  var j = SkipWs(text, p + 1)
  if strpart(text, j, 1) == '<'
    var k = j + 1
    while k < n && strpart(text, k, 1) !~ '[>\n]'
      k += strpart(text, k, 1) == '\' ? 2 : 1
    endwhile
    if strpart(text, k, 1) != '>'
      return -1
    endif
    j = k + 1
  else
    var depth = 0
    while j < n
      var ch = strpart(text, j, 1)
      if ch == '\'
        j += 2
        continue
      elseif ch == '('
        depth += 1
      elseif ch == ')'
        if depth == 0
          break
        endif
        depth -= 1
      elseif ch =~ '\_s'
        break
      endif
      j += 1
    endwhile
  endif
  j = SkipWs(text, j)
  var q = strpart(text, j, 1)
  if q == '"' || q == "'" || q == '('
    var close = q == '(' ? ')' : q
    var k = j + 1
    while k < n && strpart(text, k, 1) != close
      k += strpart(text, k, 1) == '\' ? 2 : 1
    endwhile
    if k >= n
      return -1
    endif
    j = SkipWs(text, k + 1)
  endif
  return strpart(text, j, 1) == ')' ? j + 1 : -1
enddef

def ProcessEmphasis(delims: list<dict<any>>, bottom: number, toks: list<dict<any>>)
  var ci = bottom
  while ci < len(delims)
    var cl = delims[ci]
    if !cl.can_close || cl.e <= cl.s
      ci += 1
      continue
    endif
    var found = -1
    var oi = ci - 1
    while oi >= bottom
      var cand = delims[oi]
      if cand.ch == cl.ch && cand.can_open && cand.e > cand.s
        if cand.ch == '~'
          if cand.e - cand.s == cl.e - cl.s
            found = oi
            break
          endif
        elseif !((cand.can_close || cl.can_open) && (cand.orig + cl.orig) % 3 == 0 && !(cand.orig % 3 == 0 && cl.orig % 3 == 0))
          found = oi
          break
        endif
      endif
      oi -= 1
    endwhile
    if found < 0
      if !cl.can_open
        cl.can_close = false
      endif
      ci += 1
      continue
    endif
    var op = delims[found]
    var olen = op.e - op.s
    var clen = cl.e - cl.s
    var use = op.ch == '~' ? clen : (olen >= 2 && clen >= 2 ? 2 : 1)
    toks->add({k: 'conceal', s: op.e - use, e: op.e})
    toks->add({k: 'conceal', s: cl.s, e: cl.s + use})
    toks->add({k: 'em', s: op.e, e: cl.s, kind: op.ch == '~' ? 'strike' : use == 2 ? 'bold' : 'italic'})
    op.e -= use
    cl.s += use
    if found + 1 < ci
      remove(delims, found + 1, ci - 1)
      ci = found + 1
    endif
  endwhile
enddef

export def Parse(text: string, refs: dict<any>): list<dict<any>>
  var toks: list<dict<any>> = []
  var delims: list<dict<any>> = []
  var brackets: list<dict<any>> = []
  var n = len(text)
  var i = 0
  while i < n
    var c = strpart(text, i, 1)
    if c == '\'
      if IsPunct(strpart(text, i + 1, 1))
        toks->add({k: 'conceal', s: i, e: i + 1})
        i += 2
      else
        i += 1
      endif
    elseif c == '`'
      var run = len(matchstr(text, '^`\+', i))
      var p = i + run
      var close = -1
      while true
        var m = matchstrpos(text, '`\+', p)
        if m[1] < 0
          break
        endif
        if len(m[0]) == run
          close = m[1]
          break
        endif
        p = m[2]
      endwhile
      if close >= 0
        toks->add({k: 'conceal', s: i, e: i + run})
        toks->add({k: 'conceal', s: close, e: close + run})
        toks->add({k: 'code', s: i, e: close + run})
        i = close + run
      else
        i += run
      endif
    elseif c == '<'
      var m = matchstr(text, URI_AUTOLINK, i)
      if m == ''
        m = matchstr(text, EMAIL_AUTOLINK, i)
      endif
      if m != ''
        toks->add({k: 'autolink', s: i, e: i + len(m)})
        i += len(m)
      else
        var tag = matchstr(text, '^</\=\a[^>]*>', i)
        i += tag == '' ? 1 : len(tag)
      endif
    elseif c == '&'
      var m = matchstr(text, '^&\%(#\d\{1,7}\|#[xX]\x\{1,6}\|\a\w*\);', i)
      if m != ''
        var ch = get(ENTITIES, m, '')
        if m =~ '^&#[xX]'
          ch = nr2char(str2nr(m[3 : -2], 16))
        elseif m =~ '^&#'
          ch = nr2char(str2nr(m[2 : -2]))
        endif
        if ch != ''
          toks->add({k: 'entity', s: i, e: i + len(m), ch: ch})
        endif
        i += len(m)
      else
        i += 1
      endif
    elseif c == '!' && strpart(text, i + 1, 1) == '['
      brackets->add({pos: i, image: true, active: true, bottom: len(delims)})
      i += 2
    elseif c == '['
      brackets->add({pos: i, image: false, active: true, bottom: len(delims)})
      i += 1
    elseif c == ']'
      if empty(brackets)
        i += 1
        continue
      endif
      var br = brackets[-1]
      if !br.active
        remove(brackets, -1)
        i += 1
        continue
      endif
      var ts = br.pos + (br.image ? 2 : 1)
      var label = strpart(text, ts, i - ts)
      var nc = strpart(text, i + 1, 1)
      var endpos = -1
      if nc == '('
        endpos = LinkTail(text, i + 1)
      endif
      if endpos < 0 && nc == '['
        var m = matchstrpos(text, '^\[\%(\\.\|[^\]\\[]\)*\]', i + 1)
        if m[0] != ''
          var ref = m[0] == '[]' ? label : strpart(m[0], 1, len(m[0]) - 2)
          if has_key(refs, parse.NormLabel(ref))
            endpos = m[2]
          endif
        endif
      endif
      if endpos < 0 && label !~ '^\s*$' && has_key(refs, parse.NormLabel(label))
        endpos = i + 1
      endif
      remove(brackets, -1)
      if endpos >= 0
        toks->add({k: 'link', s: br.pos, ts: ts, te: i, e: endpos, image: br.image})
        ProcessEmphasis(delims, br.bottom, toks)
        if br.bottom < len(delims)
          remove(delims, br.bottom, -1)
        endif
        if !br.image
          # no links inside links
          for b in brackets
            if !b.image
              b.active = false
            endif
          endfor
        endif
        i = endpos
      else
        i += 1
      endif
    elseif c == '*' || c == '_' || c == '~'
      var run = len(matchstr(text, '^' .. (c == '*' ? '\*' : c == '~' ? '\~' : c) .. '\+', i))
      var before = CharBefore(text, i)
      var after = strpart(text, i + run, 1, true)
      var left = !IsWs(after) && (!IsPunct(after) || IsWs(before) || IsPunct(before))
      var right = !IsWs(before) && (!IsPunct(before) || IsWs(after) || IsPunct(after))
      var can_open = left
      var can_close = right
      if c == '_'
        can_open = left && (!right || IsPunct(before))
        can_close = right && (!left || IsPunct(after))
      endif
      if c != '~' || run <= 2
        delims->add({ch: c, s: i, e: i + run, orig: run, can_open: can_open, can_close: can_close})
      endif
      i += run
    else
      i += 1
    endif
  endwhile
  ProcessEmphasis(delims, 0, toks)
  return toks
enddef
