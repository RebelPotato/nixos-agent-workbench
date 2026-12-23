{ config, pkgs, ... }:
{
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

  # Update the revision actually running, never an agent's unfinished working tree.
  # Enable only after the first SSH login and a successful off-guest backup.
  systemd.services.workbench-upgrade = {
    startAt = "Sun 04:00";
    restartIfChanged = false;
    unitConfig = {
      RequiresMountsFor = "/data";
      ConditionPathExists = "/etc/workbench-auto-upgrade";
    };
    serviceConfig = {
      Type = "oneshot";
      PrivateTmp = true;
    };
    path = [
      pkgs.gitMinimal
      pkgs.util-linux
      pkgs.systemd
      config.nix.package
      config.system.build.nixos-rebuild
    ];
    environment.HOME = "/root";
    script = ''
      set -eu
      exec 9>/run/workbench-deploy.lock
      flock -n 9
      repo=/data/workspace
      current=$(readlink -f /run/current-system)
      profile=/nix/var/nix/profiles/system
      test "$current" = "$(readlink -f "$profile")"
      # Leave headroom for the build on the small system disk.
      test "$(df --output=avail -BM /nix/store | tail -1 | tr -d M)" -gt 4096
      revision=$(/run/current-system/sw/bin/nixos-version --configuration-revision)
      tmp=$(mktemp -d)
      git clone -q --no-checkout --no-local "$repo" "$tmp"
      cd "$tmp"
      git checkout -q --detach "$revision"
      nix flake update nixpkgs
      if git diff --quiet -- flake.lock; then exit 0; fi
      git -c user.name=workbench -c user.email=workbench@localhost commit -m 'chore: refresh nixpkgs' -- flake.lock
      next=$(git rev-parse HEAD)
      nix build --no-update-lock-file .#nixosConfigurations.agent-workbench.config.system.build.toplevel
      candidate=$(readlink -f result)
      test "$current" = "$(readlink -f /run/current-system)"
      test "$current" = "$(readlink -f "$profile")"
      git -C "$repo" fetch "$tmp" "HEAD:refs/tags/workbench/$next"
      # Keep the old boot default until this exact closure has passed local checks.
      if ! nixos-rebuild test --store-path "$candidate" ||
         ! systemctl is-active --quiet sshd.service ||
         ! systemctl is-active --quiet tailscaled.service ||
         ! failed=$(systemctl --failed --no-legend --no-pager) ||
         [ -n "$failed" ]; then
        nixos-rebuild test --store-path "$current"
        exit 1
      fi
      nixos-rebuild boot --store-path "$candidate"
    '';
  };
}
