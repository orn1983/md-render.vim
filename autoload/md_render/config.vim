vim9script
# Options: defaults, merged with g:md_render and md_render#Setup({opts}).

def Nerd(): bool
  return !!get(g:, 'have_nerd_font', 0) || !!get(g:, 'md_render_nerd_font', 0)
enddef

def DefaultIcons(): dict<any>
  if Nerd()
    return {
      headings: ["\U000F0CA1", "\U000F0CA3", "\U000F0CA5", "\U000F0CA7", "\U000F0CA9", "\U000F0CAB"],
      bullets: ['●', '○', '◆', '◇'],
      unchecked: "\U000F0131",
      checked: "\U000F0C52",
      link: "\U000F0339 ",
      image: "\U000F0976 ",
    }
  endif
  return {
    headings: ['◉', '○', '✸', '✿', '◆', '◇'],
    bullets: ['●', '○', '◆', '◇'],
    unchecked: '☐',
    checked: '☑',
    link: '',
    image: '',
  }
enddef

def DefaultCallouts(): dict<any>
  var n = Nerd()
  var note = {title: 'Note', icon: n ? "\U000F02FD" : 'ⓘ', hl: 'MdRenderNote'}
  var tip = {title: 'Tip', icon: n ? "\U000F0336" : '✦', hl: 'MdRenderTip'}
  var important = {title: 'Important', icon: n ? "\U000F017E" : '❢', hl: 'MdRenderImportant'}
  var warning = {title: 'Warning', icon: n ? "\U000F002A" : '△', hl: 'MdRenderWarning'}
  var caution = {title: 'Caution', icon: n ? "\U000F0CE6" : '⊘', hl: 'MdRenderCaution'}
  return {
    note: note,
    info: extend(copy(note), {title: 'Info'}),
    tip: tip,
    hint: extend(copy(tip), {title: 'Hint'}),
    important: important,
    warning: warning,
    caution: caution,
    danger: extend(copy(caution), {title: 'Danger'}),
  }
enddef

export def Defaults(): dict<any>
  return {
    # Filetypes to attach to automatically.
    filetypes: ['markdown'],
    # Render buffers as soon as they are attached.
    enabled: true,
    # Milliseconds to wait after a text change before re-rendering.
    debounce: 40,
    # Icons. Unset fields fall back to defaults (nerd-font icons when g:have_nerd_font is set).
    icons: {},
    # Max width of full-width decorations (heading bars, rules). 0 = window width.
    max_width: 100,
    headings: {background: true, width: 'block'},
    code: {background: true, label: true, icon: true, padding: 1, min_width: 30, syntax: true},
    hr: '─',
    quote: '▎',
    tables: true,
    table_borders: true,
    table_wrap: true,
    table_max_width: 160,
    mermaid: {enabled: true, command: ['mermaid-ascii', '-y', '2'], timeout: 5000},
    callouts: {},
    links: true,
    dim_checked: true,
  }
enddef

# Recursively merge `b` into `a` (dicts are merged, everything else replaced).
export def DeepExtend(a: dict<any>, b: dict<any>): dict<any>
  for [k, v] in items(b)
    if has_key(a, k) && type(a[k]) == v:t_dict && type(v) == v:t_dict
      DeepExtend(a[k], v)
    else
      a[k] = deepcopy(v)
    endif
  endfor
  return a
enddef

var options: dict<any> = {}

export def Set(opts: dict<any> = {})
  var o = Defaults()
  var user = get(g:, 'md_render', {})
  if type(user) == v:t_dict
    DeepExtend(o, user)
  endif
  DeepExtend(o, opts)
  o.icons = DeepExtend(DefaultIcons(), type(o.icons) == v:t_dict ? o.icons : {})
  if type(o.callouts) == v:t_dict
    var callouts = DeepExtend(DefaultCallouts(), o.callouts)
    # a kind set to false/0 is disabled
    o.callouts = filter(callouts, (_, v) => type(v) == v:t_dict)
  else
    o.callouts = {}
  endif
  if type(o.mermaid.command) == v:t_string
    o.mermaid.command = [o.mermaid.command]
  endif
  options = o
enddef

export def Get(): dict<any>
  if empty(options)
    Set()
  endif
  return options
enddef
