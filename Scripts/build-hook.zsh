# WindowWalker build buddy: tells the sprite when a build / test / install starts and how it ended.
# Sourced from ~/.zshrc by Scripts/build-hooks.sh (copied to ~/.window-walker/build-hook.zsh). Event-driven: zsh runs
# preexec before a command and precmd after it, so nothing is polled. Only the commands below are reported, and nothing
# happens if WindowWalker is not running.
#   xcodebuild, swift build|test, swiftc, npm|pnpm|yarn|bun (build, test, install, ci, lint, run <script> except dev/start/watch),
#   cargo build|test|check|clippy|install, make / gmake / ninja / cmake, gradle / gradlew / mvn, go build|test
#   pytest / jest / vitest / mocha / rspec / phpunit / tox / nox / ctest / bats / python -m pytest|unittest (tests: a teal T badge)
#   any other command that ran 2+ minutes (not git/builds, not editors, pagers, ssh, tmux, claude...): a bell when it ends
#   git push|pull|fetch|clone|merge|rebase|cherry-pick|revert|commit (the git buddy), gh run watch / gh pr checks (CI)
typeset -g _ww_tool=""
typeset -g _ww_git="" _ww_gitforce=0
typeset -g _ww_cmd="" _ww_t0=0

_ww_send() {   # <state>: fire and forget, never slows the prompt
  pgrep -x WindowWalker >/dev/null 2>&1 || return 0
  { open -g "windowwalker://build/$1?tool=${_ww_tool}&id=$$" >/dev/null 2>&1 } &!
}

_ww_gsend() {   # <ok|fail|conflict>
  pgrep -x WindowWalker >/dev/null 2>&1 || return 0
  { open -g "windowwalker://git/$1?kind=${_ww_git}&force=${_ww_gitforce}" >/dev/null 2>&1 } &!
}

_ww_lsend() {   # <ok|fail> <seconds>: a long command ended
  pgrep -x WindowWalker >/dev/null 2>&1 || return 0
  { open -g "windowwalker://long/$1?secs=$2" >/dev/null 2>&1 } &!
}

_ww_preexec() {
  _ww_tool=""; _ww_git=""; _ww_gitforce=0; _ww_cmd=""
  local -a w; w=("${(@z)1}")
  while [[ -n ${w[1]} && ( ${w[1]} == *=* || ${w[1]} == (sudo|time|command|env|nice|caffeinate|noglob|exec) ) ]]; do w=("${(@)w[2,-1]}"); done
  local cmd=${w[1]:t} sub=${w[2]} third=${w[3]}
  _ww_cmd=$cmd; _ww_t0=$SECONDS
  if [[ $cmd == git ]]; then   # skip git's own options (-C dir, -c k=v, --no-pager...) to find the subcommand
    local i=2
    while [[ ${w[i]} == -* ]]; do [[ ${w[i]} == (-C|-c|--git-dir|--work-tree|--namespace) ]] && i=$((i+2)) || i=$((i+1)); done
    sub=${w[i]}
    if [[ $sub == (push|pull|fetch|clone|merge|rebase|cherry-pick|revert|commit) ]]; then
      _ww_git=$sub
      [[ $sub == push && " ${w[*]} " == *( --force | -f | --force-with-lease* | --force-if-includes )* ]] && _ww_gitforce=1
    fi
    return
  elif [[ $cmd == gh && ( ( $sub == run && $third == watch ) || ( $sub == pr && $third == checks ) ) ]]; then
    _ww_git=ci
    return
  fi
  case $cmd in
    xcodebuild) _ww_tool=xcode ;;
    swift)      [[ $sub == (build|test) ]] && _ww_tool=swift ;;
    swiftc)     _ww_tool=swift ;;
    npm|pnpm|yarn|bun)
      if [[ $sub == run || $sub == run-script ]]; then [[ -n $third && $third != (dev|start|serve|watch|storybook) ]] && _ww_tool=npm
      elif [[ $sub == (build|test|install|i|ci|add|lint) ]]; then _ww_tool=npm; fi ;;
    cargo)      [[ $sub == (build|test|check|clippy|install|bench) ]] && _ww_tool=cargo ;;
    make|gmake|ninja|cmake) _ww_tool=make ;;
    pytest|py.test|jest|vitest|mocha|rspec|phpunit|tox|nox|ctest|bats|behave) _ww_tool=test ;;
    python|python3) [[ $sub == -m && $third == (pytest|unittest|tox) ]] && _ww_tool=test ;;
    gradle|gradlew|mvn|mvnw) _ww_tool=other ;;
    go)         [[ $sub == (build|test) ]] && _ww_tool=other ;;
  esac
  [[ -n $_ww_tool ]] && _ww_send start
}

_ww_precmd() {
  local rc=$?   # must be first: this is the build's exit status
  # Any other command that ran a long time (builds and git have their own reactions; editors, pagers and the like run long by nature).
  if [[ -n $_ww_cmd && -z $_ww_tool && -z $_ww_git ]] && (( SECONDS - _ww_t0 >= ${WW_LONG_SECONDS:-120} )) \
     && [[ $_ww_cmd != (vim|nvim|vi|nano|emacs|less|more|man|top|htop|btop|ssh|mosh|tmux|screen|claude|watch|tail|sleep|fzf|lazygit|ranger|zsh|bash|sh|login|su|sudo) ]]; then
    case $rc in 0) _ww_lsend ok $(( SECONDS - _ww_t0 )) ;; 130|143) ;; *) _ww_lsend fail $(( SECONDS - _ww_t0 )) ;; esac
  fi
  _ww_cmd=""
  if [[ -n $_ww_git ]]; then
    case $rc in
      0)       _ww_gsend ok ;;
      130|143) ;;   # Ctrl-C: no verdict
      *)
        if [[ $_ww_git == (merge|rebase|pull|cherry-pick|revert) && -n $(git diff --name-only --diff-filter=U 2>/dev/null) ]]; then _ww_gsend conflict
        else _ww_gsend fail; fi ;;
    esac
    _ww_git=""; _ww_gitforce=0
    return $rc
  fi
  [[ -n $_ww_tool ]] || return $rc
  case $rc in
    0)       _ww_send pass ;;
    130|143) _ww_send end ;;    # Ctrl-C / terminated: no verdict
    *)       _ww_send fail ;;
  esac
  _ww_tool=""
  return $rc
}

autoload -Uz add-zsh-hook
add-zsh-hook -d preexec _ww_preexec 2>/dev/null; add-zsh-hook preexec _ww_preexec
precmd_functions=(_ww_precmd ${precmd_functions:#_ww_precmd})   # first, so $? is still the build's

# wwrun <command...>: runs any command with a trail along the menu bar while it works (a shimmer: a shell cannot know a percentage),
# then a green check or a red cross when it ends. Ctrl-C ends it quietly. Example: wwrun ffmpeg -i in.mov out.mp4
wwrun() {
  [[ $# -gt 0 ]] || { print "usage: wwrun <command...>"; return 1 }
  local id="$$.$RANDOM" label="${${1:t}//[^A-Za-z0-9._-]/_}" rc
  if pgrep -x WindowWalker >/dev/null 2>&1; then { open -g "windowwalker://task/start?id=$id&label=$label&color=teal" >/dev/null 2>&1 } &!; fi
  "$@"; rc=$?
  if pgrep -x WindowWalker >/dev/null 2>&1; then
    case $rc in
      0) { open -g "windowwalker://task/done?id=$id" >/dev/null 2>&1 } &! ;;
      130|143) { open -g "windowwalker://task/end?id=$id" >/dev/null 2>&1 } &! ;;
      *) { open -g "windowwalker://task/fail?id=$id" >/dev/null 2>&1 } &! ;;
    esac
  fi
  return $rc
}
