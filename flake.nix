{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    lanzaboote = {
      url = "github:nix-community/lanzaboote/v1.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { nixpkgs, nixpkgs-unstable, home-manager, lanzaboote, nixos-wsl, ... }: let
    nixSettings = {
      experimental-features = [ "nix-command" "flakes" "ca-derivations" ];
      cores = 8;
      max-jobs = 16;
    };

    overlays = [
      (final: prev: let
        unstable = import nixpkgs-unstable {
          inherit (prev.stdenv.hostPlatform) system;
          inherit (prev) config;
        };
      in {
        inherit (unstable) antigravity-cli claude-code discord firefox; # packages to get from nixpkgs-unstable
        vimPlugins = prev.vimPlugins // {
          # Temporary fork with https://github.com/esmuellert/codediff.nvim/pull/622
          # plus fix/lua-error-for-untracked-dir-simlinks
          codediff-nvim = unstable.vimPlugins.codediff-nvim.overrideAttrs {
            version = "4.2.2-pr622";
            src = prev.fetchFromGitHub {
              owner = "jeremiahkellick";
              repo = "codediff.nvim";
              rev = "a5ab5bbf22d1dfed3e84bd6c6df937b1594488a1";
              hash = "sha256-d8RnXRUtVYKGzCDgdAHjKofPnDRs7tOl54GzT8LwgXU=";
            };
          };
        };
      })
    ];

    treesitterPlugins = p: with p; [ c cpp lua objc query vim vimdoc ];

    nvimPlugins = pkgs: p: with p; [
      (pkgs.vimUtils.buildVimPlugin {
        name = "jkellick-one-dark-vim";
        src = pkgs.fetchFromGitHub {
          owner = "jeremiahkellick";
          repo = "jkellick-one-dark-vim";
          rev = "77870cb75044fa22d0f2e030c1e494dd50b58bc4";
          hash = "sha256-xGcD7sp8guLHmYyuTnHlQGoKfgEx/ww0TqVRcernYKY=";
        };
      })
      blink-cmp
      codediff-nvim
      fzf-lua
      gitsigns-nvim
      luasnip
      nvim-lspconfig
      nvim-treesitter
      nvim-treesitter-textobjects
      undotree
      vim-repeat
      vim-sleuth
      vim-surround
      vim-tmux-navigator
      vim-unimpaired
    ];

    home = { pkgs, lib, ... }: let
      passwordsSync = pkgs.writeShellScript "passwords-sync" ''
        set -euo pipefail
        args=(
          googledrive: "$HOME" --include "/passwords.kdbx" --resilient --recover --max-lock 2m
          --conflict-resolve newer --verbose --force
        )
        if [ ! -e "$HOME/passwords.kdbx" ]; then
          args=(--resync "''${args[@]}")
        fi
        exec ${pkgs.rclone}/bin/rclone bisync "''${args[@]}"
      '';
    in {
      home.stateVersion = "26.05";

      nix.package = lib.mkDefault pkgs.nix;
      nix.settings = lib.mapAttrs (_: lib.mkDefault) nixSettings;

      home.packages = with pkgs; [
        alacritty
        antigravity-cli
        clang-tools
        claude-code
        fzf
        gdb
        git
        pkgs.home-manager
        keepassxc
        libqalculate
        ripgrep
        tcpdump
        tmux
      ];

      programs.bash = {
        enable = true;
        bashrcExtra = builtins.readFile ./files/.bashrc;
        profileExtra = builtins.readFile ./files/.profile;
        historySize = null;
        historyFileSize = null;
        shellOptions = [];
        enableCompletion = false;
      };

      home.file = {
        ".alacritty.toml".source = ./files/.alacritty.toml;
        ".clang-format".source = ./files/.clang-format;
        ".clangd".source = ./files/.clangd;
        ".git-completion.bash".source = ./files/.git-completion.bash;
        ".git-prompt.sh".source = ./files/.git-prompt.sh;
        ".gitconfig".source = ./files/.gitconfig;
        ".gitignore".source = ./files/.gitignore;
        ".tmux.conf".source = ./files/.tmux.conf;
        ".tmux-linux.conf".source = ./files/.tmux-linux.conf;
        ".tmux-macos.conf".source = ./files/.tmux-macos.conf;
        ".zprofile".source = ./files/.zprofile;
      };

      programs.neovim = {
        enable = true;
        defaultEditor = true;
        initLua = builtins.readFile ./files/init.lua;
        plugins = nvimPlugins pkgs (pkgs.vimPlugins // {
          nvim-treesitter = pkgs.vimPlugins.nvim-treesitter.withPlugins treesitterPlugins;
        });
      };

      programs.ssh = {
        enable = true;
        enableDefaultConfig = false;
        includes = [ "~/.ssh/sceye_config" ];
        settings."*".AddKeysToAgent = "yes";
      };

      # Synchronize passwords.kdbx
      programs.rclone = {
        enable = true;
        remotes.googledrive.config = { type = "drive"; scope = "drive"; };
      };
      systemd.user.services.passwordssync = {
        Unit = { Requires = [ "rclone-config.service" ]; After = [ "rclone-config.service" ]; };
        Service = {
          Type = "oneshot";
          EnvironmentFile = "%h/.secrets.env";
          ExecStart = "${passwordsSync}";
        };
      };
      systemd.user.timers.passwordssync = {
        Timer = { OnStartupSec = "1min"; OnUnitActiveSec = "5min"; };
        Install.WantedBy = [ "timers.target" ];
      };
      # macOS equivalent
      launchd.agents.passwordssync = {
        enable = true;
        config = {
          ProgramArguments = [
            "/bin/sh" "-c"
            ''set -a; . "$HOME/.secrets.env"; set +a; exec ${passwordsSync}''
          ];
          RunAtLoad = true;
          StartInterval = 300;
        };
      };
    };

    nixosBase = { pkgs, ... }: {
      imports = [
        home-manager.nixosModules.home-manager
      ];

      nix.settings = nixSettings;

      nixpkgs.config.allowUnfree = true;
      nixpkgs.overlays = overlays;

      networking.networkmanager.enable = true;
      networking.firewall.extraCommands = ''
        iptables -w -A nixos-fw -p udp -d 239.192.104.0/24 -j nixos-fw-accept
      '';

      time.timeZone = "America/Denver";
      i18n.defaultLocale = "en_US.UTF-8";
      i18n.extraLocaleSettings = {
        LC_ADDRESS = "en_US.UTF-8";
        LC_IDENTIFICATION = "en_US.UTF-8";
        LC_MEASUREMENT = "en_US.UTF-8";
        LC_MONETARY = "en_US.UTF-8";
        LC_NAME = "en_US.UTF-8";
        LC_NUMERIC = "en_US.UTF-8";
        LC_PAPER = "en_US.UTF-8";
        LC_TELEPHONE = "en_US.UTF-8";
        LC_TIME = "en_US.UTF-8";
      };
      users.users."jeremiah" = {
        isNormalUser = true;
        description = "Jeremiah";
        extraGroups = [ "networkmanager" "wheel" ];
        packages = with pkgs; [
          # packages for only this user
        ];
      };
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        backupFileExtension = "backup";
        users.jeremiah = {
          imports = [ home ];
          services.ssh-agent.enable = true;
          systemd.user.sessionVariables.SSH_AUTH_SOCK = "\${XDG_RUNTIME_DIR}/ssh-agent";
        };
      };
    };

    nixosGraphical = { pkgs, lib, ... }: let
      # MRU and fuzzy-find switching
      swayYasm = pkgs.buildGoModule {
        pname = "sway-yasm";
        version = "35828bcc70e5bd12562fab84fbdc7040b502b73a";
        src = pkgs.fetchFromGitHub {
          owner = "pancsta";
          repo = "sway-yasm";
          rev = "35828bcc70e5bd12562fab84fbdc7040b502b73a";
          hash = "sha256-KlnuHRGGVT7pG6NqYN6pu3hEB/c11huzqZ3U4MfEH/I=";
        };
        vendorHash = "sha256-s06eql0H3tBQY5ApwRpXNijjIM1tOcPfpZZgBEBJqQs=";
        subPackages = [ "cmd/sway-yasm" ];
        patches = [ ./patches/sway-yasm-title-events.patch ]; # gets it to listen to title changes
      };

      radDebugger = pkgs.clangStdenv.mkDerivation {
        pname = "raddebugger";
        version = "0-unstable-2026-10-16";
        src = pkgs.fetchFromGitHub {
          owner = "EpicGames";
          repo = "raddebugger";
          rev = "c55a14f63474f522f00f2aabc9de66b68f202cca";
          hash = "sha256-B4t3KXhSDGrEBqIfQZph7ouE+h74rz0F1C7OZ+hLwFA=";
        };
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = with pkgs; [ freetype libGL libxext libxfixes libxrandr ];
        buildPhase = ''
          patchShebangs build.sh
          ./build.sh raddbg release
        '';
        installPhase = ''
          install -Dm755 build/raddbg $out/bin/raddbg
        '';
      };

      # Lets $mod+hjkl move between both sway windows and neovim splits
      nvimSway = pkgs.stdenv.mkDerivation {
        pname = "nvim-sway";
        version = "0.2.2";
        src = pkgs.fetchFromGitHub {
          owner = "cjab";
          repo = "nvim-sway";
          rev = "8a7f1aeb2b78d454d7cd47c6edda43fb11a35525";
          hash = "sha256-wLOMj/KEI5srAQy4oBsuUBkm2nTtLcgY8p9DAbClpU4=";
        };
        nativeBuildInputs = [ pkgs.pkg-config ];
        buildInputs = [ pkgs.cjson pkgs.msgpack-c ];
        installPhase = ''
          mkdir -p $out/bin
          cp nvim-sway $out/bin/
          mkdir -p $out/share
          cp -r man $out/share/
        '';
      };
    in {
      imports = [ nixosBase ];

      boot.loader.systemd-boot.enable = lib.mkDefault true;
      boot.loader.efi.canTouchEfiVariables = true;

      home-manager = {
        users.jeremiah = {
          systemd.user.services.sway-yasm = {
            Unit.Description = "sway-yasm daemon";
            Service = {
              ExecStart = "${swayYasm}/bin/sway-yasm daemon --autoconfig=false";
              Environment = "YASM_LOG=1";
              Restart = "on-failure";
              RestartSec = 1;
            };
          };

          home.packages = with pkgs; [
            anki
            brightnessctl
            foot
            jq
            nvimSway
            pavucontrol
            radDebugger
            swayYasm clipman
            swayidle
            swaylock
            waybar
            wl-clipboard
          ];
          home.file = {
            ".config/foot/foot.ini".source = ./files/foot.ini;
            ".config/sway/config".source = ./files/sway/config;
            ".config/sway/term.sh".source = ./files/sway/term.sh;
          };
        };
      };

      services.greetd = {
        enable = true;
        useTextGreeter = true;
        settings.default_session.command = "${pkgs.tuigreet}/bin/tuigreet --time --cmd sway";
      };
      programs.sway = { enable = true; wrapperFeatures.gtk = true; };
      environment.sessionVariables.NIXOS_OZONE_WL = "1";
      xdg.portal = {
        enable = true;
        wlr.enable = true;
        # The default chooser (slurp) can only pick monitors. This one lists windows too.
        wlr.settings.screencast = {
          chooser_type = "dmenu";
          chooser_cmd = "${pkgs.wmenu}/bin/wmenu -i -l 20 -p 'Share:'";
        };
      };
      security.pam.services.swaylock = {};

      services.pulseaudio.enable = false;
      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        alsa.support32Bit = true;
        pulse.enable = true;
      };

      hardware.bluetooth = {
        enable = true;
        powerOnBoot = true;
      };

      services.printing.enable = true;

      programs.firefox.enable = true;
      programs.obs-studio.enable = true;

      fonts.packages = with pkgs; [
        inconsolata
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-cjk-serif
        noto-fonts-color-emoji
      ];
      fonts.fontconfig.defaultFonts = {
        monospace = [ "Inconsolata" "Noto Sans Mono CJK SC" ];
        sansSerif = [ "Noto Sans" "Noto Sans CJK SC" ];
        serif = [ "Noto Serif" "Noto Serif CJK SC" ];
        emoji = [ "Noto Color Emoji" ];
      };
    };
  in {
    packages.x86_64-linux.nvim-windows = let
      pkgs = import nixpkgs {
        system = "x86_64-linux";
        config.allowUnfree = true;

        # override to fix `mv: cannot stat 'parser': No such file or directory`
        # caused by mingw gcc appending .exe to output file names
        overlays = overlays ++ [(final: prev: {
          tree-sitter = prev.tree-sitter // {
            buildGrammar = args: (prev.tree-sitter.buildGrammar args).overrideAttrs (old: {
              postBuild = (old.postBuild or "") + ''
                if [ -e parser.exe ]; then mv parser.exe parser; fi
              '';
            });
          };
        })];
      };

      mingw = pkgs.pkgsCross.mingwW64;

      nvim = pkgs.fetchzip {
        url = "https://github.com/neovim/neovim/releases/download/"
          + "v${pkgs.neovim-unwrapped.version}/nvim-win64.zip";
        hash = "sha256-NHFBLVtejb09eJChSeFG7CALxQoBuWbAOGSs/Wj3eGw=";
      };

      vimPlugins = pkgs.vimPlugins // {
        blink-cmp = pkgs.vimPlugins.blink-cmp.overrideAttrs (old: {
          nvimSkipModules = old.nvimSkipModules ++ [ "blink.cmp.fuzzy.rust.init" ];
          preInstall = ''
            mkdir -p target/release
            ln -s ${pkgs.fetchurl {
              url = "https://github.com/Saghen/blink.cmp/releases/download/"
                + "v${pkgs.vimPlugins.blink-cmp.version}/x86_64-pc-windows-msvc.dll";
              hash = "sha256-hpeatnZXOlHVYkWDISbKNDtZHk976SyG00PqtA/odd4=";
            }} target/release/libblink_cmp_fuzzy.dll
          '';
        });

        codediff-nvim = let
          ver = pkgs.lib.head (pkgs.lib.splitString "-" pkgs.vimPlugins.codediff-nvim.version);
          watcherVer = "0.23.2";
          watcher = pkgs.fetchzip {
            url = "https://github.com/esmuellert/codediff/releases/download/"
              + "v${watcherVer}/codediff-watcher-${watcherVer}-windows-x64.zip";
            hash = "sha256-tecLHLZ7pFrzTUdo3weYFOjNPY7fAGlal30cxhlE61k=";
            stripRoot = false;
          };
        in pkgs.vimPlugins.codediff-nvim.overrideAttrs {
          dontBuild = true;
          nvimRequireCheck = [ "codediff" ];
          preInstall = "";
          postInstall = ''
            ln -s ${pkgs.fetchurl {
              url = "https://github.com/esmuellert/codediff.nvim/releases/download/"
                + "v${ver}/libvscode_diff_windows_x64_${ver}.dll";
              hash = "sha256-vSoG3bQaGz2ItnUEcABoiBZNg3lqZgPInsJueGNXNjo=";
            }} $out/libvscode_diff.dll
            ln -s ${watcher}/codediff-watcher.exe $out/codediff-watcher.exe
          '';
        };

        nvim-treesitter = mingw.vimPlugins.nvim-treesitter.withPlugins treesitterPlugins;
      };

      packDir = pkgs.vimUtils.packDir { hm.start = nvimPlugins pkgs vimPlugins; };

      fzfWin = pkgs.fetchzip {
        url = "https://github.com/junegunn/fzf/releases/download/"
          + "v${pkgs.fzf.version}/fzf-${pkgs.fzf.version}-windows_amd64.zip";
        hash = "sha256-I3qFqrpu7XdOmR8Xo1VS0pd+8tXIiDTbhMw33C5DYoM=";
        stripRoot = false;
      };

      bundle = pkgs.runCommand "nvim-windows-bundle" { } ''
        mkdir -p $out/nvim $out/bin
        cp -rL ${nvim}/. $out/nvim/
        cp -rL ${packDir}/pack $out/pack
        cp ${./files/init.lua} $out/init.lua

        cp ${mingw.ripgrep}/bin/rg.exe $out/bin/
        cp ${mingw.pcre2.bin}/bin/libpcre2-8-0.dll $out/bin/
        cp ${fzfWin}/fzf.exe $out/bin/

        chmod -R u+w $out

        # Forward slashes and escaped spaces because `set` treats a backslash as
        # an escape and an unescaped space as the end of the value.
        cat > $out/nvim.cmd <<'EOF'
        @echo off
        setlocal
        set "BUNDLE=%~dp0"
        set "BUNDLE=%BUNDLE:\=/%"
        set "BUNDLE=%BUNDLE: =\ %"
        set "PATH=%~dp0bin;%PATH%"
        "%~dp0nvim\bin\nvim.exe" -u "%~dp0init.lua" --cmd "set packpath^=%BUNDLE%" %*
        EOF
        sed -i 's/^        //; s/$/\r/' $out/nvim.cmd
      '';
    in pkgs.runCommand "nvim-windows" { nativeBuildInputs = [ pkgs.zip ]; } ''
      cp -r ${bundle} nvim-windows
      chmod -R u+w nvim-windows
      # static timestamps so we don't invalidate the hash
      find nvim-windows -exec touch -t 198001010000 {} +
      mkdir -p $out
      zip -qrX $out/nvim-windows.zip nvim-windows
    '';

    homeConfigurations."jeremiah@ubuntu" = home-manager.lib.homeManagerConfiguration {
      pkgs = import nixpkgs {
        system = "x86_64-linux";
        config.allowUnfree = true;
        inherit overlays;
      };

      modules = [
        home
        {
          targets.genericLinux.enable = true;
          home.username = "jeremiah";
          home.homeDirectory = "/home/jeremiah";
        }
      ];
    };

    homeConfigurations."jeremiahkellick@Mac" = home-manager.lib.homeManagerConfiguration {
      pkgs = import nixpkgs {
        system = "aarch64-darwin";
        config.allowUnfree = true;
        inherit overlays;
      };

      modules = [
        home
        { home.username = "jeremiahkellick"; home.homeDirectory = "/Users/jeremiahkellick"; }
      ];
    };

    nixosConfigurations.desktop2019 = nixpkgs.lib.nixosSystem {
      modules = [
        nixosGraphical
        ./desktop2019/configuration.nix
        ./netextender.nix
        lanzaboote.nixosModules.lanzaboote
      ];
    };

    nixosConfigurations.jk-laptop = nixpkgs.lib.nixosSystem {
      modules = [
        nixosGraphical
        ./jk-laptop/configuration.nix
        ./netextender.nix
      ];
    };

    nixosConfigurations.desktop2019-wsl = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        nixos-wsl.nixosModules.default
        nixosBase
        {
          wsl.enable = true;
          wsl.defaultUser = "jeremiah";
          system.stateVersion = "26.05";
        }
      ];
    };
  };
}
