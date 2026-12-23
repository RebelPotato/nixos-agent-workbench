{ modulesPath, pkgs, ... }:
{
  imports = [
    (modulesPath + "/virtualisation/hyperv-image.nix")
    ./storage.nix
    ./maintenance.nix
  ];

  # The image builder writes a new EFI + ext4 disk, never a guest block device.
  virtualisation.diskSize = 16 * 1024;
  boot.loader.grub.configurationLimit = 5;
  networking.hostName = "agent-workbench";
  networking.useDHCP = true;
  time.timeZone = "Asia/Shanghai";
  zramSwap.enable = true;
  services.journald.settings.Journal.SystemMaxUse = "100M";

  # Keep the operator's public key on the persistent volume, not in the flake.
  services.openssh = {
    enable = true;
    authorizedKeysFiles = [ "/data/ssh/%u" ];
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
    };
  };
  services.tailscale.enable = true;
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    max-jobs = 1;
    cores = 2;
    auto-optimise-store = true;
  };
  environment.systemPackages = with pkgs; [
    gitMinimal
    ripgrep
    jq
  ];
  system.stateVersion = "26.11";
}
