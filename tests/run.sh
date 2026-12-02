#!/bin/sh
# Run the tests in a headless Vim: ./tests/run.sh [path/to/vim]
cd "$(dirname "$0")/.." || exit 1
VIM="${1:-${VIM_BIN:-vim}}"
rm -f tests/results.txt
"$VIM" -N -u NONE -i NONE --not-a-term -S tests/run.vim >/dev/null 2>&1
status=$?
"$VIM" -N -u NONE -i NONE --not-a-term -S tests/startup.vim >/dev/null 2>&1 || status=1
if [ -f tests/results.txt ]; then
  cat tests/results.txt
else
  echo "no results (Vim failed to run the tests)"
  status=1
fi
exit $status
