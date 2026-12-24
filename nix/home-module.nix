{ package }:
{ config, lib, ... }:
let
  cfg = config.agent-sandbox;
in
{
  options.agent-sandbox = {
    enable = lib.mkEnableOption "the agent-sandbox launcher";

    package = lib.mkOption {
      type = lib.types.package;
      default = package;
      defaultText = lib.literalMD "the agent-sandbox flake's launcher";
      description = "The agent-sandbox launcher package.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ cfg.package ];
  };
}
