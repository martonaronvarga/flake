{pkgs, ...}: let
  notmuchQueryMap = pkgs.writeText "aerc-notmuch-query-map" ''
    inbox=tag:inbox
    unread=tag:unread
    flagged=tag:flagged
    work=path:work/**
    recent=date:7d..
  '';
in {
  programs.aerc.extraAccounts.unified.query-map = toString notmuchQueryMap;
  xdg.configFile."aerc/notmuch-query-map".source = notmuchQueryMap;
  programs.notmuch = {
    enable = true;
    settings = {
      new.tags = ["new"];
      maildir.synchronize_flags = true;
      search.exclude_tags = ["deleted" "spam"];
    };
    hooks.postNew = ''
      notmuch tag +inbox -- 'path:personal/INBOX/** or path:work/INBOX/**'
      notmuch tag -inbox -- 'tag:inbox and not path:personal/INBOX/** and not path:work/INBOX/**'
      notmuch tag +sent -- 'path:personal/Sent/** or path:work/Sent/**'
      notmuch tag -sent -- 'tag:sent and not path:personal/Sent/** and not path:work/Sent/**'
      notmuch tag +draft -- 'path:personal/Drafts/** or path:work/Drafts/**'
      notmuch tag -draft -- 'tag:draft and not path:personal/Drafts/** and not path:work/Drafts/**'
      notmuch tag +deleted -- 'path:personal/Trash/** or path:work/Trash/**'
      notmuch tag -deleted -- 'tag:deleted and not path:personal/Trash/** and not path:work/Trash/**'
      notmuch tag +spam -- 'path:personal/Spam/** or path:work/Junk/**'
      notmuch tag -spam -- 'tag:spam and not path:personal/Spam/** and not path:work/Junk/**'
      notmuch tag -new -- tag:new
    '';
  };
}
