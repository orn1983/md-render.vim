vim9script
# Screen helpers for tests: read what Vim actually drew.

export def Lines(n: number = &lines - 1): list<string>
  redraw!
  var out = []
  for r in range(1, n)
    var s = ''
    for c in range(1, &columns)
      s ..= screenstring(r, c)
    endfor
    out->add(substitute(s, '\s\+$', '', ''))
  endfor
  return out
enddef
