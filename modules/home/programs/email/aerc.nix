{
  config,
  pkgs,
  lib,
  ...
}: let
  inherit (config.accounts.email.accounts) personal work;
  # Inbound Cloudflare Email Routing aliases for the Gmail account. Keep Gmail
  # as the SMTP sender unless a domain alias is verified in Gmail "send mail as".
  personalIdentity = {
    from = "${personal.realName} <${personal.address}>";
    aliases = lib.concatMapStringsSep "," (alias: "${personal.realName} <${alias}>") personal.aliases;
  };
  accountSettings = account: {
    source-cred-cmd = lib.escapeShellArgs account.passwordCommand;
    default = account.folders.inbox;
    postpone = account.folders.drafts;
    copy-to = account.folders.sent;
    archive = "Archive";
    cache-headers = true;
    check-mail =
      if account.automaticSync
      then "5m"
      else "0s";
    pgp-auto-sign = true;
    pgp-key-id = signingKey;
    send-as-utc = true;
  };
  username = builtins.replaceStrings ["@"] ["%40"] personal.userName;
  signingKey = "CB9E4B52941046921DB1C2A52C72BBA1595A735E";
  accountFromFilename = ''{{index (.Filename | split "/") 4}}'';

  patchedAerc = pkgs.aerc.overrideAttrs (old: {
    patches =
      (old.patches or [])
      ++ [
        ../../../../overlays/patches/carddav_query_bearer.patch
      ];
  });

  folderMap = pkgs.writeText "aerc-gmail-folder-map" ''
    Archive = [Gmail]/All Mail
    Drafts = [Gmail]/Drafts
    Sent = [Gmail]/Sent Mail
    Spam = [Gmail]/Spam
    Trash = [Gmail]/Bin
  '';

  aercAddressBook = pkgs.writers.writePython3Bin "aerc-address-book" {} ''
    import json
    import os
    import subprocess
    import sys
    from pathlib import Path


    query = " ".join(sys.argv[1:]).strip().casefold()
    contacts = {}
    carddav_package = "${patchedAerc}"
    notmuch_package = "${pkgs.notmuch}"


    def add_contact(address, display_name=""):
        address = address.strip()
        display_name = display_name.replace("\t", " ").replace("\n", " ").strip()
        if not address or "@" not in address:
            return
        matches_address = query in address.casefold()
        matches_name = query in display_name.casefold()
        if query and not matches_address and not matches_name:
            return
        contacts.setdefault(address.casefold(), (address, display_name))


    # Prefer the explicit contact name from CardDAV when it is available. A
    # short timeout keeps completion useful when the network is down.
    try:
        carddav = subprocess.run(
            [
                carddav_package + "/bin/carddav-query",
                "-S",
                "personal",
                query,
            ],
            check=False,
            capture_output=True,
            text=True,
            timeout=3,
        )
        for line in carddav.stdout.splitlines():
            address, _, display_name = line.partition("\t")
            add_contact(address, display_name)
    except (OSError, subprocess.TimeoutExpired):
        pass

    # Correspondents from the local archive remain available offline. Sender
    # lookup is indexed; recipient lookup is limited to messages tagged sent.
    config_home = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config"))
    notmuch_config = config_home / "notmuch/default/config"
    if notmuch_config.is_file():
        environment = os.environ.copy()
        environment["NOTMUCH_CONFIG"] = str(notmuch_config)
        commands = [
            ["--output=sender", "*"],
            ["--output=recipients", "tag:sent"],
        ]
        for output_option, search_query in commands:
            try:
                result = subprocess.run(
                    [
                        notmuch_package + "/bin/notmuch",
                        "address",
                        "--format=json",
                        output_option,
                        "--deduplicate=address",
                        search_query,
                    ],
                    check=False,
                    capture_output=True,
                    text=True,
                    timeout=2,
                    env=environment,
                )
                if result.returncode == 0:
                    for contact in json.loads(result.stdout):
                        add_contact(
                            contact.get("address", ""),
                            contact.get("name", ""),
                        )
            except (json.JSONDecodeError, OSError, subprocess.TimeoutExpired):
                pass

    for address, display_name in list(contacts.values())[:100]:
        print(f"{address}\t{display_name}")
  '';
in {
  home.packages = [aercAddressBook];
  programs.aerc = {
    enable = true;
    package = patchedAerc;

    extraAccounts = {
      personal =
        accountSettings personal
        // personalIdentity
        // {
          source = "imaps+oauthbearer://${username}@${personal.imap.host}:${toString personal.imap.port}";
          carddav-source = "https+oauthbearer://${username}@www.googleapis.com/carddav/v1/principals/${personal.address}/lists/default";
          carddav-source-cred-cmd = lib.escapeShellArgs personal.passwordCommand;
          folders-sort = "INBOX,Drafts,Sent,Archive,Spam,Trash";
          folder-map = toString folderMap;
          signature-cmd = ''
            echo -e '\n-- \nMarton Aron Varga\nMetascience Lab\nELTE Eötvös Loránd University\n${personal.address}'
          '';
        };
      work =
        accountSettings work
        // {
          source = "imaps://${work.userName}@${work.imap.host}:${toString work.imap.port}";
          folders-sort = "INBOX,Sent,Drafts,Archive,Junk,Trash";
          from = "${work.realName} <${work.address}>";
          signature-cmd = ''
            echo -e '\n-- \nMarton Aron Varga\nHUN-REN TTK\n${work.address}'
          '';
        };
      unified =
        personalIdentity
        // {
          source = "notmuch://";
          default = "inbox";
          folders-sort = "inbox,unread,flagged,recent,work";
          check-mail =
            if personal.automaticSync || work.automaticSync
            then "2m"
            else "0s";
          check-mail-timeout = "1m";
        };
    };

    extraBinds = {
      global = {
        "\\[t" = ":prev-tab<Enter>";
        "\\]t" = ":next-tab<Enter>";
        "<C-t>" = ":term<Enter>";
        "<C-?>" = ":help keys<Enter>";
        "<C-c>" = ":prompt 'Quit?' quit<Enter>";
        "<C-q>" = ":prompt 'Quit?' quit<Enter>";
        "<C-z>" = ":suspend<Enter>";
        "<C-p>" = ":prev-tab<Enter>";
        "<C-n>" = ":next-tab<Enter>";
        "?" = ":help keys<Enter>";
      };
      messages = {
        # Defaults?
        "j" = ":next<Enter>";
        "k" = ":prev<Enter>";
        "J" = ":next-folder<Enter>";
        "K" = ":prev-folder<Enter>";
        "n" = ":next-result<Enter>";
        "N" = ":prev-result<Enter>";
        "h" = ":prev-tab<Enter>";
        "l" = ":next-tab<Enter>";

        "H" = ":collapse-folder<Enter>";
        "L" = ":expand-folder<Enter>";

        "v" = ":mark -t<Enter>";
        "x" = ":mark -t<Enter>:next<Enter>";
        "V" = ":mark -v<Enter>";

        "q" = ":quit<Enter>";
        "cf" = ":cf path:mailbox/** and<space>";

        "g" = ":select 0<Enter>";
        "G" = ":select -1<Enter>";

        "T" = ":toggle-threads<Enter>";
        "zc" = ":fold<Enter>";
        "zo" = ":unfold<Enter>";
        "za" = ":fold -t<Enter>";
        "zM" = ":fold -a<Enter>";
        "zR" = ":unfold -a<Enter>";
        "<tab>" = ":fold -t<Enter>";
        "<Enter>" = ":view<Enter>";
        "d" = ":choose -o y 'Move this message to Trash?' move Trash<Enter>";
        "D" = ":move Trash<Enter>";
        "a" = ":archive flat<Enter>";
        "A" = ":unmark -a<Enter>:mark -T<Enter>:archive flat<Enter>";
        "C" = ":compose<Enter>";
        "b" = ":bounce<space>";

        "rr" = ":reply -a<Enter>";
        "rq" = ":reply -aq<Enter>";
        "Rr" = ":reply<Enter>";
        "Rq" = ":reply -q<Enter>";

        "c" = ":cf<space>";
        "$" = ":term<space>";
        "!" = ":term<space>";
        "|" = ":pipe<space>";

        "/" = ":search<space>";
        "\\" = ":filter<space>";
        "<Esc>" = ":clear<Enter>";

        "s" = ":split<Enter>";
        "S" = ":vsplit<Enter>";

        "pl" = ":patch list<Enter>";
        "pa" = ":patch apply <Tab>";
        "pd" = ":patch drop <Tab>";
        "pb" = ":patch rebase<Enter>";
        "pt" = ":patch term<Enter>";
        "ps" = ":patch switch <Tab>";
      };
      "messages:folder=Drafts" = {
        "<Enter>" = ":recall<Enter>";
      };
      "messages:folder=Trash" = {
        "d" = ":choose -o y 'Permanently delete this message?' delete-message<Enter>";
        "D" = ":delete<Enter>";
      };
      "messages:folder=Archive/d+/.\*" = {
        gi = ":cf Inbox<Enter>";
      };
      "messages:account=unified" = {
        "rr" = ":reply -a -A ${accountFromFilename}<Enter>";
        "rq" = ":reply -aq -A ${accountFromFilename}<Enter>";
        "Rr" = ":reply -A ${accountFromFilename}<Enter>";
        "Rq" = ":reply -q -A ${accountFromFilename}<Enter>";
        "f" = ":forward -A ${accountFromFilename}<Enter>";
        "C" = ":echo Use Cp (personal) or Cw (work) from unified search.<Enter>";
        "Cp" = ":switch-account personal<Enter>:compose<Enter>";
        "Cw" = ":switch-account work<Enter>:compose<Enter>";
        "a" = ":echo Switch to the source account before archiving.<Enter>";
        "A" = ":echo Switch to the source account before archiving.<Enter>";
        "d" = ":echo Switch to the source account before deleting.<Enter>";
        "D" = ":echo Switch to the source account before deleting.<Enter>";
      };

      view = {
        "/" = ":toggle-key-passthrough<Enter>/";
        "q" = ":close<Enter>";
        "O" = ":open<Enter>";
        "o" = ":open<Enter>";
        "S" = ":save<space>";
        "|" = ":pipe<space>";
        "D" = ":move Trash<Enter>";
        "A" = ":archive flat<Enter>";

        "<C-y>" = ":copy-link <space>";
        "<C-l>" = ":open-link <space>";

        "f" = ":forward<Enter>";
        "rr" = ":reply -a<Enter>";
        "rq" = ":reply -aq<Enter>";
        "Rr" = ":reply<Enter>";
        "Rq" = ":reply -q<Enter>";

        "H" = ":toggle-headers<Enter>";
        "<C-e>" = ":prev-part<Enter>";
        "<C-n>" = ":next-part<Enter>";
        "J" = ":next<Enter>";
        "K" = ":prev<Enter>";
      };
      "view:account=unified" = {
        "rr" = ":reply -a -A ${accountFromFilename}<Enter>";
        "rq" = ":reply -aq -A ${accountFromFilename}<Enter>";
        "Rr" = ":reply -A ${accountFromFilename}<Enter>";
        "Rq" = ":reply -q -A ${accountFromFilename}<Enter>";
        "f" = ":forward -A ${accountFromFilename}<Enter>";
        "A" = ":echo Switch to the source account before archiving.<Enter>";
        "D" = ":echo Switch to the source account before deleting.<Enter>";
      };
      "view:folder=Trash" = {
        "D" = ":delete<Enter>";
      };
      "view::passthrough" = {
        "$noinherit" = true;
        "$ex" = "<C-x>";
        "<Esc>" = ":toggle-key-passthrough<Enter>";
      };
      compose = {
        "$noinherit" = "true";
        "$ex" = "<C-x>";
        "$complete" = "<C-o>";
        "<C-j>" = ":next-field<Enter>";
        "<C-k>" = ":prev-field<Enter>";
        "<C-Left>" = ":switch-account -p<Enter>";
        "<C-Right>" = ":switch-account -n<Enter>";
        "<tab>" = ":next-field<Enter>";
        "<backtab>" = ":prev-field<Enter>";
        "<C-PgUp>" = ":prev-tab<Enter>";
        "<C-PgDn>" = ":next-tab<Enter>";
      };
      "compose::editor" = {
        "$noinherit" = "true";
        "$ex" = "<C-x>";
        "<C-k>" = ":prev-field<Enter>";
        "<C-j>" = ":next-field<Enter>";
        "<C-p>" = ":prev-tab<Enter>";
        "<C-n>" = ":next-tab<Enter>";
      };
      "compose::editor:folder=aerc" = {
        y = ":send -t aerc";
      };
      "compose::review" = {
        "y" = ":send<Enter>";
        "n" = ":abort<Enter>";
        "s" = ":sign<Enter>";
        "x" = ":encrypt<Enter>";
        "v" = ":preview<Enter>";
        "p" = ":postpone<Enter>";
        "q" = ":choose -o d discard abort -o p postpone postpone<Enter>";
        "e" = ":edit<Enter>";
        "a" = ":attach<space>";
        "d" = ":detach<space>";
        "H" = ":multipart text/html<Enter>";
      };
      terminal = {
        "$noinherit" = "true";
        "$ex" = "<C-x>";
        "<C-p>" = ":prev-tab<Enter>";
        "<C-n>" = ":next-tab<Enter>";
      };
    };
    extraConfig = {
      general = {
        default-menu-cmd = "fzf --tmux";
        default-save-path = "~/.config/aerc/saved";
        pgp-provider = "gpg";
        term = "xterm-kitty";
        unsafe-accounts-conf = true;
      };

      ui = {
        sort = "-r date";
      };

      compose = {
        address-book-cmd = "${lib.getExe aercAddressBook} '%s'";
        file-picker-cmd = "yazi --chooser-file %f";
        reply-to-self = false;
        no-attachment-warning = "^[^>]*attach(ed|ment)";
        format-flowed = true;
      };

      multipart-converters = ''
        text/html=${lib.getExe pkgs.pandoc} -f markdown -t html --standalone
      '';

      filters = ''
        text/plain=fold -w $(tput cols) | colorize
        subject,~Git(hub|lab)=lolcat -f
        text/html=${lib.getExe pkgs.pandoc} -f html -t plain
        text/calendar=calendar
        message/delivery-status=colorize
        message/rfc822=colorize
        .filename,~.*\.csv=column -t --separator=","
      '';

      hooks = {
        mail-received = ''
          dunstify "[$AERC_ACCOUNT/$AERC_FOLDER] New mail from $AERC_FROM_NAME" "$AERC_SUBJECT"
        '';
      };
    };
  };
}
