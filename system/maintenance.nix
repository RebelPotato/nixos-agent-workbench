{ config, pkgs, ... }:
let
  repo = "/data/workspace";
  # Both entry points run in their own systemd unit with a private /tmp. Keep
  # the build link in /run so the Nix daemon can see it during activation.
  worker = pkgs.writeShellApplication {
    name = "workbench-activate";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gitMinimal
      pkgs.util-linux
      pkgs.systemd
      config.nix.package
      config.system.build.nixos-rebuild
    ];
    text = ''
      die() { echo "$*" >&2; exit 1; }
      export HOME=/root
      exec 9>/run/workbench-deploy.lock
      flock -n 9 || die "Another deployment is in progress"
      cd ${repo}
      current=$(readlink -f /run/current-system)
      profile=/nix/var/nix/profiles/system
      check_base() {
        [[ $(readlink -f /run/current-system) == "$current" && $(readlink -f "$profile") == "$current" ]] ||
          die "Running system and boot profile must stay at $current"
      }
      check_base
      active=$(/run/current-system/sw/bin/nixos-version --configuration-revision)
      check_history() {
        # Weekly upgrades may be ahead of the checked-out development branch.
        git merge-base --is-ancestor "$active" "$1" || die "Rebase onto deployed revision $active before deploying"
        local merges
        merges=$(git rev-list --merges -1 "$active..$1")
        [[ -z $merges ]] || die "Rebase the candidate without merge commits"
      }
      check_space() {
        local available
        available=$(df --output=avail -BM /nix/store | tail -1 | tr -d M)
        (( available > 4096 )) || die "Need over 4 GiB free on the system disk"
      }
      check_space

      if [[ ''${1:-} == --upgrade ]]; then
        shift
        # Do not fork deployed history after a rollback or a pending local commit.
        if ! git merge-base --is-ancestor HEAD "$active"; then
          echo "Skipping update: reconcile the workspace with $active first" >&2
          exit 0
        fi
        # Borrow Git objects instead of copying the workspace's entire history.
        tmp=$(mktemp -d)
        git clone -q --shared --no-checkout ${repo} "$tmp"
        cd "$tmp"
        git checkout -q --detach "$active"
        nix flake update nixpkgs
        if git diff --quiet -- flake.lock; then exit 0; fi
        git -c user.name=workbench -c user.email=workbench@localhost commit -m 'chore: refresh nixpkgs' -- flake.lock
        check_space
      fi

      changes=$(git status --porcelain --untracked-files=normal)
      [[ -z $changes ]] || die "Commit or stash workspace changes before deploying"
      if [[ ''${1:-} == --incoming ]]; then
        rev=$2
        shift 2
        ref=refs/workbench/incoming/$rev
        [[ $(git rev-parse "$ref") == "$rev" ]] || die "Missing incoming revision"
        check_history "$rev"
        git merge-base --is-ancestor HEAD "$rev" || die "Guest has unpublished commits; reconcile first"
        git merge --ff-only --no-overwrite-ignore "$rev"
        git update-ref -d "$ref" "$rev"
      else
        rev=$(git rev-parse HEAD)
        check_history "$rev"
      fi
      tag=refs/tags/workbench/$rev
      result=/run/workbench-deploy-result
      trap 'rm -f -- "$result"' EXIT
      echo "Building $rev"
      nix build "$@" --no-update-lock-file --out-link "$result" \
        "git+file://$PWD?rev=$rev#nixosConfigurations.agent-workbench.config.system.build.toplevel"
      candidate=$(readlink -f "$result")
      check_base
      [[ $(git rev-parse HEAD) == "$rev" ]] || die "HEAD changed during build"
      # Fetching the exact commit also pins it when the source is a temporary clone.
      git -C ${repo} fetch --no-tags --no-write-fetch-head "$PWD" "$rev:$tag"

      if ! nixos-rebuild test --store-path "$candidate" ||
         [[ $(readlink -f /run/current-system) != "$candidate" ]] ||
         [[ $(/run/current-system/sw/bin/nixos-version --configuration-revision) != "$rev" ]] ||
         ! systemctl is-active --quiet sshd.service ||
         ! systemctl is-active --quiet tailscaled.service ||
         ! failed=$(systemctl --failed --no-legend --no-pager) ||
         [[ -n $failed ]]; then
        echo "Activation failed; reactivating $current" >&2
        nixos-rebuild test --store-path "$current"
        exit 1
      fi
      # Boot can change the system profile before failing to install the bootloader.
      if ! nixos-rebuild boot --store-path "$candidate"; then
        echo "Promotion failed; restoring $current and its boot entry" >&2
        nixos-rebuild switch --store-path "$current"
        exit 1
      fi
      echo "Deployed $rev"
    '';
  };

  deploy = pkgs.writeShellApplication {
    name = "deploy";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      args=()
      if [[ ''${1:-} == --incoming && ''${2:-} =~ ^[0-9a-f]{40}$ ]]; then
        args=(--incoming "$2")
        shift 2
      fi
      if (( $# > 1 )) || [[ $# == 1 && $1 != --offline ]]; then
        echo 'Usage: deploy [--incoming COMMIT] [--offline]' >&2
        exit 2
      fi
      # Only the waiting client belongs to the service being replaced.
      exec systemd-run --wait --collect --unit=workbench-deploy \
        --property=PrivateTmp=yes --property=RequiresMountsFor=/data \
        ${pkgs.lib.getExe worker} "''${args[@]}" "$@"
    '';
  };
in
{
  environment.systemPackages = [ deploy ];
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };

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
      ExecStart = "${pkgs.lib.getExe worker} --upgrade";
    };
  };
}
