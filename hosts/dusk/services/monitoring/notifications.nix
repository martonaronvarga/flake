{
  config,
  lib,
  inventory,
  ...
}: let
  alertmanagerEnv = "/run/alertmanager/smtp.env";
  inherit (inventory) mail;
in {
  services.prometheus.alertmanager = {
    enable = true;
    listenAddress = "127.0.0.1";
    port = 9093;
    extraFlags = ["--cluster.listen-address="];
    openFirewall = false;
    checkConfig = false;
    environmentFile = alertmanagerEnv;
    configuration = {
      global = {
        smtp_smarthost = "smtp.gmail.com:465";
        smtp_from = "Alertmanager <${mail.sender}>";
        smtp_auth_username = mail.sender;
        smtp_auth_password = "$SMTP_PASSWORD";
        smtp_require_tls = true;
      };
      route = {
        receiver = "discard";
        group_by = ["alertname" "instance"];
        group_wait = "30s";
        group_interval = "5m";
        repeat_interval = "12h";
        routes = [
          {
            receiver = "gmail";
            matchers = ["severity=~\"warning|critical\""];
          }
        ];
      };
      receivers = [
        {
          name = "discard";
        }
        {
          name = "gmail";
          email_configs = [
            {
              to = mail.alertRecipient;
              send_resolved = true;
              headers.Subject = ''{{ if eq .Status "firing" }}[FIRING]{{ else }}[RESOLVED]{{ end }} {{ .CommonLabels.alertname }} on {{ .CommonLabels.instance }}'';
              text = ''
                STATUS: {{ if eq .Status "firing" }}FIRING - ACTION REQUIRED{{ else }}RESOLVED - RECOVERY CONFIRMED{{ end }}
                Alert: {{ .CommonLabels.alertname }}
                Instance: {{ .CommonLabels.instance }}
                Firing: {{ len .Alerts.Firing }}
                Resolved: {{ len .Alerts.Resolved }}
                {{ range .Alerts }}
                Summary: {{ .Annotations.summary }}
                Severity: {{ .Labels.severity }}
                Unit: {{ .Labels.name }}
                Started: {{ .StartsAt }}
                Ended: {{ .EndsAt }}
                {{ end }}
              '';
              html = ''
                <div style="font-family: sans-serif; color: #000; background: #fff; border: 4px solid #000; padding: 20px">
                  <h1 style="margin-top: 0">{{ if eq .Status "firing" }}FIRING - ACTION REQUIRED{{ else }}RESOLVED - RECOVERY CONFIRMED{{ end }}</h1>
                  <p><strong>Alert:</strong> {{ .CommonLabels.alertname }}<br>
                  <strong>Instance:</strong> {{ .CommonLabels.instance }}<br>
                  <strong>Firing:</strong> {{ len .Alerts.Firing }}<br>
                  <strong>Resolved:</strong> {{ len .Alerts.Resolved }}</p>
                  {{ range .Alerts }}
                  <hr style="border: 0; border-top: 2px solid #000">
                  <p><strong>{{ .Annotations.summary }}</strong><br>
                  Severity: {{ .Labels.severity }}<br>
                  Unit: {{ .Labels.name }}<br>
                  Started: {{ .StartsAt }}<br>
                  Ended: {{ .EndsAt }}</p>
                  {{ end }}
                </div>
              '';
            }
          ];
        }
      ];
    };
  };

  systemd = {
    tmpfiles.rules = [
      "d /run/alertmanager 0700 root root -"
    ];

    services = {
      alertmanager-smtp-env = {
        description = "Prepare Alertmanager SMTP environment";
        wantedBy = ["multi-user.target"];
        before = ["alertmanager.service"];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = ''
          install -d -m 0700 -o root -g root /run/alertmanager
          password="$(cat ${lib.escapeShellArg config.age.secrets.forgejo-mailer-password.path})"
          printf 'SMTP_PASSWORD=%s\n' "$password" > ${lib.escapeShellArg alertmanagerEnv}
          chmod 0400 ${lib.escapeShellArg alertmanagerEnv}
        '';
      };

      alertmanager = {
        after = ["alertmanager-smtp-env.service"];
        requires = ["alertmanager-smtp-env.service"];
      };
    };
  };
}
