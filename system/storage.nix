{ pkgs, ... }:
let
  state = "/data/state";
  snapshot = "/data/.backup-state";
  subvolume = "${pkgs.btrfs-progs}/bin/btrfs subvolume";
in
{
  # A missing second disk must not silently redirect writes onto the system disk.
  fileSystems."/data" = {
    device = "/dev/disk/by-label/workbench-data";
    fsType = "btrfs";
    options = [
      "compress=zstd"
      "noatime"
    ];
  };
  services.fstrim.enable = true;

  # The data image contains both subvolumes. Fail visibly on a misprovisioned disk.
  systemd.services.workbench-state = {
    wantedBy = [ "multi-user.target" ];
    unitConfig.RequiresMountsFor = "/data";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${subvolume} show ${state} >/dev/null
      ${subvolume} show ${state}/.snapshots >/dev/null
    '';
  };
  services.snapper.configs.state = {
    SUBVOLUME = state;
    TIMELINE_CREATE = true;
    TIMELINE_CLEANUP = true;
    TIMELINE_LIMIT_HOURLY = 12;
    TIMELINE_LIMIT_DAILY = 7;
    TIMELINE_LIMIT_WEEKLY = 4;
    TIMELINE_LIMIT_MONTHLY = 0;
    TIMELINE_LIMIT_QUARTERLY = 0;
    TIMELINE_LIMIT_YEARLY = 0;
  };

  # Back up a fixed point in time, not a changing set of database and WAL files.
  services.restic.backups.workbench = {
    repositoryFile = "/etc/secrets/restic-repository";
    passwordFile = "/etc/secrets/restic-password";
    paths = [
      "/data/workspace"
      snapshot
    ];
    backupPrepareCommand = ''
      set -eu
      test -d /data/workspace/.git
      test ! -e ${snapshot}
      ${subvolume} snapshot -r ${state} ${snapshot}
      touch "$RUNTIME_DIRECTORY/created"
    '';
    backupCleanupCommand = ''
      if [ -f "$RUNTIME_DIRECTORY/created" ]; then
        ${subvolume} delete ${snapshot}
      fi
    '';
    timerConfig = {
      OnCalendar = "daily";
      Persistent = true;
    };
    pruneOpts = [
      "--keep-daily 7"
      "--keep-weekly 4"
    ];
  };
  systemd.services.restic-backups-workbench = {
    requires = [ "workbench-state.service" ];
    after = [ "workbench-state.service" ];
    unitConfig.ConditionPathExists = "/etc/secrets/restic-repository";
  };
}
