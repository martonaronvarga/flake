{lib, ...}: {
  imports = [
    ./accounts.nix
    ./credentials.nix
    ./synchronization.nix
    ./submission.nix
    ./indexing.nix
    ./aerc.nix
  ];

  options.accounts.email.accounts = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule {
      options.automaticSync = lib.mkEnableOption "background synchronization, credential checks and aerc polling for this account";
    });
  };
}
