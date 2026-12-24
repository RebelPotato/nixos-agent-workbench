# Pi Durable handoff example

This is the v3 reader, not part of the default VM. It adapts Pi Durable's [real model example](https://github.com/earendil-works/pi/blob/44c44ee2188c2ff9de33e815408415327e336918/packages/durable/test/examples/15-real-model.ts) to SQLite and the OpenAI Responses API on Sub2API. V1 and v2 were temporary deployment experiments: each committed the next version in the guest and requested activation via a separate systemd unit. The reader cannot deploy software. Its only tool reads two columns from a local SQLite table.

Build from the repository root on x86_64 Linux:

```sh
nix build --impure --expr 'let wb = builtins.getFlake (toString ./.); in import ./examples/pi-durable { pkgs = wb.inputs.nixpkgs.legacyPackages.x86_64-linux; }'
```

Run in a private state directory outside the checkout. Point `SUB2API_BASE_URL` at the provider's API base including `/v1`. Supply a dedicated key through systemd `LoadCredential=sub2api-key:/etc/secrets/sub2api-key` or set `CREDENTIALS_DIRECTORY` to an existing private directory containing `sub2api-key`. Use TLS or an appropriate private transport. Do not put credentials in Nix expressions or arguments.

To try it without the earlier versions, start from the repository root and simulate their handoff in a fresh directory with the SQLite CLI:

```sh
set -eu
agent=$PWD/result/bin/pi-example
umask 077
state=$(mktemp -d)
cd "$state"
sqlite3 handoff.sqlite <<'SQL'
CREATE TABLE handoff(version INTEGER PRIMARY KEY, marker TEXT NOT NULL);
INSERT INTO handoff VALUES (1, hex(randomblob(8))), (2, hex(randomblob(8)));
SQL
"$agent" handoff-1 'Use read_handoff and return both versions and their markers.'
"$agent" follow-up-1 'Without tools, repeat the first marker from your previous answer.'
```

Each invocation reopens `agent.sqlite` in the working directory. Use one process at a time. Reuse the same request ID only when retrying the same input; a completed submission returns its existing answer. The provider receives the prompt, conversation context and tool results. Use synthetic data for the example.
