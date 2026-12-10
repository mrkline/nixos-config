# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, lib, unstable, ... }:
let
  isWsl = config.wsl.enable or false;
  hs = unstable.haskell.packages.ghc9142.extend (self: super: {
    # The nixpkgs haskell-updates branch (38ba9c3a, 2026-12-10) has fixes for ghc-exactprint,
    # cabal-add, and ghcide, but not hvega, cborg-json, or cbor-tool.
    # Remove those overrides when the fixes get to nixos-unstable.

    # GHC 9.14.2 moved the SourceText of ActiveBefore/ActiveAfter into ActivationAnn,
    # so ghc-exactprint-1.14.1.0 (the newest version in nixpkgs) doesn't build.
    # This commit is the 1.14.4.0 release, which supports both 9.14.1 and 9.14.2.
    ghc-exactprint = unstable.haskell.lib.compose.overrideCabal (drv: {
      version = "1.14.4.0";
      src = unstable.fetchFromGitHub {
        owner = "alanz";
        repo = "ghc-exactprint";
        rev = "5756101b0cd3d6a4ed3fbb661f9f41fe8b257005";
        hash = "sha256-7YH1nzI2ngKS4A/GAzMy04p3jUqyNvU6shBwoPfEdcI=";
      };
      libraryHaskellDepends = drv.libraryHaskellDepends ++ [ self.extra ];
    }) super.ghc-exactprint;
    # The test suite of hvega-0.12.0.7 requires containers < 0.8, but GHC 9.14 ships 0.8.1.
    # Upstream relaxed the bound (DougBurke/hvega#212) but didn't release it to Hackage.
    hvega = unstable.haskell.lib.compose.doJailbreak super.hvega;
    # cborg-json-0.2.6.0 and cbor-tool-0.2.3.0 require base < 4.22, but GHC 9.14 ships 4.22.
    # Upstream relaxed the bounds (well-typed/cborg@06cdc44b) but didn't release them to Hackage.
    cborg-json = unstable.haskell.lib.compose.doJailbreak super.cborg-json;
    cbor-tool = unstable.haskell.lib.compose.doJailbreak super.cbor-tool;
    haskell-language-server = lib.pipe super.haskell-language-server [
      # fourmolu is terrible.
      (unstable.haskell.lib.compose.disableCabalFlag "ormolu")
      (unstable.haskell.lib.compose.disableCabalFlag "fourmolu")
      (hls: hls.overrideScope (lself: lsuper: {
        # cabal2nix lists the dependencies of all plugins, including disabled ones.
        ormolu = null;
        fourmolu = null;
        # Only the hlint plugin uses these, and nixpkgs disables it for GHC 9.14.
        ghc-lib-parser = null;
        ghc-lib-parser-ex = null;

        # nixpkgs builds HLS for GHC 9.14 with Cabal 3.16 and cabal-install 3.16.
        # cabal-install 3.16 rejects the semaphore-compat 2.0.1 that GHC 9.14.2 ships,
        # and cabal-install 3.18 needs Cabal 3.18.
        # Only the executable of cabal-add needs cabal-install, and HLS uses only its library.
        cabal-install = null;
        cabal-add = unstable.haskell.lib.compose.overrideCabal (drv: {
          isExecutable = false;
          executableHaskellDepends = [ ];
          doCheck = false;
          postPatch = drv.postPatch or "" + ''
            sed -i '/^executable /,$d' cabal-add.cabal
          '';
        }) lsuper.cabal-add;
      }))
    ];
    # ghcide-2.15.0.0 doesn't build with the GHC 9.14.2 API (for example, mkIfaceTc has a new argument).
    # https://github.com/haskell/haskell-language-server/pull/5045
    ghcide = unstable.haskell.lib.compose.appendPatches [
      (unstable.fetchpatch {
        name = "ghcide-ghc-9.14.2-1.patch";
        url = "https://github.com/haskell/haskell-language-server/commit/2e2e62ec6540c6502e3978454bc58fab78c7be0b.patch";
        relative = "ghcide";
        hash = "sha256-IVkJZFPem/Ert5c1L9ssD2Zx9NS5EkjTCdGE4V3QnP8=";
      })
      (unstable.fetchpatch {
        name = "ghcide-ghc-9.14.2-2.patch";
        url = "https://github.com/haskell/haskell-language-server/commit/35622ace961823626e7433abf1bb58b1c966f823.patch";
        relative = "ghcide";
        hash = "sha256-HY5aokYB5/dimC5CyrHR51xwyocONeO1RAqeS0fe7ps=";
      })
    ] super.ghcide;
  });
  nom = unstable.nix-output-monitor.overrideAttrs {
    version = "2.2.0-detnix-fix-2026-10-19";
    src = unstable.fetchFromGitHub {
      owner = "maralorn";
      repo = "nix-output-monitor";
      rev = "d48ff7935da72a5a5764ee8c5358d38417b0f337";
      hash = "sha256-GOP4WQiZMTEMvwM2kH4YEE6sU7oEgPo9+Ys+kerIhes=";
    };
    # nixpkgs patches v2.2.0 with this commit, which is already in src.
    patches = [ ];
  };
in rec
{
  imports =
    [
      ./bbr.nix
      ./bfq.nix
      ./claude.nix
      ./fonts.nix
    ];

  nixpkgs.config.allowUnfree = true;
  nixpkgs.overlays = [
    (self: super: { mrkline = import ./overlay/packages.nix { inherit (self) config pkgs lib; }; })
  ];

  nix = {
    settings.auto-optimise-store = true;
    extraOptions = ''
        experimental-features = nix-command fetch-closure flakes
        builders-use-substitutes = true
    '';
  };

  boot = {
      devShmSize = "20%";
      kernelPackages = pkgs.linuxPackages_latest;
      #kernelPackages = unstable.linuxPackages_latest;
      # MORE PREEMPTION FOR PREEMPTION GODS
      kernelParams = ["preempt=full"];
      kernel.sysctl = {
        # REISUB
        "kernel.sysrq" = 1;

        # When we run out of memory, the kernel tries to flush all caches to disk
        # before invoking OOM. This tends to thrash the disk and lock up the system,
        # even if things aren't in swap.
        #
        # Have the killer kick in 512 MB early,
        # which gives us headroom to avoid freezing.
        "vm.admin_reserve_kbytes" = 524288;
      };
      tmp.useTmpfs = true; # tmpfs on /tmp please
      tmp.tmpfsSize = "100%";
  };

  # Set your time zone.
  time.timeZone = "US/Pacific";

  networking.nameservers = lib.mkIf (!isWsl) [ "8.8.8.8" ];
  networking.networkmanager.enable = lib.mkIf (!isWsl) true;

  # Select internationalisation properties.
  i18n.defaultLocale = "C.UTF-8";

  # Everyone loves docs!
  documentation = {
    enable = true;
    dev.enable = true;
    doc.enable = true;
    man.enable = true;
  };

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
     # Kernel-dependent stuff
     boot.kernelPackages.bcc
     boot.kernelPackages.bpftrace
     btrfs-progs
     compsize
     #cudatoolkit

     # Nix fun
     cachix
     nix-index
     nix-tree
     nom

     # disk stuff
     parted
     snapper

     # compression
     gzip
     libarchive
     pixz
     unzip
     xz
     zip
     unstable.zstd

     # compilers, language-specific tooling
     clang
     gdb
     hs.ghc
     hs.cbor-tool
     hs.eventlog2html
     hs.ghc-events
     hs.ghc-prof-flamegraph
     hs.haskell-language-server
     hs.hp2pretty
     # On GHC 9.14, hlint-3.10 requires ghc-lib-parser 9.12. hlint parses with ghc-lib-parser,
     # not with the installed GHC, so this hlint works on code with no syntax that is new in GHC 9.14.
     # https://github.com/ndmitchell/hlint/issues/1672
     unstable.haskellPackages.hlint
     (python3.withPackages (ps: with ps; [ matplotlib numpy scipy ]))
     rust-bin.stable.latest.default
     rust-analyzer
     sqlite
     unstable.cabal-install
     unstable.jujutsu

     # other CLIs, utils
     acpi
     awscli2
     backblaze-b2
     bat # cat clone for nvim-fzf-commands
     bintools
     binwalk
     calc
     claude-code
     cloc
     curl
     dhcpcd
     dtc
     elfutils
     eza
     fd # find clone for nvim-fzf-commands
     file
     flamegraph
     fzf
     ghostscript
     ghostty
     git-filter-repo
     graphviz
     helix
     htop
     iftop
     imagemagick
     inotify-tools
     iotop
     iperf3
     isync
     jq
     kea
     killall
     lsof
     man-pages
     mdbook
     moreutils
     mosh
     msmtp
     mutt
     nmap
     optipng
     pandoc
     par
     pass
     patchelf
     perf
     picocom
     pstree
     pv
     pwgen
     rename
     ripgrep
     s-tui
     tinycbor
     tmux
     tree
     usbutils
     vim # for xxd
     viu
     vmtouch
     wget
     yt-dlp
     zsh
     unstable.codex
     unstable.ffmpeg-full
     unstable.typst
  ] ++ (builtins.attrValues pkgs.mrkline); # my crap
  environment.pathsToLink = [ "/share/zsh" ]; # zsh completions
  environment.sessionVariables = {
    EDITOR = "nvim";
    LESS = "-x4RSX";
    # bat (syntax-highlighting cat) - white text on light term is bad, mmmk?
    BAT_THEME = "ansi";
    # ditto for fd (colorized find)
    LS_COLORS = "";
  };

  # Catch-all for hardware blobs
  hardware.enableRedistributableFirmware = true;

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };
  programs = {
    git = {
      enable = true;
      package = unstable.pkgs.git;
      # Allow the LFS binary to be overridden in my work machine-local conf by
      # https://github.com/b-camacho/git-lfs/tree/bmc/add-fetchhead-fallback
      # until the LFS people feel like upstreaming it.
      lfs = { enable = true; package = lib.mkDefault unstable.pkgs.git-lfs; };
    };
    # We use gnome-keyring below, but it only starts --components=secrets. Keep up the ssh-agent.
    ssh = {
      startAgent = true;
      enableAskPassword = false;
    };
    zsh = {
      enable = true;
      enableCompletion = true;
    };
  };

  security = {
    sudo = {
      package = pkgs.sudo.override { withInsults = true; };
      extraConfig = "Defaults insults";
    };
    rtkit.enable = true;
  };

  services = {
    avahi = {
      enable = true;
      nssmdns4 = true;
      openFirewall = true;
    };

    chrony = {
      enable = true;
      # For UTM: chrony 4.7+ allows to sync with the RTC,
      # which MacOS keeps synced with its own time.
      # https://github.com/utmapp/UTM/issues/4644#issuecomment-2900887629
      package = unstable.pkgs.chrony;
    };


    # Snapper: Snapshot /home hourly
    snapper= {
      configs = {
        home = {
          FSTYPE = "btrfs";
          SUBVOLUME = "/home";
          ALLOW_USERS= ["mkline" "mrkline"];
          TIMELINE_CREATE = true;
          TIMELINE_CLEANUP = true;
          TIMELINE_MIN_AGE = "1800";
          TIMELINE_LIMIT_HOURLY = "8";
          TIMELINE_LIMIT_DAILY = "5";
          TIMELIME_LIMIT_WEEKLY = "0";
          TIMELINE_LIMIT_MONTHLY = "0";
          TIMELIME_LIMIT_YEARLY = "0";
        };
      };
      persistentTimer = true;
      snapshotInterval = "hourly";
    };

    openssh.enable = true; # Run OpenSSH
    fstrim.enable = false; # Async discard bb
  };

  networking.firewall.enable = false;

  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 100;
  };
}
