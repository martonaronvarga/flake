let
  opener = name: prefix: ''
    (( $# >= 1 )) || {
      print -u2 -- "usage: ${name} PROGRAM [PROGRAM_ARGUMENT ...]"
      return 2
    }

    local program="$1"
    shift
    (( $+commands[$program] )) || {
      print -u2 -- "${name}: command not found: $program"
      return 127
    }

    local -a files
    files=("''${(@f)$( ${prefix}fzf --multi --header='enter: open  tab: select  esc: cancel')}")
    (( ''${#files} )) || return 0

    print -s -- "$program ''${(q)@} ''${(q)files}"
    case "$program" in
      zathura|vlc) command "$program" "$@" "''${files[@]}" & ;;
      *) command "$program" "$@" "''${files[@]}" ;;
    esac
  '';
in {
  mkcd = ''
    mkdir --parents "$1" && cd "$1"
  '';
  d = ''
    dirs -v
  '';
  rm = ''
    command rm -Iv "$@"
  '';
  extract = ''
    (( $# == 1 )) || {
      print -u2 -- "usage: extract ARCHIVE"
      return 2
    }
    case "$1" in
       *.tar.bz2) tar xjf "$1" ;;
       *.tar.gz)  tar xzf "$1" ;;
       *.tar.xz)  tar xJf "$1" ;;
       *.zip)     unzip "$1" ;;
       *) echo "unknown archive format" ;;
     esac
  '';

  f = opener "f" "";
  ff = opener "ff" "fd --type f --max-depth 1 --strip-cwd-prefix | ";
  cf = ''
    local file
    file="$(fd --hidden --follow --exclude .git --strip-cwd-prefix . | fzf \
      --select-1 --exit-0 \
      --header='enter: cd to directory or containing directory  esc: cancel')"
    [[ -z "$file" ]] && return 0

    if [[ -d "$file" ]]; then
      cd -- "$file"
    else
      cd -- "''${file:h}"
    fi
  '';
  fe = ''
    local -a files
    files=("''${(@f)$(fzf --query="''${1:-}" --multi --select-1 --exit-0 \
      --preview='bat --color=never --style=numbers --line-range=:300 -- {}' \
      --header='enter: edit  tab: select  esc: cancel')}")
    (( ''${#files} )) || return 0
    ''${EDITOR:-hx} "''${files[@]}"
  '';
  frg = ''
    (( $# >= 1 )) || {
      print -u2 -- "usage: frg SEARCH_PATTERN"
      return 2
    }

    rg --line-number --no-heading --color=never --smart-case "''${*:-}" |
    fzf --delimiter : \
      --preview 'bat --style=numbers --color=never {1} --highlight-line {2}' \
      --preview-window 'up,60%,border-bottom,+{2}+3/3,~3' \
      --header='enter: edit match  esc: cancel' \
      --bind 'enter:become(''${EDITOR:-hx} {1}:{2})'
  '';
  fkill = ''
    local signal="''${1:-TERM}"
    local -a pids

    kill -l "$signal" >/dev/null 2>&1 || {
      print -u2 -- "usage: fkill [SIGNAL]"
      return 2
    }

    pids=("''${(@f)$(ps -o pid=,user=,stat=,etime=,command= -u "$UID" |
      fzf --multi \
        --header="enter: send SIG$signal  tab: select  esc: cancel" |
      awk '{print $1}')}")
    (( ''${#pids} )) || return 0
    kill -s "$signal" -- "''${pids[@]}"
  '';
  tm = ''
    local change session
    [[ -n "$TMUX" ]] && change="switch-client" || change="attach-session"
    if [[ -n "$1" ]]; then
      tmux $change -t "$1" 2>/dev/null || (tmux new-session -d -s "$1" && tmux $change -t "$1")
      return
    fi
    session="$(tmux list-sessions -F "#{session_name}" 2>/dev/null |
      fzf --exit-0 --header='enter: attach  esc: cancel')" || return 0
    [[ -n "$session" ]] || {
      print -u2 -- "tm: no sessions found (pass a name to create one)"
      return 0
    }
    tmux "$change" -t "$session"
  '';
  gco = ''
    git rev-parse --git-dir >/dev/null 2>&1 || {
      print -u2 -- "gco: not inside a Git repository"
      return 2
    }

    local branch
    branch="$(git branch --all --format='%(refname:short)' |
      fzf --header='enter: checkout branch  esc: cancel' \
        --preview 'git log -n 20 --color=never -- {}')"
    [[ -n "$branch" ]] || return 0
    git checkout -- "$branch"
  '';
  grb = ''
    git rev-parse --git-dir >/dev/null 2>&1 || {
      print -u2 -- "grb: not inside a Git repository"
      return 2
    }

    local commit
    commit="$(git log --oneline --decorate |
      fzf --header='enter: rebase commits after selection  esc: cancel' |
      awk '{print $1}')"
    [[ -n "$commit" ]] || return 0
    git rebase -i "$commit"
  '';
  gedit = ''
    git rev-parse --git-dir >/dev/null 2>&1 || {
      print -u2 -- "gedit: not inside a Git repository"
      return 2
    }

    local -a files
    files=("''${(@f)$({
      git diff --name-only
      git diff --cached --name-only
      git ls-files --others --exclude-standard
    } | sort -u | fzf --multi \
      --preview 'bat --color=never --style=numbers -- {}' \
      --header='enter: edit  tab: select  esc: cancel')}")
    (( ''${#files} )) || return 0
    ''${EDITOR:-hx} "''${files[@]}"
  '';
  gstash = ''
    git rev-parse --git-dir >/dev/null 2>&1 || {
      print -u2 -- "gstash: not inside a Git repository"
      return 2
    }

    local stash
    stash="$(git stash list |
      fzf --header='enter: apply stash  esc: cancel' |
      cut -d: -f1)"
    [[ -n "$stash" ]] || return 0
    git stash apply "$stash"
  '';
  fzf-help = ''
    print -r -- 'fzf key bindings'
    printf '  %-24s %s\n' \
      'Ctrl-R' 'search shell history; one command per row' \
      'Ctrl-T' 'insert selected file paths into the command line' \
      'Alt-C' 'change to a selected directory' \
      'COMMAND **<Tab>' 'fuzzy-complete paths, PIDs, hosts, and similar values'

    print -r -- $'\nCommon selector keys'
    printf '  %-24s %s\n' \
      'type' 'filter the candidates' \
      'Enter' 'accept the current candidate' \
      'Esc' 'cancel without changing anything' \
      'Ctrl-J/K or Ctrl-N/P' 'move down/up' \
      'Tab / Shift-Tab' 'select or move when multi-select is enabled' \
      'Ctrl-Y' 'copy the current history command'

    print -r -- $'\nfzf helper functions'
    printf '  %-24s %s\n' \
      'f PROGRAM [ARGS...]' 'recursively select files and open them with PROGRAM' \
      'ff PROGRAM [ARGS...]' 'select files from only the current directory' \
      'cf' 'enter a selected directory or the parent of a selected file' \
      'fe [QUERY]' 'select files recursively and open them in $EDITOR' \
      'frg PATTERN' 'search file contents and edit a selected match' \
      'fkill [SIGNAL]' 'select your processes and signal them; default TERM' \
      'tm [SESSION]' 'select, attach to, or create a tmux session' \
      'gco' 'select and check out a Git branch' \
      'grb' 'select the base commit for an interactive rebase' \
      'gedit' 'edit selected changed or untracked Git files' \
      'gstash' 'select and apply a Git stash'

    print -r -- $'\nCompletion examples'
    printf '  %s\n' \
      'cat **<Tab>    cd **<Tab>    kill **<Tab>    ssh **<Tab>'

    print -r -- $'\nRun `fzf --man` for the full reference.'
    print -r -- 'See docs/fzf-cheatsheet.md in the flake for examples and cautions.'
  '';
}
