{
  description = "Homelab flake";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixos.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixos";
    };
  };

  outputs =
    {
      nixpkgs,
      nixos,
      disko,
      ...
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
    in
    {
      nixosConfigurations.baka = nixos.lib.nixosSystem {
        modules = [
          disko.nixosModules.disko
          ./infrastructure/nixos/configuration.nix
        ];
      };

      nixosConfigurations.aho = nixos.lib.nixosSystem {
        modules = [
          disko.nixosModules.disko
          ./infrastructure/nixos/aho/configuration.nix
        ];
      };

      devShells = nixpkgs.lib.genAttrs systems (
        system:
        let
          pkgs = import nixpkgs { inherit system; };
          validation = with pkgs; [
            actionlint
            ansible
            ansible-lint
            secretspec
            shellcheck
            tflint
          ];

          security = with pkgs; [
            conftest
            trivy
            zizmor
          ];

          formatters = with pkgs; [
            grafana-alloy
            nixfmt
            opentofu
            prettier
            ruff
            shfmt
            taplo
            treefmt
            yamlfmt
          ];

          utilities = with pkgs; [
            go-task
            jq
            python3
            yq-go
          ];
        in
        {
          ci = pkgs.mkShell {
            packages = validation ++ security ++ formatters ++ utilities;
          };

          default = pkgs.mkShell {
            INCUS_REMOTE = "homelab";
            INCUS_PROJECT = "homelab";
            shellHook = ''
              export TF_PLUGIN_CACHE_DIR="''${XDG_CACHE_HOME:-$HOME/.cache}/opentofu/plugins"
              mkdir -p "$TF_PLUGIN_CACHE_DIR"
              # nixos-rebuild-ng propagates upstream nix; keep the system nix first.
              [ -x /nix/var/nix/profiles/default/bin/nix ] && export PATH="/nix/var/nix/profiles/default/bin:$PATH"
            '';
            packages =
              validation
              ++ security
              ++ formatters
              ++ utilities
              ++ pkgs.lib.optionals pkgs.stdenv.hostPlatform.isLinux [
                pkgs.incus.client
                pkgs.nixos-anywhere
                pkgs.nixos-rebuild-ng
              ]
              ++ (with pkgs; [
                age
                ansible-language-server
                bash-language-server
                nil
                openssl
                pre-commit
                pyright
                sops
                tofu-ls
                uv
                yaml-language-server
              ]);
          };
        }
      );
    };
}
