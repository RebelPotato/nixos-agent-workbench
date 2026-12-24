# NixOS agent workbench

One Hyper-V guest for developing one persistent application. Git describes the whole system. A NixOS generation selects the running code, not the contents of the data disk. There is no agent, process supervisor beyond systemd, or model credential in the image.

## Build on x86_64 Linux

Use a clean Git clone with flakes enabled and a Nix builder with KVM. `nix build` makes **only** a fresh 16 GiB dynamic system VHDX (EFI and ext4) with the upstream Hyper-V image module. It never partitions disks on the target. This replaces a destructive installation step such as disko. Keep an official minimal NixOS ISO for emergency repairs. The ISO alone is not an offline copy of this system.

From the repository root, pick a **new** private output directory. The first install needs an Ed25519 public key. The script packages only the selected Git history and public key, without sudo. It uses a Linux user namespace to create the Btrfs image. Use a Linux filesystem for /tmp, even on WSL.

```sh
nix develop --no-update-lock-file -c bash scripts/build-images.sh ../workbench-install ~/.ssh/id_ed25519.pub
```

This creates system.vhdx, data.vhdx, REVISION and SHA256SUMS. The data disk contains a private clone including Git history, not just published files. For **reinstallation**, omit the public key and use a different output directory: only system.vhdx and its metadata are generated. Never replace an existing data disk with a fresh seed.

## Hyper-V

Enable Hyper-V in a maintenance window. Keep the host's existing gateway interfaces and Internet Connection Sharing intact. Use an internal switch with DHCP and NAT, e.g. the Default Switch after checking its subnet. Create a private directory on the Windows host (for example `D:\agent-workbench`) restricted to the owner, Administrators and SYSTEM. Copy the contents of the first-install directory and `scripts/install.ps1` there over a trusted channel. Do not copy over a running installation.

From that directory in elevated Windows PowerShell:

```powershell
$install = @{
    Name = 'agent-workbench'
    Directory = 'D:\agent-workbench'
    SwitchName = 'Default Switch'
    ProcessorCount = 2
    MemoryMiB = 2048
}
.\install.ps1 @install -WhatIf  # verify checksums and review target, no VM changes
.\install.ps1 @install
```

All five named parameters are required; the values above are examples. The script only creates a new VM. If setup stops partway through, inspect it in Hyper-V Manager before proceeding. It never removes a VM or enables Windows features. For OS-only recovery, attach the replacement system disk manually with the VM stopped.

Connect from the host or forward via the host SSH jump. Compare the Ed25519 fingerprint with the one printed above the login prompt in Hyper-V VMConnect. In the guest run `tailscale up --hostname=agent-workbench` and approve its dedicated identity. Use `ssh root@agent-workbench` from the laptop once the tailnet allows SSH. Check `findmnt /data`, `btrfs subvolume list /data`, `snapper -c state list`, `systemctl --failed` and `nixos-version --configuration-revision` before relying on this installation.

## Linear Git history

Follow [RoleModel's development workflow](https://github.com/RoleModel/BestPractices/blob/master/git/development-workflow.md), using `main` as the release branch. Develop on a short-lived branch, prepare logical commits before review, then append review fixes. After review, rebase onto the updated main, squash related work in progress, verify the final commits, and integrate with `git merge --ff-only <branch>`. Consider `git config --local merge.ff only` and `git config --local pull.ff only` in each clone. Do not rewrite already deployed or shared history; fix it with new commits. Deployment does not publish to GitHub.

A weekly update can advance the running revision without moving the workspace. The next deployment must descend from both the guest checkout (for incoming changes) and the active system, with no new merge commits. To bring the live commit to the laptop, fetch its tag from the guest. For example, in a clean checkout with a private guest history:

```sh
live=$(ssh root@agent-workbench nixos-version --configuration-revision)
git fetch ssh://root@agent-workbench/data/workspace "refs/tags/workbench/$live"
git log --oneline --left-right HEAD...FETCH_HEAD
```

Inspect the commits before integrating. Fast-forward if possible; otherwise rebase only unpublished changes. If the guest has a separate line of work, reconcile that first. A merge-free history is not a reason to force-push private guest commits to a public remote.

## Deploy and undo

Keep the working repository in `/data/workspace`, application data in `/data/state` and instance secrets outside Git in `/etc/secrets` (root-only, keep an independent copy). Do not include secrets in flake inputs. Deploy application binaries from the Nix store, not from the editable checkout. A service depending on state must require the `/data` mount.

As root in the guest, commit the change locally and run:

```sh
deploy                          # or deploy --offline with a warm Nix store
journalctl -u workbench-deploy  # also works after the caller is replaced
nixos-version --configuration-revision
nixos-rebuild list-generations
```

From the laptop, a clean checkout can send its current HEAD to a running guest with Git and OpenSSH. Use an SSH alias for custom ports or jump hosts:

```sh
bash scripts/deploy.sh root@agent-workbench  # append --offline for a warm store
```

This sends commits to a temporary Git ref, not GitHub. The guest's installed `deploy --incoming COMMIT` checks the workspace under the lock and fast-forwards only. It refuses uncommitted changes and divergent histories; fetch and reconcile them yourself. A failed deployment leaves the new source available for repair. A system rollback does not undo the fast-forward. For a guest built before `deploy` existed, first update its checkout manually and run `nixos-rebuild switch --flake /data/workspace#agent-workbench --no-update-lock-file`.

`deploy` always uses the clean HEAD of `/data/workspace`, regardless of the caller's directory. A transient systemd service takes the deployment lock, builds that exact commit with the locked inputs, tags it as `workbench/<commit>` and activates the result temporarily. It promotes that same store path to the boot default only if the revision matches, SSH and Tailscale services are active, and no systemd units have failed. On failure it attempts to restore the previous system. These are local checks, not a remote connectivity or application readiness test. Check a second SSH connection after networking changes.

The command waits, but replacing the calling application interrupts its wait. On restart, compare the active revision **and** `readlink -f /run/current-system` with the expected commit and `readlink -f /nix/var/nix/profiles/system` respectively. Check the journal before retrying. Do not wait for deployment completion in a service startup hook that blocks activation.

If testing left the running system different from the boot profile, resolve that difference before another deployment. Reboot to return to the boot default, or choose a known-good generation in GRUB. If promotion was interrupted, matching profile and running paths alone do not prove GRUB was updated. Persist a verified running generation again with `nixos-rebuild boot --store-path "$(readlink -f /run/current-system)"`. Use `nixos-rebuild switch --rollback --no-reexec` only when the immediately preceding profile generation is the one you want. Rollback does not move Git HEAD, reverse external actions or restore data. Suspend weekly upgrades before rollback. The timer skips updates when workspace HEAD is not an ancestor of the running revision. Reconcile by appending a corrective commit on the existing line rather than rewriting a deployed commit.

Before incompatible migrations, stop all writers and use `snapper -c state create --description 'before migration' --print-number`. Inspect `/data/state/.snapshots/NUMBER/snapshot` before explicitly restoring files with the app stopped. Keep database, WAL and sidecars together. Prevent older binaries starting automatically against incompatible data.

## Backup and maintenance

Provision a dedicated restricted SFTP destination backed by `D:\agent-workbench\backups` on Windows, not an administrator login. Configure the corresponding root SSH alias, pinned host key and private key outside Git. Put the restic repository URL (e.g. `sftp:backup:/repository`, relative to the server's SFTP layout) in `/etc/secrets/restic-repository` and its password in `/etc/secrets/restic-password`. Initialize once with `restic-workbench init`. Run `systemctl start restic-backups-workbench` and `restic-workbench snapshots`. Verify a restore into an empty scratch directory before relying on the timer. The repository password must survive loss of the VM.

Daily backups include the working Git clone and a read-only snapshot of state. The two paths are not atomic together. Local Snapper snapshots are not backups. Host storage protects against loss of the VHDX, not physical disk loss. Monitor both guest and host free space; retention is not a byte quota.

After verifying recovery, `touch /etc/workbench-auto-upgrade` opts into weekly updates. The job clones the deployed revision separately, updates only `nixpkgs`, commits locally and uses the same locked deployment worker as `deploy`. It never pushes. Reconcile the active revision into your development branch before deploying more edits. Remove the marker to suspend upgrades. Leave kernel reboots to the operator.

To reinstall, power off, preserve both disks and replace **only** the system disk with a newly built image. Keep the original data disk attached. Reprovision secrets and backup access, verify new SSH host keys and re-enroll Tailscale. If the data disk is damaged, preserve it and seed a fresh one including your public key. The backup does not contain /data/ssh/root. Boot a workbench without the application; keep writers, automatic updates and backup timers stopped. Reprovision credentials, then use `restic-workbench restore ID --target /scratch` with adequate space. Replace the seed workspace with `/scratch/data/workspace` including its .git directory, do not merge them. Copy the contents of `/scratch/data/.backup-state` (except .snapshots) into the empty `/data/state` subvolume, preserving permissions. Verify the Git revision, database compatibility and restored files before starting services. If a crash left /data/.backup-state on the live disk, inspect and explicitly remove that old snapshot before the next backup.
