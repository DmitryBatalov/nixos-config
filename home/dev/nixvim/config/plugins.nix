{pkgs, ...}: let
  # nixpkgs wraps fsautocomplete with LD_LIBRARY_PATH=<icu4c>/lib and derives
  # DOTNET_ROOT from `which dotnet`. When a project's devShell pins an older
  # nixpkgs than this config, the `dotnet` child processes Ionide.ProjInfo
  # spawns inherit that LD_LIBRARY_PATH and then fail to load libcoreclr with
  # `GLIBC_ABI_GNU2_TLS' not found (required by .../libicuuc.so)`, taking the
  # whole server down on startup. Keep the DOTNET_ROOT discovery, drop the
  # LD_LIBRARY_PATH injection, and let FSAC's own apphost RUNPATH supply ICU.
  fsautocomplete-cmd = let
    # Must match FSAC's target framework (net10.0 since 0.87), or the
    # fallback DOTNET_ROOT below has no runtime it can start on.
    sdk = pkgs.dotnetCorePackages.sdk_10_0;
  in
    pkgs.writeShellScript "fsautocomplete-cmd" ''
      if dotnet=$(command -v dotnet) \
        && dotnet=$(${pkgs.coreutils}/bin/realpath "$dotnet") \
        && DOTNET_ROOT=$(${pkgs.coreutils}/bin/dirname "$dotnet"); then
        export DOTNET_ROOT
      else
        export DOTNET_ROOT=${sdk}/share/dotnet
      fi
      # Keep upstream's other guarantee: *some* `dotnet` on PATH. Fantomas.Client
      # starts `dotnet tool list` by bare name, which resolves via PATH only.
      export PATH=$PATH:${sdk}/bin

      # Trial switch: `FSHARP_LSP=ranvier nvim` starts ranvierautocomplete
      # (https://github.com/ranvier-org/ranvier-fsharp) in place of FSAC.
      # It is not in nixpkgs, so it comes from the dotnet global tool store:
      #   dotnet tool install -g Ranvier.AutoComplete
      # It needs a .NET 10 runtime under DOTNET_ROOT, i.e. a project whose
      # devShell provides the .NET 10 SDK. Neovim still names the client
      # `fsautocomplete`, so the solution picker and handlers keep working.
      ranvier="$HOME/.dotnet/tools/ranvierautocomplete"
      if [ "$FSHARP_LSP" = ranvier ]; then
        if [ -x "$ranvier" ]; then
          exec "$ranvier" "$@"
        fi
        echo "FSHARP_LSP=ranvier, but $ranvier is missing; starting fsautocomplete" >&2
      fi

      exec ${pkgs.fsautocomplete}/lib/fsautocomplete/fsautocomplete "$@"
    '';

  # Not in nixpkgs. The server lives in the Quint repo next to the VS Code
  # extension. It bundles the Quint core from npm one release behind the repo
  # tag (server 0.19 in v0.32.0 had core 0.31, which lacks `leadsTo`), so pin
  # the tag here instead of following nixvim's `pkgs.quint`.
  quint-language-server = let
    src = pkgs.fetchFromGitHub {
      owner = "quint-co";
      repo = "quint";
      tag = "v0.35.0";
      hash = "sha256-JUddMFMHoCHRcADCbGKNLz5FdfNpNVm8B9vx1UgNJaI=";
    };
  in
    pkgs.buildNpmPackage {
      pname = "quint-language-server";
      version = "0.21.0";
      inherit src;
      sourceRoot = "${src.name}/vscode/quint-vscode/server";
      npmDepsHash = "sha256-/mAjoA/OSbyQx2xYcODnQbDxB3FP/o5wIxAl9uTYdMs=";
      npmBuildScript = "compile";
      # Upstream resolves this type-only import through the extension's parent
      # node_modules; vscode-languageserver exports the same type.
      postPatch = ''
        substituteInPlace src/complete.ts \
          --replace-fail "from 'vscode-languageclient'" "from 'vscode-languageserver'"
      '';
      meta.mainProgram = "quint-language-server";
    };
in {
  filetype.extension.qnt = "quint";

  # nvim-lspconfig has no Quint config, so define the server here.
  lsp.servers.quint = {
    enable = true;
    package = quint-language-server;
    config = {
      cmd = ["quint-language-server" "--stdio"];
      filetypes = ["quint"];
      root_markers = [".git"];
    };
  };

  extraPackages = with pkgs; [
    tlaplus-toolbox
    alloy
    prettier
    alejandra
    stylua
    imagemagick # required by snacks.image for non-PNG conversion
    imv # external image viewer (bound to <leader>iv)
  ];

  plugins = {
    # File type icons for various plugins
    web-devicons.enable = true;

    # snacks.nvim — only the image module is enabled.
    # Inline image preview via Kitty graphics protocol (works in kitty/ghostty/wezterm).
    snacks = {
      enable = true;
      settings.image.enabled = true;
    };

    # Automatically detects and sets indentation settings
    guess-indent.enable = true;

    # Database client UI (:DBUI)
    vim-dadbod-ui.enable = true;
    vim-dadbod-completion.enable = true;

    # Git UI inside Neovim (<leader>lg)
    lazygit.enable = true;

    # Side-by-side git diff viewer (:DiffviewOpen, :DiffviewFileHistory)
    diffview.enable = true;

    # Git change indicators in the sign column + inline hunk operations
    gitsigns.enable = true;

    # REPL manager — send code to dotnet fsi, python, etc.
    iron = {
      enable = true;
      settings = {
        config = {
          repl_definition = {
            fsharp = {
              command.__raw = ''{ "dotnet", "fsi" }'';
              format.__raw = ''
                function(lines)
                  local result = vim.deepcopy(lines)
                  table.insert(result, ";;")
                  result[#result] = result[#result] .. "\r"
                  return result
                end
              '';
            };
          };
          repl_open_cmd.__raw = ''require("iron.view").split.vertical.botright(0.4)'';
        };
        keymaps = {
          visual_send = "<leader>rc";
          exit = "<leader>rq";
        };
      };
    };

    # Displays LSP progress notifications in the bottom right corner
    fidget = {
      enable = true;
      settings = {
        progress.display.render_limit = 3;
        notification.window.max_height = 3;
        # Title the progress group with the name the server reported in
        # `initialize`, not the client name. The F# client is always called
        # `fsautocomplete`, but FSHARP_LSP=ranvier runs ranvierautocomplete
        # behind it, and the title should say which one is working.
        progress.notification_group.__raw = ''
          function(msg)
            local client = msg.lsp_client
            local info = client.server_info
            if info and info.name then
              return info.name
            end
            return client.name
          end
        '';
        # Same key as above, so the group is cleared when the server detaches.
        progress.clear_on_detach.__raw = ''
          function(client_id)
            local client = vim.lsp.get_client_by_id(client_id)
            if not client then
              return nil
            end
            local info = client.server_info
            if info and info.name then
              return info.name
            end
            return client.name
          end
        '';
      };
    };

    # Live markdown preview in browser (:MarkdownPreview) — fallback for
    # complex renders (mermaid, big tables). Default view is render-markdown below.
    markdown-preview = {
      enable = true;
      settings = {
        plantuml_url = "http://www.plantuml.com/plantuml/svg/";
      };
    };

    # In-buffer markdown rendering (no browser) — headings, code blocks,
    # tables, bullets, checkboxes drawn inline via treesitter. The line under
    # the cursor shows raw markdown so you can still edit. Inline images render
    # via the snacks.image module enabled above. Toggle with :RenderMarkdown toggle.
    render-markdown = {
      enable = true;
      settings = {
        anti_conceal.enabled = true;
      };
    };

    # Autoformat on save
    conform-nvim = {
      enable = true;
      settings = {
        format_on_save.__raw = ''
          function(bufnr)
            if vim.bo[bufnr].filetype == 'fsharp' then
              return nil
            end
            return {
              timeout_ms = 500,
              lsp_format = "fallback",
            }
          end
        '';
        formatters_by_ft = {
          nix = ["alejandra"];
          lua = ["stylua"];
          markdown = ["prettier"];
          javascript = ["prettier"];
          typescript = ["prettier"];
          javascriptreact = ["prettier"];
          typescriptreact = ["prettier"];
        };
      };
    };

    # Syntax highlighting and code parsing
    treesitter = {
      enable = true;
      settings.highlight.enable = true;
      grammarPackages = with pkgs.vimPlugins.nvim-treesitter.builtGrammars; [
        nix
        lua
        fsharp
        tlaplus
        typst
        # Not an nvim-treesitter language; nixpkgs' grammar ships its own queries.
        pkgs.tree-sitter-grammars.tree-sitter-quint
        markdown
        yaml
        json
        javascript
        typescript
        tsx
      ];
    };

    # Live Typst preview in browser
    typst-preview = {
      enable = true;
    };

    # Status line
    lualine = {
      enable = true;
      settings = {
        options = {
          theme = "gruvbox";
          component_separators = {
            left = "|";
            right = "|";
          };
          section_separators = {
            left = "";
            right = "";
          };
        };
        sections = {
          lualine_a = ["mode"];
          lualine_b = [
            "branch"
            "diff"
            "diagnostics"
          ];
          lualine_c = ["filename"];
          lualine_x = [
            "encoding"
            "fileformat"
            "filetype"
          ];
          lualine_y = ["progress"];
          lualine_z = ["location"];
        };
      };
    };

    # Useful plugin to show you pending keybinds.
    # https://nix-community.github.io/nixvim/plugins/which-key/index.html
    which-key = {
      enable = true;
      # Document existing key chains
      settings = {
        # delay between pressing a key and opening which-key (milliseconds)
        # this setting is independent of vim.opt.timeoutlen
        delay = 300;
        spec = [
          {
            __unkeyed-1 = "<leader>s";
            group = "[S]earch";
          }
          {
            __unkeyed-1 = "<leader>t";
            group = "[T]oggle";
          }
          {
            __unkeyed-1 = "<leader>d";
            group = "[D]ocument";
          }
          {
            __unkeyed-1 = "<leader>w";
            group = "[W]orkspace";
          }
          {
            __unkeyed-1 = "<leader>l";
            group = "[L]SP";
          }
          {
            __unkeyed-1 = "<leader>r";
            group = "[R]EPL";
          }
          {
            __unkeyed-1 = "<leader>g";
            group = "[G]it";
          }
          {
            __unkeyed-1 = "<leader>h";
            group = "Git [H]unk";
            mode = [
              "n"
              "v"
              "o"
              "x"
            ];
          }
        ];
      };
    };

    telescope = {
      # Telescope is a fuzzy finder that comes with a lot of different things that
      # it can fuzzy find! It's more than just a "file finder", it can search
      # many different aspects of Neovim, your workspace, LSP, and more!
      #
      # The easiest way to use Telescope, is to start by doing something like:
      #  :Telescope help_tags
      #
      # After running this command, a window will open up and you're able to
      # type in the prompt window. You'll see a list of `help_tags` options and
      # a corresponding preview of the help.
      #
      # Two important keymaps to use while in Telescope are:
      #  - Insert mode: <c-/>
      #  - Normal mode: ?
      #
      # This opens a window that shows you all of the keymaps for the current
      # Telescope picker. This is really useful to discover what Telescope can
      # do as well as how to actually do it!
      #
      # [[ Configure Telescope ]]
      # See `:help telescope` and `:help telescope.setup()`
      enable = true;

      # Enable Telescope extensions
      extensions = {
        # https://github.com/nvim-telescope/telescope-fzf-native.nvim
        fzf-native.enable = true;
        # https://github.com/nvim-telescope/telescope-ui-select.nvim
        ui-select.enable = true;
      };

      # You can put your default mappings / updates / etc. in here
      #  See `:help telescope.builtin`
      keymaps = {
        "<leader>sh" = {
          mode = "n";
          action = "help_tags";
          options = {
            desc = "[S]earch [H]elp";
          };
        };
        "<leader>sk" = {
          mode = "n";
          action = "keymaps";
          options = {
            desc = "[S]earch [K]eymaps";
          };
        };
        "<leader>sw" = {
          mode = "n";
          action = "grep_string";
          options = {
            desc = "[S]earch current [W]ord";
          };
        };
        "<leader>ss" = {
          mode = "n";
          action = "builtin";
          options = {
            desc = "[S]earch [S]elect Telescope";
          };
        };
        "<leader>sd" = {
          mode = "n";
          action = "diagnostics";
          options = {
            desc = "[S]earch [D]iagnostics";
          };
        };
        "<leader>sr" = {
          mode = "n";
          action = "resume";
          options = {
            desc = "[S]earch [R]esume";
          };
        };
        "<leader>s." = {
          mode = "n";
          action = "oldfiles";
          options = {
            desc = "[S]earch Recent Files ('.' for repeat)";
          };
        };
        "<leader><leader>" = {
          mode = "n";
          action = "buffers";
          options = {
            desc = "[ ] Find existing buffers";
          };
        };
      };
      settings = {
        extensions.__raw = "{ ['ui-select'] = { require('telescope.themes').get_dropdown() } }";
      };
    };

    # Language Server Protocol support for code intelligence
    lsp = {
      enable = true;
      keymaps = {
        lspBuf = {
          gd = {
            action = "definition";
            desc = "[G]oto [D]efinition";
          };
          gr = {
            action = "references";
            desc = "[G]oto [R]eferences";
          };
          gI = {
            action = "implementation";
            desc = "[G]oto [I]mplementation";
          };
          gD = {
            action = "declaration";
            desc = "[G]oto [D]eclaration";
          };
          K = {
            action = "hover";
            desc = "Hover Documentation";
          };
          "<leader>rn" = {
            action = "rename";
            desc = "[R]e[n]ame";
          };
          "<leader>ca" = {
            action = "code_action";
            desc = "[C]ode [A]ction";
          };
          "<leader>D" = {
            action = "type_definition";
            desc = "Type [D]efinition";
          };
          "<C-s>" = {
            action = "signature_help";
            desc = "Signature Help";
          };
          "<leader>li" = {
            action = "incoming_calls";
            desc = "[L]SP [I]ncoming calls";
          };
          "<leader>lo" = {
            action = "outgoing_calls";
            desc = "[L]SP [O]utgoing calls";
          };
        };
        # Jump and show the message in a float, as the deprecated goto_prev and
        # goto_next did; jump() alone only moves the cursor.
        extra = let
          jump = count: ''
            function()
              vim.diagnostic.jump({
                count = ${toString count},
                on_jump = function(_, bufnr)
                  vim.diagnostic.open_float({ bufnr = bufnr, scope = "cursor", focus = false })
                end,
              })
            end
          '';
        in [
          {
            key = "[d";
            action.__raw = jump (-1);
            options.desc = "Previous [D]iagnostic";
          }
          {
            key = "]d";
            action.__raw = jump 1;
            options.desc = "Next [D]iagnostic";
          }
        ];
        diagnostic = {
          "<leader>ld" = {
            action = "open_float";
            desc = "[L]SP [D]iagnostic Float";
          };
          "<leader>q" = {
            action = "setloclist";
            desc = "Diagnostics to Location List";
          };
        };
      };
      servers = {
        # Nix lsp
        nil_ls = {
          enable = true;
        };

        # F# lsp
        fsautocomplete = {
          enable = true;
          cmd = [
            "${fsautocomplete-cmd}"
            "--adaptive-lsp-server-enabled"
          ];
          onAttach.function = ''
            -- Disable semantic tokens; they trigger a retry storm that hangs
            -- nvim on F# projects targeting non-.NET-8 frameworks (net6, net10).
            client.server_capabilities.semanticTokensProvider = nil
          '';
        };

        # Typst lsp
        tinymist.enable = true;

        # Lua lsp
        lua_ls = {
          enable = true;
          settings = {
            completion = {
              callSnippet = "Replace";
            };
          };
        };

        # TypeScript/JavaScript lsp
        ts_ls.enable = true;

        # YAML lsp (with OpenAPI/Swagger schema support)
        yamlls = {
          enable = true;
          settings = {
            yaml = {
              schemas = {
                "https://raw.githubusercontent.com/OAI/OpenAPI-Specification/main/schemas/v3.0/schema.json" = [
                  "openapi*.yaml"
                  "openapi*.yml"
                  "swagger*.yaml"
                  "swagger*.yml"
                ];
                "https://raw.githubusercontent.com/OAI/OpenAPI-Specification/main/schemas/v3.1/schema.json" = [
                  "*.openapi.yaml"
                  "*.openapi.yml"
                ];
              };
              validate = true;
              completion = true;
              hover = true;
            };
          };
        };
      };
    };
  };
}
