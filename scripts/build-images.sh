#!/usr/bin/env bash
# Run in the workbench's nix develop shell. No target disks are opened here.
set -euo pipefail
umask 077
unset CDPATH

if (( $# < 1 || $# > 2 )); then
    echo 'Usage: build-images.sh NEW_DIRECTORY [ED25519_PUBLIC_KEY]' >&2
    exit 2
fi
out=$1
if [[ -e $out || -L $out ]]; then
    echo "Refusing to replace $out. Pick a new directory." >&2
    exit 1
fi
work=$(mktemp -d /tmp/workbench.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
seed=$work/seed
if (( $# == 2 )); then
    mkdir -p "$seed/ssh" "$seed/state/.snapshots"
    # ssh-keygen -lf alone also accepts private keys. Copy only the public fields.
    awk 'NR != 1 || $1 != "ssh-ed25519" || NF < 2 { exit 1 }
         { print $1, $2 } END { if (NR != 1) exit 1 }' < "$2" > "$seed/ssh/root"
    ssh-keygen -lf "$seed/ssh/root"
fi

repo=$(git rev-parse --show-toplevel)
changes=$(git -C "$repo" status --porcelain --untracked-files=normal)
if [[ -n $changes ]]; then
    echo 'Commit or stash local work before building disks.' >&2
    exit 1
fi
rev=$(git -C "$repo" rev-parse HEAD)
# Build from the exact checkout going onto the data disk. Do not include other
# branches, remotes, ignored files or checkout-local credentials.
git init -q -b main "$seed/workspace"
git -C "$seed/workspace" fetch -q --no-tags --no-write-fetch-head "$repo" "$rev"
git -C "$seed/workspace" checkout -q -B main "$rev"
git -C "$seed/workspace" tag "workbench/$rev"
(cd "$seed/workspace" && nix build --no-update-lock-file --out-link "$work/image" .#default)

mkdir -- "$out"
out=$(realpath -e -- "$out")
cp --sparse=always "$work"/image/*.vhdx "$out/system.vhdx"
chmod u+w "$out/system.vhdx"
files=(system.vhdx)
if (( $# == 2 )); then
    truncate -s 8G "$work/data.raw"
    # Map the builder to uid/gid 0 only while populating the filesystem image.
    unshare --user --map-root-user mkfs.btrfs -L workbench-data --subvol rw:state \
        --subvol rw:state/.snapshots -r "$seed" "$work/data.raw"
    qemu-img convert -f raw -O vhdx -o subformat=dynamic "$work/data.raw" "$out/data.vhdx"
    files+=(data.vhdx)
fi
cd -- "$out"
printf '%s\n' "$rev" > REVISION
sha256sum "${files[@]}" > SHA256SUMS
printf 'Built %s at %s in %s\n' "${files[*]}" "$rev" "$out"
