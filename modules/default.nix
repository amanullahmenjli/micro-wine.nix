{ config, options, lib, pkgs, ... }:

let
  inherit (lib) mkOption types;
  runtimeName = config.executableName;
  # quoted for the launcher, and again for the command that writes it
  quoted = text: lib.escapeShellArg "'${lib.replaceStrings [ "'" ] [ "'\\''" ] text}'";
  launcher = { name, passthru ? { } }: pkgs.runCommandLocal name
    {
      inherit (config) pname version;
      inherit passthru;
      meta = { mainProgram = runtimeName; platforms = lib.platforms.darwin; } // config.meta;
    }
    ''
      mkdir -p $out/bin
      substitute ${../runtime/launcher.sh} $out/bin/${lib.escapeShellArg runtimeName} \
        --subst-var-by bash ${pkgs.bashNonInteractive} \
        --subst-var-by coreutils ${pkgs.coreutils} \
        --subst-var-by awk ${pkgs.gawk} \
        --subst-var-by sed ${pkgs.gnused} \
        --subst-var-by name ${quoted runtimeName} \
        --subst-var-by wine ${quoted config.wine.path} \
        --subst-var-by template ${config.template} \
        --subst-var-by retina ${quoted (if lib.elem "display" config.features && pkgs.stdenv.hostPlatform.isDarwin then "yes" else "")} \
        --subst-var-by displayScale ${if lib.elem "display" config.features then lib.escapeShellArg (toString config.display.scale) else "1"} \
        --subst-var-by user ${quoted (if config.user.fromHost then "" else config.user.name)}
      chmod +x $out/bin/${lib.escapeShellArg runtimeName}
      ${pkgs.bash}/bin/bash -n $out/bin/${lib.escapeShellArg runtimeName}
    '';
  userIsSet = options.user.name.highestPrio < (lib.mkOptionDefault null).priority;
in
{
  imports = [ ../features ./dlls.nix ./files.nix ./registry.nix ./user.nix ./wine.nix ];

  options = {
    pname = mkOption { type = types.str; description = "Name of the package, and of its command."; };
    version = mkOption { type = types.str; description = "Version of the package."; };
    executableName = mkOption { type = types.str; default = config.pname; defaultText = "pname"; description = "Name of the command."; };
    program = mkOption {
      type = types.str;
      example = "app/Program.exe";
      description = "The Windows program to start, as a path on the C: drive.";
    };
    meta = mkOption { type = types.attrs; default = { }; description = "The package's meta."; };

    spec = mkOption { type = types.package; internal = true; readOnly = true; description = "The options that the template is made of, as JSON."; };
    template = mkOption { type = types.package; internal = true; readOnly = true; description = "What each run's Wine folder starts from."; };
    package = mkOption { type = types.package; internal = true; readOnly = true; description = "The result."; };
  };

  config = {
    spec = pkgs.writeText "${config.pname}-spec.json" (builtins.toJSON {
      inherit (config) program registry;
      inherit (config.wine) enable32Bit;
      display = lib.elem "display" config.features;
      com = map lib.toLower config.wine.com;
      inherit (config) without;
      disabled = lib.attrNames (lib.filterAttrs (_: v: v == "disabled") config.dlls);
      orders = lib.filterAttrs (_: v: v == "native" || v == "builtin") config.dlls;
      dlls = lib.mapAttrs (_: map (file: "${file}")) (lib.filterAttrs (_: lib.isList) config.dlls);
      # to tell a DLL that the small Wine leaves out from one that no Wine has
      wine = "${config.wine.fullPath}/lib/wine";
      files = lib.mapAttrs (_: f: { inherit (f) mode bind type; source = if f.source == null then null else "${f.source}"; }) config.files;
      user = if config.user.fromHost then null else config.user.name;
    });

    template = pkgs.runCommandLocal "${config.pname}-template"
      { nativeBuildInputs = [ pkgs.python3Minimal pkgs.rizin ]; }
      ''
        HOME=$TMPDIR python3 -I ${../runtime}/template.py ${config.spec} "$out"
      '';

    package = lib.throwIf (config.user.fromHost && userIsSet) "micro-wine: set user.name or user.fromHost, not both" (launcher {
      name = "${config.pname}-${config.version}";
      passthru = {
        inherit config;
        inherit (config) template;
        wine = config.wine.package;
      };
    });
  };
}
