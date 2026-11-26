{ config, lib, pkgs, modulesPath, ... }:
{
  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";

  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
    ./desktop.nix
  ];

  users.users.mrkline = {
    isNormalUser = true;
    home = "/home/mrkline";
    description = "Matt Kline";
    extraGroups = [
      "dialout"
      "networkmanager"
      "wheel"
      "wireshark"
    ];
    shell = pkgs.zsh;
  };
  home-manager.users.mrkline = import ./home-manager.nix {
    workBox = false;
    machineFiles = {
      ".config/sway/config".source = ./sway/thinkpad-config;
      ".config/waybar/style.css".source = ./sway/waybar-style-hidpi.css;
    };
  };
  nix.settings.trusted-users = [ "root" "mrkline" ];

  boot = {
    loader = {
      systemd-boot.enable = true;
      systemd-boot.configurationLimit = 5;
      systemd-boot.consoleMode = "max";
      efi.canTouchEfiVariables = true;
    };
    initrd = {
      availableKernelModules = [ "xhci_pci" "thunderbolt" "nvme" "usb_storage" "sd_mod" ];
      kernelModules = [ ];
      luks.devices."cryptroot" = {
        device = "/dev/disk/by-uuid/9a80b895-59a8-45b8-bb74-5b3077962427";
        allowDiscards = true;
        crypttabExtraOpts = [ "tries=0" ];
      };
    };
    kernelModules = [ "kvm-intel" ];
    extraModulePackages = [ ];
    # Energy Aware Scheduling puts light tasks on the LP E-cores, so the other cores can idle.
    # intel_pstate supports EAS on hybrid CPUs without SMT only in passive mode with schedutil.
    kernelParams = [ "intel_pstate=passive" ];
  };

  fileSystems = {
    "/" = {
      device = "/dev/mapper/cryptroot";
      options = [ "compress-force=zstd" ];
      fsType = "btrfs";
    };

    "/boot" = {
      device = "/dev/disk/by-uuid/38FD-B5A1";
      fsType = "vfat";
      options = [ "fmask=0077" "dmask=0077" ];
    };

  };

  networking.hostName = "drinkpad-537";

  services = {
    fwupd.enable = true;
    tlp = {
      enable = true;
      settings = {
        # EAS needs schedutil. Do not use "powersave" in passive mode.
        # In passive mode, "powersave" keeps all cores at the minimum frequency.
        CPU_SCALING_GOVERNOR_ON_BAT = "schedutil";
        CPU_SCALING_GOVERNOR_ON_AC = "schedutil";
        CPU_ENERGY_PERF_POLICY_ON_AC = "balance_performance";
        # The firmware sets lower power limits in "balanced".
        # This can give fewer firmware power cuts under sustained load.
        # Compare build times with "performance" before you enable it.
        # PLATFORM_PROFILE_ON_AC = "balanced";
        USB_AUTOSUSPEND = "0";
      };
    };
    upower.enable = true;
  };
  systemd.services.upower.wantedBy = [ "multi-user.target" ];

  swapDevices = [ ];

  hardware.cpu.intel = {
    npu.enable = true;
    updateMicrocode = true;
  };

  system.stateVersion = "26.05";
}
