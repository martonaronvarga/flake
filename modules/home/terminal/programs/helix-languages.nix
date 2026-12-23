{
  flakePath,
  hostName,
}: let
  host = "(builtins.getFlake \"${flakePath}\").nixosConfigurations.${hostName}";
in {
  language-server = {
    bash-language-server = {
      command = "bash-language-server";
      args = ["start"];
    };

    clangd = {
      command = "clangd";
      args = [
        "--background-index"
        "--background-index-priority=low"
        "--limit-results=50"
        "--completion-style=detailed"
        "--header-insertion=never"
        "-j=2"
      ];
    };
    julia = {
      command = "julia";
      timeout = 60;
      args = ["--startup-file=no" "--history-file=no" "--quiet" "-e" "using LanguageServer;" "runserver()"];
    };
    rust-analyzer = {
      command = "rust-analyzer";
      config.rust-analyzer = {
        "inlayHints.closingBraceHints.minLines" = 10;
        "inlayHints.closureReturnTypeHints.enable" = "with_block";
        "inlayHints.discriminantHints.enable" = "fieldless";
        files = {
          watcher = "server";
        };
        check = {
          command = "clippy";
        };
        checkOnSave.command = "clippy";
        procMacro.enable = true;
        lens = {
          references = true;
          methodReferences = true;
        };
        completion.autoimport.enable = true;
        experimental.procAttrMacros = true;
        cargo = {
          loadOutDirsFromCheck = true;
          features = "all";
        };
      };
    };

    typescript-language-server = {
      command = "typescript-language-server";
      args = ["--stdio"];
      config.hostInfo = "helix";
    };

    svelteserver = {
      command = "svelteserver";
      args = ["--stdio"];
    };

    pyright = {
      command = "pyright-langserver";
      args = ["--stdio"];
    };

    ruff = {
      command = "ruff";
      args = ["server"];
    };

    r-languageserver = {
      command = "R";
      args = ["--slave" "-e" "languageserver::run()"];
    };

    nixd = {
      command = "nixd";
      config.nixd = {
        nixpkgs.expr = ''
          ${host}.pkgs
        '';
        formatting.command = ["alejandra"];
        options = {
          nixos.expr = ''
            ${host}.options
          '';
          home-manager.expr = ''
            ${host}.options.home-manager.users.type.getSubOptions []
          '';
        };
      };
    };

    marksman = {
      command = "marksman";
      args = ["server"];
    };

    texlab = {
      command = "texlab";
      config = {
        texlab = {
          chktex = {
            onOpenAndSave = true;
            onEdit = true;
          };
          forwardSearch = {
            executable = "zathura";
            args = ["--synctex-forward" "%l:%c:%f" "%p"];
          };
          build = {
            auxDirectory = "build";
            logDirectory = "build";
            pdfDirectory = "build";
            forwardSearchAfter = true;
            onSave = true;
            executable = "tectonic";
            args = [
              "-X"
              "compile"
              "--synctex"
              "--keep-logs"
              "--keep-intermediates"
              "--outdir=build"
              "%f"
            ];
          };
        };
      };
    };

    tailwindcss-ls = {
      command = "tailwindcss-language-server";
      args = ["--stdio"];
    };
  };

  language = [
    {
      name = "bash";
      scope = "source.bash";
      injection-regex = "(shell|bash|zsh|sh)";
      file-types = [
        "sh"
        "bash"
        "zsh"
        "zshenv"
        "zshrc"
        "Renviron"
        {glob = ".Renviron";}
      ];
      shebangs = ["sh" "bash" "zsh"];
      comment-token = "#";
      language-servers = ["bash-language-server"];
      indent = {
        tab-width = 2;
        unit = "  ";
      };
      formatter = {
        command = "shfmt";
        args = ["-i" "4" "-s" "-ci" "-sr"];
      };
    }
    {
      name = "rust";
      scope = "source.rust";
      injection-regex = "rs|rust";
      file-types = ["rs"];
      roots = ["Cargo.toml" "Cargo.lock"];
      shebangs = ["rust-script" "cargo"];
      auto-format = true;
      comment-tokens = ["//" "///" "//!"];
      block-comment-tokens = [
        {
          start = "/*";
          end = "*/";
        }
        {
          start = "/**";
          end = "*/";
        }
        {
          start = "/*!";
          end = "*/";
        }
      ];
      formatter = {
        command = "rustfmt";
      };
      language-servers = ["rust-analyzer"];
      indent = {
        tab-width = 4;
        unit = "    ";
      };
      persistent-diagnostic-sources = ["rustc" "clippy"];
    }

    {
      name = "cpp";
      scope = "source.cpp";
      injection-regex = "cpp";
      file-types = ["cc" "hh" "c++" "cpp" "hpp" "h" "ipp" "cxx" "hxx" "ixx" "txx" "ino" "C" "H" "cu" "cuh" "cppm" "h++" "ii" "inl" {glob = ".hpp.in";} {glob = ".h.in";}];
      comment-token = "//";
      block-comment-tokens = {
        start = "/*";
        end = "*/";
      };
      language-servers = ["clangd"];
      indent = {
        tab-width = 2;
        unit = "  ";
      };
    }

    {
      name = "python";
      scope = "source.python";
      injection-regex = "py(thon)?";
      file-types = ["py" "pyi" "py3" "pyw" "ptl" "rpy" "cpy" "ipy" "pyt" {glob = ".python_history";} {glob = ".pythonstartup";} {glob = ".pythonrc";} {glob = "*SConstruct";} {glob = "*SConscript";} {glob = "*sconstruct";}];
      shebangs = ["python" "uv"];
      roots = ["pyproject.toml" "setup.py" "poetry.lock" "pyrightconfig.json"];
      comment-token = "#";
      auto-format = true;
      language-servers = ["pyright" "ruff"];
      indent = {
        tab-width = 4;
        unit = "    ";
      };
    }

    {
      name = "r";
      scope = "source.r";
      injection-regex = "(r|R)";
      file-types = ["r" "R" {glob = ".Rprofile";} {glob = "Rprofile.site";} {glob = ".RHistory";}];
      shebangs = ["r" "R"];
      comment-tokens = ["#" "#'"];
      indent = {
        tab-width = 2;
        unit = "  ";
      };
      auto-format = true;
      language-servers = ["r-languageserver"];
    }

    {
      name = "rmarkdown";
      scope = "source.rmd";
      language-id = "rmd";
      injection-regex = "(r|R)md";
      file-types = ["rmd" "Rmd"];
      indent = {
        tab-width = 2;
        unit = "  ";
      };
      grammar = "markdown";
      block-comment-tokens = {
        start = "<!--";
        end = "-->";
      };
      language-servers = ["r-languageserver"];
    }

    {
      name = "nix";
      scope = "source.nix";
      injection-regex = "nix";
      file-types = ["nix"];
      shebangs = [];
      comment-token = "#";
      block-comment-tokens = {
        start = "/*";
        end = "*/";
      };
      auto-format = true;
      formatter = {
        command = "alejandra";
        args = ["-"];
      };
      language-servers = ["nixd"];
      indent = {
        tab-width = 2;
        unit = "  ";
      };
    }

    {
      name = "markdown";
      scope = "source.md";
      injection-regex = "md|markdown";
      file-types = ["md" "livemd" "markdown" "mdx" "mkd" "mkdn" "mdwn" "mdown"];
      roots = [".marksman.toml"];
      soft-wrap = {
        enable = true;
        wrap-at-text-width = true;
        max-wrap = 80;
      };
      language-servers = ["marksman"];
      comment-tokens = ["-" "+" "*" "1." ">" "- [ ]"];
      block-comment-tokens = {
        start = "<!--";
        end = "-->";
      };
      indent = {
        tab-width = 2;
        unit = "  ";
      };
    }

    {
      name = "latex";
      scope = "source.tex";
      injection-regex = "tex";
      file-types = ["tex" "sty" "cls" "Rd" "bbx" "cbx"];
      comment-token = "%";
      language-servers = ["texlab"];
      indent = {
        tab-width = 4;
        unit = "\t";
      };
    }

    {
      name = "bibtex";
      scope = "source.bib";
      injection-regex = "bib";
      file-types = ["bib"];
      comment-token = "%";
      language-servers = ["texlab"];
      indent = {
        tab-width = 4;
        unit = "\t";
      };
      auto-format = true;
      formatter = {
        command = "bibtex-tidy";
        args = ["-" "--curly" "--drop-all-caps" "--remove-empty-fields" "--sort-fields" "--sort=year,author,id" "--strip-enclosing-braces" "--trailing-commas"];
      };
    }

    {
      name = "julia";
      scope = "source.julia";
      injection-regex = "julia";
      file-types = ["jl"];
      shebangs = ["julia"];
      roots = ["Manifest.toml" "Project.toml"];
      comment-token = "#";
      block-comment-tokens = {
        start = "#=";
        end = "=#";
      };
      language-servers = ["julia"];
      indent = {
        tab-width = 4;
        unit = "    ";
      };
    }

    {
      name = "typescript";
      scope = "source.ts";
      injection-regex = "(ts|typescript)";
      language-id = "typescript";
      file-types = ["ts" "mts" "cts"];
      shebangs = ["deno" "bun" "ts-node"];
      roots = ["package.json" "tsconfig.json"];
      comment-token = "//";
      block-comment-tokens = {
        start = "/*";
        end = "*/";
      };
      language-servers = ["typescript-language-server"];
      indent = {
        tab-width = 2;
        unit = "  ";
      };
    }

    {
      name = "svelte";
      scope = "source.svelte";
      injection-regex = "svelte";
      file-types = ["svelte"];
      indent = {
        tab-width = 2;
        unit = "  ";
      };
      comment-token = "//";
      block-comment-tokens = {
        start = "/*";
        end = "*/";
      };
      language-servers = ["svelteserver"];
    }
  ];
}
