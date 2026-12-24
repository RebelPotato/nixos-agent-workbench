# Agent Workbench

A virtual machine with undo for building and running persistent self-modifying agents. Both the operating system and application are defined declaratively in Nix code. This way, a running agent can modify its own code and environment, deploy it, and resume in the new system.

The deployed environment is managed with NixOS generations, and mutable application data can be snapshotted with Snapper. The system also provides restic for data backup. This way we can restore the system to a working state, even if the agent has wrecked its environment. Application data lives on a separate disk, the agent's memory can stay intact when we roll back the system.

See [this minimal agent](examples/pi-durable/README.agent.md) for an example application. Read [README.agent](README.agent.md) for more context.

## License

[MIT](LICENSE)
