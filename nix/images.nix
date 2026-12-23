{
  pkgs,
  dirge,
  corporateCaFiles,
}:

let
  inherit (pkgs) dockerTools lib;

  uid = "1000";

  cacert = pkgs.cacert.override { extraCertificateFiles = corporateCaFiles; };

  allowlist = lib.filter (l: l != "" && !lib.hasPrefix "#" l) (
    map lib.trim (lib.splitString "\n" (builtins.readFile ../allowlist.txt))
  );

  dirgeConfig = pkgs.writeTextDir "etc/dirge/config.json" (
    builtins.toJSON {
      provider = "datacom-modelhub-local-slm";
      max_tokens = 32768;
      providers.datacom-modelhub-local-slm = {
        provider_type = "openai";
        base_url = "https://uat-api-a4dqc5a8exc6gxbf.a03.azurefd.net/v1";
        api_key_env = "MODELHUB_QWEN_APIKEY";
        model = "qwen";
        context_window = 204800;
      };
      # The container is the security boundary, so don't prompt for every action.
      default_permission_mode = "yolo";
      # The default Exa MCP server and the web tools would only fail at the proxy.
      mcp_servers = { };
      tools = {
        websearch = false;
        webfetch = false;
      };
    }
  );

  gitConfig = pkgs.writeTextDir "etc/gitconfig" ''
    [safe]
      directory = *
    [user]
      name = dirge (agent-sandbox)
      email = dirge@agent-sandbox.invalid
    [init]
      defaultBranch = main
  '';

  squidConfig = pkgs.writeTextDir "etc/squid/squid.conf" ''
    http_port 3128

    acl allowed dstdomain ${lib.concatStringsSep " " allowlist}
    acl SSL_ports port 443
    acl CONNECT method CONNECT

    http_access deny CONNECT !SSL_ports
    http_access allow allowed
    http_access deny all

    cache deny all
    pid_filename none
    logfile_rotate 0
    access_log stdio:/dev/stdout
    cache_log /dev/stderr
  '';
in
{
  agent = dockerTools.buildLayeredImage {
    name = "agent-sandbox-dirge";
    contents = with pkgs; [
      dirge
      bashInteractive
      coreutils
      findutils
      diffutils
      gnugrep
      gnused
      gawk
      gnutar
      gzip
      patch
      less
      which
      procps
      git
      ripgrep
      fd
      jq
      curl
      cacert
      dockerTools.binSh
      dockerTools.usrBinEnv
      (dockerTools.fakeNss.override {
        extraPasswdLines = [ "agent:x:${uid}:${uid}:agent:/home/agent:/bin/bash" ];
        extraGroupLines = [ "agent:x:${uid}:" ];
      })
      dirgeConfig
      gitConfig
    ];
    fakeRootCommands = ''
      mkdir -p ./home/agent/.local/share/dirge ./work ./tmp
      chown -R ${uid}:${uid} ./home/agent ./work
      chmod 1777 ./tmp
    '';
    config = {
      User = "${uid}:${uid}";
      WorkingDir = "/work";
      Entrypoint = [ "dirge" ];
      Env = [
        "HOME=/home/agent"
        "PATH=/bin:/usr/bin"
        "TERM=xterm-256color"
        "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
        "GIT_CONFIG_SYSTEM=/etc/gitconfig"
        "DIRGE_CONFIG_DIR=/etc/dirge"
        "DIRGE_DATA_DIR=/home/agent/.local/share/dirge"
      ];
    };
  };

  proxy = dockerTools.buildLayeredImage {
    name = "agent-sandbox-proxy";
    contents = [
      pkgs.squid
      dockerTools.fakeNss
      squidConfig
    ];
    fakeRootCommands = ''
      mkdir -p ./tmp
      chmod 1777 ./tmp
    '';
    config = {
      User = "65534:65534";
      Entrypoint = [
        "squid"
        "-N"
        "-f"
        "/etc/squid/squid.conf"
      ];
    };
  };
}
