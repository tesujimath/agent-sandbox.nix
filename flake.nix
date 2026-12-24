{
  description = "Run the dirge coding agent in a network-restricted Docker sandbox on Colima";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    dirge = {
      url = "github:dirge-code/dirge";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Zscaler intercepts TLS, so the agent must trust the corporate roots.
    infra = {
      url = "git+ssh://datacom@datacom.ghe.com/Datacom-Smartly/devtools-infra.nix";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      dirge,
      infra,
    }:
    let
      linux = "aarch64-linux";
      darwin = "aarch64-darwin";
      lpkgs = nixpkgs.legacyPackages.${linux};
      dpkgs = nixpkgs.legacyPackages.${darwin};

      images = import ./nix/images.nix {
        pkgs = lpkgs;
        # nixpkgs' cargoSetupHook now sets LIBSQLITE3_SYS_USE_PKG_CONFIG=1, so
        # rusqlite's bundled SQLite is ignored and the system one is needed.
        # dirge's own pin predates this; drop once upstream adds sqlite.
        dirge = dirge.packages.${linux}.default.overrideAttrs (old: {
          nativeBuildInputs = old.nativeBuildInputs ++ [ lpkgs.pkg-config ];
          buildInputs = (old.buildInputs or [ ]) ++ [ lpkgs.sqlite ];
        });
        corporateCaFiles = [
          "${infra}/certs/corporate-ca.pem"
          "${infra}/certs/zscaler-intermediate.pem"
        ];
      };
    in
    {
      packages.${linux} = images;

      packages.${darwin}.default = dpkgs.writeShellApplication {
        name = "agent-sandbox";
        runtimeInputs = [
          dpkgs.colima
          dpkgs.docker-client
          dpkgs.docker-compose
        ];
        runtimeEnv = {
          AGENT_IMAGE_TARBALL = images.agent;
          PROXY_IMAGE_TARBALL = images.proxy;
          AGENT_IMAGE = "${images.agent.imageName}:${images.agent.imageTag}";
          PROXY_IMAGE = "${images.proxy.imageName}:${images.proxy.imageTag}";
          COMPOSE_FILE = ./compose.yml;
        };
        text = builtins.readFile ./agent-sandbox.sh;
      };

      apps.${darwin}.default = {
        type = "app";
        program = "${self.packages.${darwin}.default}/bin/agent-sandbox";
      };

      homeManagerModules.default = import ./nix/home-module.nix {
        package = self.packages.${darwin}.default;
      };

      formatter.${darwin} = dpkgs.nixfmt-rfc-style;
    };
}
