rec {
  description = "Visual Studio Code extension for the Nemo rule language";

  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-26.05/nixexprs.tar.xz";
    dream2nix = {
      url = "github:nix-community/dream2nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nemo = {
      url = "github:knowsys/nemo/lazer";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nemo,
      dream2nix,
      ...
    }:
    let
      inherit (nixpkgs) lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
        "x86_64-darwin"
      ];
      forAllSystems' = systems: f: lib.genAttrs systems f;
      forAllSystems = forAllSystems' systems;

      perSystem =
        system:
        let
          pkgs = import nixpkgs {
            inherit system;
            overlays = [ nemo.overlays.default ];
          };
          npmMeta = builtins.fromJSON (builtins.readFile ./package.json);
          inherit (npmMeta) version;

          meta = {
            inherit description;
            homepage = npmMeta.repository.url;
          };

          # the extension's sources, with the module `npm run wasm` would build and Nemo's licenses;
          # `vsce` runs the prepublish script, which builds that module, so it is dropped
          nemo-vscode-extension-source =
            config:
            pkgs.runCommandLocal "nemo-vscode-extension-source" { nativeBuildInputs = [ pkgs.jq ]; } ''
              cp -R ${lib.cleanSource ./.} $out
              chmod -R u+w $out
              cp -R ${config.deps.nemo-wasm-web}/lib/node_modules/nemo-wasm $out/wasm
              cat ${nemo}/LICENSE-APACHE ${nemo}/LICENSE-MIT > $out/LICENSE
              jq 'del(.scripts["vscode:prepublish"])' ${./package.json} > $out/package.json
            '';

          nemo-vscode-extension-vsix = dream2nix.lib.evalModules {
            packageSets.nixpkgs = pkgs;

            modules = [
              {
                paths = {
                  projectRoot = ./.;
                  projectRootFile = "flake.nix";
                  package = ./.;
                };
              }

              (
                {
                  lib,
                  config,
                  dream2nix,
                  ...
                }:
                {
                  name = "nemo-vscode-extension-vsix";
                  inherit version;

                  imports = [
                    dream2nix.modules.dream2nix.nodejs-package-lock-v3
                    dream2nix.modules.dream2nix.nodejs-granular-v3
                  ];

                  mkDerivation = {
                    src = nemo-vscode-extension-source config;

                    nativeBuildInputs = [ config.deps.vsce ];

                    installPhase = ''
                      runHook preInstall

                      mkdir -p $out
                      cp nemo-${version}.vsix $out/

                      runHook postInstall
                    '';
                  };

                  deps =
                    { nixpkgs, ... }:
                    {
                      inherit (nixpkgs) vsce;
                      nemo-wasm-web = lib.mkDefault nemo.packages.${system}.nemo-wasm-web;
                    };

                  nodejs-package-lock-v3.packageLockFile = ./package-lock.json;

                  nodejs-granular-v3.buildScript = "npm run compile && vsce package";
                }
              )
            ];
          };
        in
        {
          packages = {
            inherit nemo-vscode-extension-vsix;

            nemo-vscode-extension =
              let
                pname = "nemo";
                publisher = "knowsys";
              in
              pkgs.vscode-utils.buildVscodeExtension {
                inherit version meta pname;
                name = "${pname}-${version}";
                src = "${nemo-vscode-extension-vsix}/${pname}-${version}.vsix";
                vscodeExtUniqueId = "${publisher}.${pname}";
                vscodeExtPublisher = publisher;
                vscodeExtName = pname;

                nativeBuildInputs = [
                  pkgs.jq
                  pkgs.moreutils
                  pkgs.unzip
                ];

                unpackPhase = ''
                  unzip $src
                '';

                # by default, the extension starts the language server of the nemo flake
                preInstall = ''
                  jq '.contributes.configuration.properties."nemo.server.path".default = $s' \
                    --arg s "${pkgs.nemo-language-server}/bin/nemo-language-server" \
                    package.json | sponge package.json
                '';
              };

            default = self.packages.${system}.nemo-vscode-extension;
          };

          devShells.default = dream2nix.lib.evalModules {
            packageSets.nixpkgs = pkgs;

            modules = [
              {
                paths = {
                  projectRoot = ./.;
                  projectRootFile = "flake.nix";
                  package = ./.;
                };
              }

              (
                {
                  lib,
                  config,
                  dream2nix,
                  ...
                }:
                {
                  name = "nemo-vscode-extension-vsix";
                  inherit version;

                  imports = [
                    dream2nix.modules.dream2nix.nodejs-package-lock-v3
                    dream2nix.modules.dream2nix.nodejs-devshell-v3
                  ];

                  mkDerivation = {
                    src = nemo-vscode-extension-source config;

                    nativeBuildInputs = [
                      pkgs.nodejs
                    ];

                    buildPhase = "mkdir $out";
                  };

                  deps = {
                    nemo-wasm-web = lib.mkDefault nemo.packages.${system}.nemo-wasm-web;
                  };

                  nodejs-package-lock-v3.packageLockFile = ./package-lock.json;
                }
              )
            ];
          };

          formatter = pkgs.nixfmt-rfc-style;
        };
      shared = {
        overlays = {
          default =
            final: prev:
            let
              pkgs = self.packages.${final.stdenv.hostPlatform.system};
            in
            {
              inherit (pkgs) nemo-vscode-extension-vsix nemo-vscode-extension;
            };

          nemo = nemo.overlays.default;
        };
      };
    in
    shared
    // (lib.genAttrs [
      "packages"
      "devShells"
      "formatter"
    ] (output: forAllSystems (system: (perSystem system).${output})));
}
