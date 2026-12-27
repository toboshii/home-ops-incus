# Applies merged changes to baka, and compares baka with main every hour.
{ config, pkgs, ... }:
let
  secrets = ../../secrets/production.sops.env;
  # baka's SSH host key is a SOPS recipient, so no other key is needed.
  hostKey = "/etc/ssh/ssh_host_ed25519_key";
  trigger = "/run/webhook/homeops";
  netopsTrigger = "/run/webhook/netops";
  command = "${pkgs.python3}/bin/python3 ${./homeops-deploy/reconcile.py}";
  path = [
    config.nix.package
    config.services.tailscale.package
    config.virtualisation.incus.package
    pkgs.diffutils
    pkgs.git
    pkgs.python3
    pkgs.sops
  ];
  environment = {
    CHECK_DELETIONS = "${../../operations/scripts/check-deletions.py}";
    HOME = "/var/lib/homeops-deploy";
    PYTHONUNBUFFERED = "1";
    SECRETS_FILE = "${secrets}";
    SOPS_AGE_SSH_PRIVATE_KEY_FILE = hostKey;
  };
in
{
  systemd.services.homeops-deploy = {
    inherit environment path;
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "incus.service"
    ];
    # A switch must not stop a running apply.
    restartIfChanged = false;
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "homeops-deploy";
      StateDirectoryMode = "0700";
      # A killed apply can leave objects that are not in the state.
      TimeoutStartSec = "infinity";
      TimeoutStopSec = "15min";
      ExecStart = command;
    };
  };

  # Started by homeops-deploy before it keeps a new system.
  systemd.services.homeops-deploy-check = {
    inherit environment path;
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "3min";
      ExecStart = "${command} --check";
    };
  };

  # GitHub does not repeat a webhook that failed.
  systemd.timers.homeops-deploy = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitInactiveSec = "10min";
    };
  };

  systemd.paths.homeops-deploy = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathChanged = trigger;
  };

  systemd.paths.netops-webhook = {
    wantedBy = [ "paths.target" ];
    pathConfig.PathChanged = netopsTrigger;
  };

  # Wakes the loop in the netops-deploy container, which also polls.
  systemd.services.netops-webhook = {
    environment.HOME = "/var/lib/homeops-deploy";
    serviceConfig = {
      Type = "oneshot";
      TimeoutStartSec = "1min";
      ExecStart = "${config.virtualisation.incus.clientPackage}/bin/incus exec netops-deploy --project homelab -- touch /run/netops-webhook";
    };
  };

  # The webhook can only touch a file; the service fetches main and checks CI itself.
  services.webhook = {
    enable = true;
    ip = "127.0.0.1";
    verbose = false;
    hooksTemplated.homeops = ''
      {
        "id": "homeops",
        "execute-command": "${pkgs.coreutils}/bin/touch",
        "pass-arguments-to-command": [{ "source": "string", "name": "${trigger}" }],
        "trigger-rule": {
          "and": [
            {
              "match": {
                "type": "payload-hmac-sha256",
                "secret": "{{ credential "secret" | js }}",
                "parameter": { "source": "header", "name": "X-Hub-Signature-256" }
              }
            },
            {
              "or": [
                {
                  "and": [
                    {
                      "match": {
                        "type": "value",
                        "value": "checks",
                        "parameter": { "source": "payload", "name": "workflow_run.name" }
                      }
                    },
                    {
                      "match": {
                        "type": "value",
                        "value": "success",
                        "parameter": { "source": "payload", "name": "workflow_run.conclusion" }
                      }
                    },
                    {
                      "match": {
                        "type": "value",
                        "value": "main",
                        "parameter": { "source": "payload", "name": "workflow_run.head_branch" }
                      }
                    }
                  ]
                },
                {
                  "match": {
                    "type": "regex",
                    "regex": "(?i)^\\s*approve\\s*$",
                    "parameter": { "source": "payload", "name": "comment.body" }
                  }
                }
              ]
            }
          ]
        }
      }
    '';
    hooksTemplated.netops = ''
      {
        "id": "netops",
        "execute-command": "${pkgs.coreutils}/bin/touch",
        "pass-arguments-to-command": [{ "source": "string", "name": "${netopsTrigger}" }],
        "trigger-rule": {
          "and": [
            {
              "match": {
                "type": "payload-hmac-sha256",
                "secret": "{{ credential "secret" | js }}",
                "parameter": { "source": "header", "name": "X-Hub-Signature-256" }
              }
            },
            {
              "match": {
                "type": "value",
                "value": "Check",
                "parameter": { "source": "payload", "name": "workflow_run.name" }
              }
            },
            {
              "match": {
                "type": "value",
                "value": "success",
                "parameter": { "source": "payload", "name": "workflow_run.conclusion" }
              }
            },
            {
              "match": {
                "type": "value",
                "value": "main",
                "parameter": { "source": "payload", "name": "workflow_run.head_branch" }
              }
            }
          ]
        }
      }
    '';
  };

  systemd.services.webhook = {
    requires = [ "webhook-secret.service" ];
    after = [ "webhook-secret.service" ];
    serviceConfig = {
      RuntimeDirectory = "webhook";
      LoadCredential = "secret:/run/webhook-secret/secret";
    };
  };

  systemd.services.webhook-secret = {
    environment.SOPS_AGE_SSH_PRIVATE_KEY_FILE = hostKey;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      RuntimeDirectory = "webhook-secret";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
    };
    script = ''
      ${pkgs.sops}/bin/sops decrypt --extract '["HOMEOPS_DEPLOY_WEBHOOK_SECRET"]' ${secrets} >/run/webhook-secret/secret
    '';
  };

  # Publishes only these paths. Tailscale keeps the setting.
  systemd.services.webhook-funnel = {
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "tailscaled.service"
      "tailscaled-autoconnect.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "1min";
    };
    script = ''
      ${config.services.tailscale.package}/bin/tailscale funnel --bg --https=443 --set-path=/homeops http://127.0.0.1:${toString config.services.webhook.port}/hooks/homeops
      ${config.services.tailscale.package}/bin/tailscale funnel --bg --https=443 --set-path=/netops http://127.0.0.1:${toString config.services.webhook.port}/hooks/netops
    '';
  };
}
