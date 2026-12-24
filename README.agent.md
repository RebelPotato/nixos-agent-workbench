# NixOS agent workbench

One Hyper-V guest for developing one persistent application. Git describes the whole system. A NixOS generation selects the running code, not the contents of the data disk. There is no agent, process supervisor beyond systemd, or model credential in the image.

## Build on x86_64 Linux

Use a clean Git clone with flakes enabled and a Nix builder with KVM. `nix build` makes **only** a fresh 16 GiB dynamic system VHDX (EFI and ext4) with the upstream Hyper-V image module. It never partitions disks on the target. This replaces a destructive installation step such as disko. Keep an official minimal NixOS ISO for emergency repairs. The ISO alone is not an offline copy of this system.

```sh
nix flake check --no-build --no-update-lock-file
nix build --no-update-lock-file
ls -lh result/*.vhdx
```

### First installation only: create the data disk

On the builder, use `nix develop` for Git, Btrfs tools and qemu-img. Set `PUBKEY` to your **public** SSH key. Work on a Linux filesystem, not a Windows mount, to preserve file ownership. Root access to the guest is equivalent to permission to deploy its operating system. Keep this disk private.

```sh
set -eu
build=$(mktemp -d)
mkdir -p "$build/seed/ssh" "$build/seed/state/.snapshots"
# Accept a single Ed25519 public key. Do not copy comments or private key files.
awk 'NR != 1 || $1 != "ssh-ed25519" || NF < 2 { exit 1 } { print $1, $2 } END { if (NR != 1) exit 1 }' "$PUBKEY" > "$build/seed/ssh/root"
ssh-keygen -lf "$build/seed/ssh/root"
git clone --no-local . "$build/seed/workspace"
git -C "$build/seed/workspace" remote remove origin
rev=$(git rev-parse HEAD)
test "$rev" = "$(git -C "$build/seed/workspace" rev-parse HEAD)"
git -C "$build/seed/workspace" tag "workbench/$rev" "$rev" || test "$(git -C "$build/seed/workspace" rev-parse "workbench/$rev")" = "$rev"
chmod 700 "$build/seed/state" "$build/seed/state/.snapshots"
sudo chown -R root:root "$build/seed"
sudo chmod 755 "$build/seed" "$build/seed/ssh"
sudo chmod 600 "$build/seed/ssh/root"
truncate -s 8G "$build/data.raw"
sudo "$(command -v mkfs.btrfs)" -L workbench-data --subvol rw:state --subvol rw:state/.snapshots -r "$build/seed" "$build/data.raw"
qemu-img convert -f raw -O vhdx -o subformat=dynamic "$build/data.raw" "$build/data.vhdx"
echo "$build/data.vhdx"
```

Use the same committed revision for both disks. Copy the VHDX files to a new directory on the host, not over existing disks. Restrict the directory to the owner, Administrators and SYSTEM before attaching the disks. Verify Hyper-V grants the VM access when attaching them. Only the seed contains instance-specific material. An independent backup should include unpublished Git history, not only a public remote.

## Hyper-V

Enable Hyper-V in a maintenance window. Existing gateway interfaces and Internet Connection Sharing must not be rebound to an external switch. Use the internal Default Switch if available, after checking that its subnet does not conflict with the host LAN. The following is for a new VM on an elevated PowerShell prompt, with both files already staged:

```powershell
$name = 'agent-workbench'
$dir = 'D:\agent-workbench'
New-VM -Name $name -Generation 2 -MemoryStartupBytes 2GB -VHDPath "$dir\system.vhdx" -SwitchName 'Default Switch' -Path $dir
Set-VM -Name $name -ProcessorCount 2 -AutomaticCheckpointsEnabled $false -AutomaticStartAction Start -AutomaticStopAction ShutDown
Set-VMFirmware -VMName $name -EnableSecureBoot Off
Add-VMHardDiskDrive -VMName $name -Path "$dir\data.vhdx"
Start-VM $name
Get-VMNetworkAdapter $name | Select-Object -ExpandProperty IPAddresses
```

Connect from the host or forward via the host SSH jump. Compare the Ed25519 fingerprint with the one printed above the login prompt in Hyper-V VMConnect. In the guest run `tailscale up --hostname=agent-workbench` and approve its dedicated identity. Use `ssh root@agent-workbench` from the laptop once the tailnet allows SSH. Check `findmnt /data`, `btrfs subvolume list /data`, `snapper -c state list`, `systemctl --failed` and `nixos-version --configuration-revision` before relying on this installation.

## Deploy and undo

Keep the working repository in `/data/workspace`, application data in `/data/state` and instance secrets outside Git in `/etc/secrets` (root-only, keep an independent copy). Do not include secrets in flake inputs. Deploy application binaries from the Nix store, not from the editable checkout. A service depending on state must require the `/data` mount.

As root in the guest, commit the change locally and run:

```sh
deploy                          # or deploy --offline with a warm Nix store
journalctl -u workbench-deploy  # also works after the caller is replaced
nixos-version --configuration-revision
nixos-rebuild list-generations
```

`deploy` always uses the clean HEAD of `/data/workspace`, regardless of the caller's directory. A transient systemd service takes the deployment lock, builds that exact commit with the locked inputs, tags it as `workbench/<commit>` and activates the result temporarily. It promotes that same store path to the boot default only if the revision matches, SSH and Tailscale services are active, and no systemd units have failed. On failure it attempts to restore the previous system. These are local checks, not a remote connectivity or application readiness test. Check a second SSH connection after networking changes.

The command waits, but replacing the calling application interrupts its wait. On restart, compare the active revision **and** `readlink -f /run/current-system` with the expected commit and `readlink -f /nix/var/nix/profiles/system` respectively. Check the journal before retrying. Do not wait for deployment completion in a service startup hook that blocks activation.

If testing left the running system different from the boot profile, resolve that difference before another deployment. Reboot to return to the boot default, or choose a known-good generation in GRUB. Persist a verified running generation with `nixos-rebuild boot --store-path "$(readlink -f /run/current-system)"`. Use `nixos-rebuild switch --rollback --no-reexec` only when the immediately preceding profile generation is the one you want. Rollback does not move Git HEAD, reverse external actions or restore data.

Before incompatible migrations, stop all writers and use `snapper -c state create --description 'before migration' --print-number`. Inspect `/data/state/.snapshots/NUMBER/snapshot` before explicitly restoring files with the app stopped. Keep database, WAL and sidecars together. Prevent older binaries starting automatically against incompatible data.

## Backup and maintenance

Provision a dedicated restricted SFTP destination backed by `D:\agent-workbench\backups` on Windows, not an administrator login. Configure the corresponding root SSH alias, pinned host key and private key outside Git. Put the restic repository URL (e.g. `sftp:backup:/repository`, relative to the server's SFTP layout) in `/etc/secrets/restic-repository` and its password in `/etc/secrets/restic-password`. Initialize once with `restic-workbench init`. Run `systemctl start restic-backups-workbench` and `restic-workbench snapshots`. Verify a restore into an empty scratch directory before relying on the timer. The repository password must survive loss of the VM.

Daily backups include the working Git clone and a read-only snapshot of state. The two paths are not atomic together. Local Snapper snapshots are not backups. Host storage protects against loss of the VHDX, not physical disk loss. Monitor both guest and host free space; retention is not a byte quota.

After verifying recovery, `touch /etc/workbench-auto-upgrade` opts into weekly updates. The job clones the deployed revision separately, updates only `nixpkgs`, commits locally and uses the same locked deployment worker as `deploy`. It never pushes. Reconcile the active revision into your development branch before deploying more edits. Remove the marker to suspend upgrades. Leave kernel reboots to the operator.

To reinstall, power off, preserve both disks and replace **only** the system disk with a newly built image. Keep the original data disk attached. Reprovision secrets and backup access, verify new SSH host keys and re-enroll Tailscale. If the data disk is damaged, preserve it and seed a fresh one including your public key. The backup does not contain /data/ssh/root. Boot a workbench without the application; keep writers, automatic updates and backup timers stopped. Reprovision credentials, then use `restic-workbench restore ID --target /scratch` with adequate space. Replace the seed workspace with `/scratch/data/workspace` including its .git directory, do not merge them. Copy the contents of `/scratch/data/.backup-state` (except .snapshots) into the empty `/data/state` subvolume, preserving permissions. Verify the Git revision, database compatibility and restored files before starting services. If a crash left /data/.backup-state on the live disk, inspect and explicitly remove that old snapshot before the next backup.
