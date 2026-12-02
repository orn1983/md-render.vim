vim9script
# Start Vim on each demo file inside a terminal window (a real pty: some
# startup errors only show up there) and fail if it stops at "Press ENTER".
# Run by tests/run.sh.

set nocompatible encoding=utf-8 columns=100 lines=40
const root = expand('<sfile>:p:h:h')
var report: list<string> = []

for f in glob(root .. '/assets/demo/*.md', false, true)
  var buf = term_start([v:progpath, '-N', '-u', root .. '/assets/demo/vimrc', '-i', 'NONE', f], {
    term_rows: 30, term_cols: 100, cwd: root, env: {LANG: 'en_US.UTF-8'}})
  var start = reltime()
  var screen: list<string> = []
  # wait until the file has been rendered (or something went wrong)
  while reltimefloat(reltime(start)) < 5
    sleep 100m
    screen = range(1, 30)->mapnew((_, r) => term_getline(buf, r))
    if !empty(screen->copy()->filter((_, l) => l =~ 'Press ENTER\|E\d\+:'))
      break
    endif
  endwhile
  sleep 300m
  screen = range(1, 30)->mapnew((_, r) => term_getline(buf, r))
  var bad = screen->copy()->filter((_, l) => l =~ 'Press ENTER\|E\d\+:\|Error')
  if !empty(bad)
    report->add('startup error on ' .. fnamemodify(f, ':t') .. ':')
    report += screen->filter((_, l) => l !~ '^\~\?\s*$')->mapnew((_, l) => '    ' .. l)
  endif
  term_sendkeys(buf, "\<C-\>\<C-N>:qa!\<CR>")
  sleep 200m
  execute 'bwipeout!' buf
endfor

writefile(empty(report) ? ['startup ok'] : report, root .. '/tests/results.txt', 'a')
if empty(report)
  qall!
endif
cquit!
