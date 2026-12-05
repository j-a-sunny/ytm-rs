{ lib,
  stdenvNoCC,
  fetchurl,
  makeWrapper,
  patchelf,

  glibc,
  webkitgtk_4_1,
  gtk3,
  cairo,
  gdk-pixbuf,
  libsoup_3,
  glib,
  glib-networking,
  gsettings-desktop-schemas,
  openssl,
  alsa-lib,
  dbus,
  gcc-unwrapped,
  libx11,
  libxcursor,
  libxrandr,
  libxkbcommon,
  wayland,
  vulkan-loader,
  libGL,
  libayatana-appindicator,
  gst_all_1,

  # Passed in from flake.nix: the release tag's version and the tarball's sha256.
  # .github/workflows/update-flake.yml keeps them in sync with the newest release.
  version,
  sha256,
}:

# Wrap the prebuilt Linux binary from a GitHub release. The binary is built on
# Ubuntu and loads the system's GTK/WebKit/OpenSSL/etc. at run time, so it needs
# none of those to build — but it does need them present. This places the binary
# (plus its .desktop entry and icon) in the Nix store, re-points its dynamic
# loader at Nix's glibc, and points its run-time environment at Nix's copies.
let
  repo = "grapedjuice/ytm-rs";

  # The libraries the binary loads. Some are only resolved transitively at run
  # time (wayland, vulkan-loader, X11, the ayatana tray), so they're listed even
  # though they may not show up as direct NEEDED entries.
  runtimeLibs = [
    webkitgtk_4_1 # libwebkit2gtk-4.1 and libjavascriptcoregtk-4.1
    gtk3
    cairo
    gdk-pixbuf
    libsoup_3
    glib # libglib-2.0, libgio-2.0, libgobject-2.0
    openssl # libssl.so.3, libcrypto.so.3
    alsa-lib
    dbus
    libx11
    libxcursor
    libxrandr
    libxkbcommon
    wayland
    vulkan-loader
    libGL
    libayatana-appindicator
    # The binary's C++ runtime: libstdc++.so.6 and libgcc_s.so.1.
    gcc-unwrapped.lib
    # glib-networking's GIO modules (gnutls, gnomeproxy, libproxy) load against
    # it; what the source build got from wrapGAppsHook3, kept here too.
    glib-networking
    # GStreamer core and its plugin libraries: WebKitGTK plays audio through
    # GStreamer, and the plugins (the ALSA audio sink, the format decoders) are
    # loaded from the paths below against Nix's core.
    gst_all_1.gstreamer
    gst_all_1.gst-plugins-base
    gst_all_1.gst-plugins-good
  ];

  # Nix's glibc, whose loader the binary is repointed to below.
  loader = "${glibc}/lib/ld-linux-x86-64.so.2";

  # glib-networking installs its GIO modules under lib/gio/modules; Nix's glib
  # loads extra modules from GIO_EXTRA_MODULES.
  gioExtraModules = "${glib-networking}/lib/gio/modules";

  # Nix's glib ships no compiled GSettings schema, but gsettings-desktop-schemas
  # does. That is what the source build's GSETTINGS_SCHEMA_DIR pointed at too.
  gsettingsSchemaDir =
    "${gsettings-desktop-schemas}/share/gsettings-schemas/gsettings-desktop-schemas-"
    + gsettings-desktop-schemas.version + "/glib-2.0/schemas";

  # GStreamer's plugin directories. The source build put them on
  # GST_PLUGIN_SYSTEM_PATH_1_0 via wrapGAppsHook3; without the good plugins,
  # sign-in freezes at Google's captcha (#625). GStreamer scans these
  # directories at first run (Nix's packages ship no prebuilt plugin cache).
  gstPluginPaths = lib.concatStringsSep ":" (
    lib.map (pkg: pkg + "/lib/gstreamer-1.0") [
      gst_all_1.gstreamer
      gst_all_1.gst-plugins-base
      gst_all_1.gst-plugins-good
    ]
  );
in
stdenvNoCC.mkDerivation {
  pname = "ytm-rs";
  inherit version;

  nativeBuildInputs = [ makeWrapper patchelf ];

  src = fetchurl {
    url = "https://github.com/${repo}/releases/download/v${version}/ytm-rs-${version}-linux-x86_64.tar.gz";
    inherit sha256;
  };

  # A binary, not source: nothing to patch by hand.
  #

  installPhase = ''
    # The tarball extracts to an inner ytm-rs-<version>-linux-x86_64/ directory,
    # present in the build's working directory.
    base="ytm-rs-${version}-linux-x86_64"
    if [ ! -f "$base/ytm-rs" ]; then base="."; fi

    install -Dm755 "$base/ytm-rs" $out/bin/ytm-rs

    # Menu entry and icon.
    install -Dm644 "$base/ytm-rs.desktop" $out/share/applications/ytm-rs.desktop
    install -Dm644 "$base/ytm-rs.png" $out/share/icons/hicolor/256x256/apps/ytm-rs.png

    # The binary still names Ubuntu's loader (/lib64/ld-linux-x86-64.so.2) as its
    # program interpreter, and NixOS has no such path unless programs.nix-ld is
    # enabled. Repoint it at Nix's glibc loader and take the C runtime from Nix's
    # glibc. patchelf rewrites the in-place copy in $out, not the store's.
    patchelf --set-interpreter ${loader} \
             --set-rpath ${glibc}/lib \
             $out/bin/ytm-rs

    # Load Nix's copies of the app's libraries instead of the system's.
    # G_LD_LIBRARY_PATH was the first attempt, but testing showed the loader
    # ignoring it; LD_LIBRARY_PATH is honoured by glibc for any non-setuid
    # binary and is the established nixpkgs pattern for wrapping prebuilt
    # binaries. makeWrapper's --prefix keeps a user's own LD_LIBRARY_PATH
    # value, with ours searched first.
    wrapProgram $out/bin/ytm-rs \
      --prefix LD_LIBRARY_PATH : "${lib.makeLibraryPath (runtimeLibs ++ [ glibc ])}" \
      --prefix GIO_EXTRA_MODULES : "${gioExtraModules}" \
      --prefix GSETTINGS_SCHEMA_DIR : "${gsettingsSchemaDir}" \
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${gstPluginPaths}"
  '';

  meta = {
    description = "Native YouTube Music client (prebuilt release binary)";
    homepage = "https://github.com/${repo}";
    license = lib.licenses.gpl3Only;
    mainProgram = "ytm-rs";
    platforms = [ "x86_64-linux" ];
  };
}
