{
  description = "Single-machine NixOS development workbench for Hyper-V";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      guest = nixpkgs.lib.nixosSystem {
        modules = [
          ./system/configuration.nix
          {
            nixpkgs.hostPlatform = system;
            # An uncommitted checkout cannot be recovered by its revision.
            system.configurationRevision =
              self.rev or (throw "Commit the workbench before deploying it from a Git flake");
          }
        ];
      };
    in
    {
      nixosConfigurations.agent-workbench = guest;
      packages.${system}.default = guest.config.system.build.hypervImage;
      devShells.${system}.default = pkgs.mkShellNoCC {
        packages = with pkgs; [
          btrfs-progs
          gitMinimal
          openssh
          qemu-utils
          shellcheck
          util-linux
        ];
      };
      formatter.${system} = pkgs.nixfmt;
    };
}
