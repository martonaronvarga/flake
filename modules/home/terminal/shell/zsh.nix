{
  config,
  lib,
  pkgs,
  ...
}: let
  mkInit = name: command:
    pkgs.runCommand name {} ''
      ${command} > "$out"
    '';
  fzfInit = mkInit "fzf-zsh-init" "${lib.getExe config.programs.fzf.package} --zsh";
  zoxideInit = mkInit "zoxide-zsh-init" "${lib.getExe config.programs.zoxide.package} init zsh";
  starshipInit = mkInit "starship-zsh-init" "${lib.getExe config.programs.starship.package} init zsh";
  direnvInit = mkInit "direnv-zsh-init" "${lib.getExe config.programs.direnv.package} hook zsh";
in {
  home.packages = with pkgs; [
    nix-zsh-completions
  ];

  # Persistence may create a dangling symlink before this activation runs.
  # Preserve legacy files and never overwrite history already migrated.
  home.activation.migrateZshHistory = lib.hm.dag.entryAfter ["writeBoundary"] ''
    if [ ! -s "${config.programs.zsh.history.path}" ]; then
      for legacy in "${config.xdg.dataHome}/.zsh_history" "${config.home.homeDirectory}/.zsh_history"; do
        if [ -s "$legacy" ]; then
          historyTarget="$(readlink -m "${config.programs.zsh.history.path}")"
          run mkdir -p "$(dirname "$historyTarget")"
          run cp "$legacy" "$historyTarget"
          run chmod 600 "$historyTarget"
          break
        fi
      done
    fi
  '';

  programs.zsh = {
    enable = true;
    enableCompletion = true;
    # Reuse the completion dump without repeating compaudit's filesystem scan
    # for every terminal. A missing dump is still generated automatically.
    completionInit = "autoload -Uz compinit && compinit -C";
    syntaxHighlighting.enable = true;
    autosuggestion.enable = true;
    autocd = true;
    dotDir = config.xdg.configHome + "/zsh";

    history = {
      ignorePatterns = ["rm *" "pkill *"];
      append = true;
      expireDuplicatesFirst = true;
      path = "${config.xdg.configHome}/zsh/history";
    };

    envExtra = ''
      export BAT_THEME=base16
      export OCI_CLI_CONFIG_FILE="$HOME/.config/oci/config"
      export OCI_CLI_SUPPRESS_FILE_PERMISSIONS_WARNING=True
      export SSH_AUTH_SOCK="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/gcr/ssh"
      export FZF_COMPLETION_PATH_OPTS='--walker file,dir,follow,hidden'
      export FZF_COMPLETION_DIR_OPTS='--walker dir,follow'
    '';

    shellAliases = {
      codex = "nix shell nixpkgs#nodejs --command npx --yes @openai/codex@latest";
      eltehpc = "kitty +kitten ssh atlasz";
      eltevpn = "nmcli --ask connection up id elte-vpn";
      eltevpnstop = "nmcli connection down id elte-vpn";
      ssh = "kitty +kitten ssh";
      xopen = "xdg-open";
      c = "clear";
      q = "exit";
      cleanram = "sudo sync && echo 3 | sudo tee /proc/sys/vm/drop_caches";
      trim_all = "sudo fstrim -av";
      mtar = "tar -zcvf"; # mtar <archive_compress>
      utar = "tar -zxvf"; # utar <archive_decompress> <file_list>
      zip = "zip -r"; # zip <archive_name> <file_list>
      ".." = "cd ..";
      cd = "z";
      mkdir = "mkdir -p";
      fm = "yazi";
      ls = "eza --color=auto --icons --git";
      l = "ls -l";
      la = "ls -a";
      lla = "ls -la";
      cat = "bat --color=auto --plain --paging=never";
      batp = "bat --color=always --plain --paging=never";
      grep = "grep --color=auto";
      mv = "mv -v";
      cp = "cp -vr";
      gst = "git status";
      ga = "git add";
      gcmsg = "git commit -m";
      ip = "ip --color";
      nbr = "nix-build-remote";
    };

    shellGlobalAliases = {
      UUID = "$(uuidgen | tr -d \\n)";
      G = "| grep";
      J = "| jq";
      C = "| wl-copy";
    };

    siteFunctions = import ./site-functions.nix;
    setOptions = [
      "AUTO_PUSHD"
      "PUSHD_IGNORE_DUPS"
      "PUSHD_SILENT"
      "NOMATCH"
      "EXTENDED_HISTORY"
    ];

    initContent = ''
      # These integrations are generated once in the Nix store instead of
      # spawning four helper processes during every interactive shell startup.
      source ${zoxideInit}
      source ${fzfInit}
      source ${starshipInit}
      source ${direnvInit}

      bindkey "''${key[Up]}" up-line-or-search

      # fzf 0.74 intentionally displays multiline history entries across
      # multiple screen rows. Present a flattened preview instead, then restore
      # the original command (including its newlines) into the editing buffer.
      fzf-history-widget() {
        emulate -L zsh
        setopt localoptions pipefail no_aliases

        # Include commands written by other shells before opening the picker.
        fc -RI "$HISTFILE"

        local id command display selected
        selected="$({
          for id in ''${(Onk)history}; do
            command="''${history[$id]}"
            display="''${command//$'\n'/ ↵ }"
            display="''${display//$'\t'/  }"
            printf '%s\t%s\0' "$id" "$display"
          done
        } | FZF_DEFAULT_OPTS="$FZF_CTRL_R_OPTS" fzf \
          --read0 \
          --delimiter=$'\t' \
          --with-nth=2.. \
          --scheme=history \
          --query="$LBUFFER" \
          --bind=ctrl-r:toggle-sort)" || {
            zle reset-prompt
            return 0
          }

        id="''${selected%%$'\t'*}"
        if [[ "$id" == <-> && -n "''${history[$id]-}" ]]; then
          BUFFER="''${history[$id]}"
          CURSOR=''${#BUFFER}
        fi
        zle reset-prompt
      }
      zle -N fzf-history-widget
      bindkey '^R' fzf-history-widget

      if [[ $(tty) == /dev/tty1 ]]; then
        if uwsm check may-start; then
          print 'Choose a Wayland session:'
          print '  1) Hyprland'
          print '  2) Niri'
          print -n 'Session [1/2]: '
          read -r wayland_session
          case "$wayland_session" in
            2|n|N|niri|Niri)
              exec uwsm start niri-uwsm.desktop
              ;;
            1|h|H|hyprland|Hyprland|"")
              exec uwsm start hyprland-uwsm.desktop
              ;;
            *)
              print -u2 'Unknown session; staying in the shell.'
              ;;
          esac
        fi
      fi
    '';
  };
  programs.bat.enable = true;
}
