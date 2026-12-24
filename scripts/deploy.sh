#!/usr/bin/env bash
# Send one committed revision directly to the guest. No GitHub remote required.
set -euo pipefail
if (( $# < 1 || $# > 2 )) || [[ ${2:-} != '' && $2 != --offline ]]; then
    echo 'Usage: deploy.sh SSH_DESTINATION [--offline]' >&2
    exit 2
fi
host=$1
if [[ ! $host =~ ^([[:alnum:]_.-]+@)?[[:alnum:]][[:alnum:]_.-]*$ || $host == -* ]]; then
    echo 'Use an SSH hostname or user@host; configure ports and jumps in ~/.ssh/config.' >&2
    exit 2
fi
changes=$(git status --porcelain --untracked-files=normal)
if [[ -n $changes ]]; then
    echo 'Commit or stash local work before deploying.' >&2
    exit 1
fi
rev=$(git rev-parse HEAD)
# Never push directly to the checked-out branch. Keep pending objects reachable
# until the guest decides that a fast-forward is safe.
git push --no-follow-tags "ssh://$host/data/workspace" "$rev:refs/workbench/incoming/$rev"
ssh -T "$host" deploy --incoming "$rev" "${2:-}"
