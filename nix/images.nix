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

  # oMLX on the Mac. Colima's VM resolves host.lima.internal to the Mac's
  # loopback, so only the proxy may reach it, and only on this port.
  omlx = {
    host = "host.lima.internal";
    port = 8000;
  };

  dirgeConfig = pkgs.writeTextDir "etc/dirge/config.json" (
    builtins.toJSON {
      provider = "omlx";
      max_tokens = 32768;
      providers = {
        omlx = {
          provider_type = "openai";
          base_url = "http://${omlx.host}:${toString omlx.port}/v1";
          api_key_env = "LOCALHOST_OMLX_APIKEY";
          model = "Qwen4-35B-A3B-oQ4e-mtp";
          context_window = 204800;
          # Plaintext only between the proxy and the Mac's loopback.
          allow_insecure = true;
        };
        datacom-modelhub-local-slm = {
          provider_type = "openai";
          base_url = "https://uat-api-a4dqc5a8exc6gxbf.a03.azurefd.net/v1";
          api_key_env = "MODELHUB_QWEN_APIKEY";
          model = "qwen";
          context_window = 204800;
        };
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

  squidCommon = ''
    http_port 3128

    acl CONNECT method CONNECT
    acl omlx dstdomain -n ${omlx.host}
    acl omlx_port port ${toString omlx.port}
  '';

  squidTail = ''
    cache deny all
    pid_filename none
    logfile_rotate 0
    access_log stdio:/dev/stdout
    cache_log /dev/stderr
  '';

  # compose.yml picks one by name: allowlist or open.
  allowlistSquidConfig = pkgs.writeTextDir "etc/squid/allowlist.conf" ''
    ${squidCommon}
    acl allowed dstdomain ${lib.concatStringsSep " " allowlist}
    acl SSL_ports port 443

    http_access allow CONNECT allowed SSL_ports
    # host.lima.internal is the Mac's loopback, so allow only oMLX's port.
    http_access allow !CONNECT omlx omlx_port
    http_access deny all

    ${squidTail}
  '';

  # Any public host, but nothing that resolves to the Mac, the VM, the LAN or
  # corporate networks. `dst` checks every address a name resolves to.
  openSquidConfig = pkgs.writeTextDir "etc/squid/open.conf" ''
    ${squidCommon}
    acl web_ports port 80 443
    acl SSL_ports port 443
    acl non_public dst 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.0.0.0/24 192.168.0.0/16 198.18.0.0/15 224.0.0.0/3 ::/128 ::1 fc00::/7 fe80::/10 ff00::/8

    http_access allow !CONNECT omlx omlx_port
    http_access deny non_public
    http_access deny CONNECT !SSL_ports
    http_access allow web_ports
    http_access deny all

    ${squidTail}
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
      mkdir -p ./home/agent/.local/share/dirge ./tmp
      chown -R ${uid}:${uid} ./home/agent
      chmod 1777 ./tmp
    '';
    config = {
      User = "${uid}:${uid}";
      WorkingDir = "/home/agent";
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
      allowlistSquidConfig
      openSquidConfig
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
      ];
      Cmd = [ "/etc/squid/allowlist.conf" ];
    };
  };
}
