# Development Rules

- Read [the workbench guide](README.agent.md) before changing deployment or storage.
- Keep the VM focused on one application. Put NixOS modules in `system/` and application code in `app/`. Prefer native NixOS and systemd features over custom infrastructure.
- Keep state in `/data/state` and secrets in `/etc/secrets`, outside Git and the Nix store. Never format the data disk during a system reinstall.
- Use short-lived branches. Rebase and squash related work before fast-forwarding `main`. Never rewrite shared or deployed commits.
- Format Nix with `nixfmt` and run ShellCheck on Bash scripts. Validate a clean commit with `nix flake check --no-update-lock-file`.
- Use `deploy` inside the guest. If interrupted, check the deployment journal and active revision before retrying. System rollback does not undo data migrations.
