{
  description = "KiroshiNav - Kiroshi Optics AR navigation and 3D AudioXL tracer for Cyberpunk 2077";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs = {
    self,
    nixpkgs,
  }: let
    systems = [
      "x86_64-linux"
      "aarch64-linux"
      "x86_64-darwin"
      "aarch64-darwin"
    ];
    forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
  in {
    devShells = forAllSystems (pkgs: {
      default = pkgs.mkShell {
        packages = with pkgs; [
          luajit
          rsync
          zip
        ];
      };
    });

    formatter = forAllSystems (pkgs: pkgs.alejandra);
  };
}
