{ pkgs }:
let
  nodejs = pkgs.nodejs_24;
  modules = pkgs.importNpmLock.buildNodeModules {
    inherit nodejs;
    npmRoot = ./.;
    derivationArgs.npmFlags = [ "--ignore-scripts" ];
  };
  app = pkgs.runCommand "pi-durable-example" { } ''
    mkdir -p $out
    cp ${./agent.ts} $out/agent.ts
    cp ${./package.json} $out/package.json
    ln -s ${modules}/node_modules $out/node_modules
  '';
in
pkgs.writeShellScriptBin "pi-example" ''
  exec ${nodejs}/bin/node ${app}/agent.ts "$@"
''
