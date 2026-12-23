{
  inventory,
  lib,
  config,
  ...
}: let
  inherit (inventory) mail;
  folders = {
    inbox = "INBOX";
    sent = "Sent";
    drafts = "Drafts";
    trash = "Trash";
  };
  localFolders =
    folders
    // {
      spam = "Spam";
      junk = "Junk";
      archive = "Archive";
    };
  channels = lib.mapAttrs (folder: farPattern: {
    inherit farPattern;
    nearPattern = localFolders.${folder};
    extraConfig = {
      CopyArrivalDate = true;
      Create = "Near";
      Expunge = "Near";
      Remove = "None";
      Sync = "Pull";
      SyncState = "*";
    };
  });

  mkAccount = name: {
    address,
    auth,
    smtpAuth,
    fast,
    slow,
    settings,
  }:
    {
      inherit address folders;
      realName = "Marton A. Varga";
      userName = address;
      mbsync = {
        enable = true;
        create = "maildir";
        remove = "none";
        expunge = "none";
        groups = {
          "${name}-fast".channels = channels fast;
          "${name}-slow".channels = channels slow;
        };
        extraConfig.account.AuthMechs = auth;
      };
      imapnotify = {
        enable = config.accounts.email.accounts.${name}.automaticSync;
        boxes = [folders.inbox];
        extraArgs = ["-wait" "5"];
        extraConfig = lib.optionalAttrs (auth == "XOAUTH2") {xoAuth2 = true;};
      };
      msmtp = {
        enable = true;
        extraConfig.auth = smtpAuth;
      };
      notmuch.enable = true;
    }
    // settings;
in {
  accounts.email = {
    maildirBasePath = ".mail";
    accounts = lib.mapAttrs mkAccount {
      personal = {
        address = mail.sender;
        auth = "XOAUTH2";
        smtpAuth = "oauthbearer";
        fast = {
          inbox = "INBOX";
          drafts = "[Gmail]/Drafts";
        };
        slow = {
          sent = "[Gmail]/Sent Mail";
          spam = "[Gmail]/Spam";
          trash = "[Gmail]/Bin";
          archive = "[Gmail]/All Mail";
        };
        settings = {
          primary = true;
          flavor = "gmail.com";
          inherit (mail) aliases;
          automaticSync = lib.mkDefault true;
        };
      };

      work = {
        address = "varga.marton.aron@ttk.hu";
        auth = "PLAIN";
        smtpAuth = "login";
        fast = {inherit (localFolders) inbox drafts;};
        slow = {inherit (localFolders) sent trash junk archive;};
        # Keep legacy TTK polling opt-in until Exchange Online access is resolved.
        settings = {
          imap = {
            host = "imap.ttk.hu";
            port = 993;
            authentication = "plain";
            tls.enable = true;
          };
          smtp = {
            host = "smtp.ttk.hu";
            port = 465;
            authentication = "login";
            tls.enable = true;
          };
        };
      };
    };
  };
}
