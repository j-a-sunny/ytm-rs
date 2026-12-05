{
  description = "Native YouTube Music client";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs =
    { self, nixpkgs }:
    let
      # The dev shell builds the source, which cross-compiles on both Linux
      # arches. The packaged app wraps the prebuilt release binary, which the
      # Release workflow publishes for x86_64 Linux only (a single
      # ytm-rs-<version>-linux-x86_64 tarball), so it's offered on x86_64 only.
      # aarch64 has no release tarball, so its default builds from source
      # instead; on x86_64 the source build is also available as ytm-rs-source.
      devSystems = [ "x86_64-linux" "aarch64-linux" ];

      # The prebuilt Linux binary the flake wraps. .github/workflows/update-flake.yml
      # bumps these to the newest release automatically.
      version = "0.4.1";
      tarballSha256 = "5ea855317c7f54b128fc435ee312cf9135dec3516ac17113ca545620d0924a31";

      forSystems = systems: fn: nixpkgs.lib.genAttrs systems (system: fn system);
      pkgs = system: nixpkgs.legacyPackages.${system};

      sourcePackage = system: (pkgs system).callPackage ./linux/package.nix { };
      releasePackage =
        system:
        (pkgs system).callPackage ./linux/release.nix {
          inherit version;
          sha256 = tarballSha256;
        };
    in
    {
      packages =
        {
          # The prebuilt release binary, wrapped with its GTK/WebKit runtime.
          x86_64-linux = {
            ytm-rs = releasePackage "x86_64-linux";
            # The source build, for anyone who wants to compile it themselves.
            ytm-rs-source = sourcePackage "x86_64-linux";
            default = self.packages.x86_64-linux.ytm-rs;
          };
          # No release tarball for aarch64 Linux: build from source.
          aarch64-linux = {
            ytm-rs = sourcePackage "aarch64-linux";
            default = self.packages.aarch64-linux.ytm-rs;
          };
        };
      apps =
        {
          "x86_64-linux".default = {
            type = "app";
            program = "${self.packages.x86_64-linux.ytm-rs}/bin/ytm-rs";
          };
          "aarch64-linux".default = {
            type = "app";
            program = "${self.packages.aarch64-linux.ytm-rs}/bin/ytm-rs";
          };
        };
      devShells = forSystems devSystems (system: {
        default = (pkgs system).mkShell {
          packages = with (pkgs system); [
            stdenv
            rustc
            cargo
            cargo-auditable
            clippy
            pkg-config
            wrapGAppsHook3

            webkitgtk_4_1
            gtk3
            cairo
            gdk-pixbuf
            libsoup_3
            glib
            openssl
            dbus
            alsa-lib
          ];
          # The shell's OpenSSL, not the copy other Linux builds compile in (Cargo.toml).
          OPENSSL_NO_VENDOR = "1";
          LD_LIBRARY_PATH = (pkgs system).lib.makeLibraryPath (
            with (pkgs system);
            [
              wayland
              libxkbcommon
              vulkan-loader
              libGL
              libayatana-appindicator
              libx11
              libxcursor
              libxrandr
            ]
          );
        };
      });
    };
}
