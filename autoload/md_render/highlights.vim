vim9script
# Highlight groups. All are defined with `default`, so they can be overridden.

var combined: dict<string> = {}

def Attrs(name: string): dict<any>
  var l = hlget(name, true)
  if empty(l) || get(l[0], 'cleared', false)
    return {}
  endif
  return l[0]
enddef

def GuiColors(): bool
  return has('gui_running') || &termguicolors
enddef

def Hex(c: string): list<number>
  return [str2nr(c[1 : 2], 16), str2nr(c[3 : 4], 16), str2nr(c[5 : 6], 16)]
enddef

def Blend(fg: string, bg: string, alpha: float): string
  var f = Hex(fg)
  var b = Hex(bg)
  var out = '#'
  for i in range(3)
    out ..= printf('%02x', float2nr(round(f[i] * alpha + b[i] * (1.0 - alpha))))
  endfor
  return out
enddef

def IsHex(c: any): bool
  return type(c) == v:t_string && c =~ '^#\x\{6}$'
enddef

def NormalColors(): list<string>
  var dark = &background == 'dark'
  var n = Attrs('Normal')
  var bg = get(n, 'guibg', '')
  var fg = get(n, 'guifg', '')
  return [IsHex(fg) ? fg : (dark ? '#d0d0d0' : '#202020'), IsHex(bg) ? bg : (dark ? '#1e1e1e' : '#ffffff')]
enddef

def Def(name: string, attrs: dict<any>)
  hlset([extend({name: name, default: true}, attrs)])
enddef

def Link(name: string, to: string)
  hlset([{name: name, linksto: to, default: true}])
enddef

# Foreground of `group` (gui and cterm), falling back to `fallback`.
def FgOf(group: string, fallback: string): dict<any>
  var a = Attrs(group)
  if empty(get(a, 'guifg', '')) && empty(get(a, 'ctermfg', ''))
    a = Attrs(fallback)
  endif
  var out: dict<any> = {}
  for k in ['guifg', 'ctermfg']
    if has_key(a, k)
      out[k] = a[k]
    endif
  endfor
  return out
enddef

export def Setup()
  combined = {}
  var [fg, bg] = NormalColors()
  var dark = &background == 'dark'
  var gui = GuiColors()
  var cterm256 = str2nr(&t_Co) >= 256

  for i in range(1, 6)
    Link($'MdRenderH{i}', $'markdownH{i}')
    var hfg = get(FgOf($'markdownH{i}', 'Title'), 'guifg', '')
    if gui && IsHex(hfg)
      Def($'MdRenderH{i}Bg', {guibg: Blend(hfg, bg, 0.15), ctermbg: dark ? '237' : '253'})
    elseif cterm256
      Def($'MdRenderH{i}Bg', {ctermbg: dark ? '237' : '253', guibg: dark ? '#303030' : '#e4e4e4'})
    else
      Link($'MdRenderH{i}Bg', 'CursorLine')
    endif
  endfor

  if gui || cterm256
    var code_bg = gui ? Blend(fg, bg, 0.07) : (dark ? '#303030' : '#eeeeee')
    Def('MdRenderCode', {guibg: code_bg, ctermbg: dark ? '236' : '255'})
    Def('MdRenderCodeInline', {guibg: code_bg, ctermbg: dark ? '236' : '255'})
  else
    Link('MdRenderCode', 'CursorLine')
    Link('MdRenderCodeInline', 'CursorLine')
  endif
  Link('MdRenderCodeLabel', 'Label')
  Link('MdRenderBullet', 'Special')
  Link('MdRenderUnchecked', 'Special')
  Link('MdRenderChecked', 'Special')
  Link('MdRenderCheckedText', 'Comment')
  Link('MdRenderQuote', 'Comment')
  Link('MdRenderHr', 'Delimiter')
  Link('MdRenderTable', 'Delimiter')
  Def('MdRenderTableHead', extend(FgOf('markdownH1', 'Title'), {gui: {bold: true}, cterm: {bold: true}}))
  Link('MdRenderLink', 'Underlined')
  Link('MdRenderMermaid', 'Delimiter')
  Link('MdRenderMermaidText', 'Normal')
  Def('MdRenderBold', {gui: {bold: true}, cterm: {bold: true}, term: {bold: true}})
  Def('MdRenderItalic', {gui: {italic: true}, cterm: {italic: true}, term: {italic: true}})
  Def('MdRenderStrike', {gui: {strikethrough: true}, cterm: {strikethrough: true}, term: {strikethrough: true}})

  # GitHub's callout colours
  for [name, guifg, ctermfg] in [
      ['Note', '#4493f8', '33'],
      ['Tip', '#3fb950', '71'],
      ['Important', '#ab7df8', '141'],
      ['Warning', '#d29922', '178'],
      ['Caution', '#f85149', '203']]
    Def('MdRender' .. name, {guifg: guifg, ctermfg: ctermfg})
    Def('MdRender' .. name .. 'Title', {guifg: guifg, ctermfg: ctermfg, gui: {bold: true}, cterm: {bold: true}})
  endfor
enddef

# A group that layers `groups` (later ones win), e.g. a heading's fg on its bar's bg.
export def Combine(groups: list<string>): string
  var gs = filter(copy(groups), (_, g) => g != '')
  if empty(gs)
    return ''
  elseif len(gs) == 1
    return gs[0]
  endif
  var key = join(gs, '+')
  if has_key(combined, key)
    return combined[key]
  endif
  var name = 'MdRenderX' .. substitute(join(gs, '_'), '[^A-Za-z0-9_]', '', 'g')
  var attrs: dict<any> = {name: name}
  for g in gs
    var a = Attrs(g)
    for k in ['guifg', 'guibg', 'guisp', 'ctermfg', 'ctermbg', 'ctermul']
      if has_key(a, k)
        attrs[k] = a[k]
      endif
    endfor
    for k in ['gui', 'cterm', 'term']
      if has_key(a, k)
        attrs[k] = extend(get(attrs, k, {}), a[k])
      endif
    endfor
  endfor
  hlset([attrs])
  combined[key] = name
  return name
enddef
