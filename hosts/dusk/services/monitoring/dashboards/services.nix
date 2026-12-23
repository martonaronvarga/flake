{
  health,
  healthMappings,
  text,
  row,
  stat,
  series,
  ...
}: {
  uid = "service-health";
  linkTitle = "Services";
  title = "Service health";
  description = "User-visible success, edge versus backend latency, HTTP phases, TLS lifetime, and dusk service state.";
  panels = [
    (text {
      id = 1;
      title = "Troubleshooting path";
      y = 0;
      content = "A failed **public** probe means the user path is broken. A healthy origin with a failed public probe points toward DNS/CDN/TLS; a failed origin points toward Gloam, WireGuard, or Dusk. Matrix also has a direct backend probe.";
    })
    (row {
      id = 2;
      title = "Current service state";
      y = 3;
    })
    (stat {
      id = 3;
      title = "Dusk services";
      description = "Active state for every critical dusk service.";
      expr = "node_systemd_unit_state{instance=\"dusk\",name=~\"vaultwarden.service|nginx.service|grafana.service|prometheus.service|forgejo.service|continuwuity.service\",state=\"active\"}";
      x = 0;
      y = 4;
      w = 24;
      h = 5;
      legend = "{{name}}";
      steps = health;
      mappings = healthMappings;
    })
    (stat {
      id = 4;
      title = "Public and origin probes";
      description = "Current result of every service probe.";
      expr = "probe_success";
      x = 0;
      y = 9;
      w = 24;
      h = 7;
      legend = "{{job}}";
      steps = health;
      mappings = healthMappings;
    })
    (row {
      id = 5;
      title = "Availability and latency";
      y = 16;
    })
    (series {
      id = 6;
      title = "Probe availability";
      description = "One is success and zero is failure at each probe interval.";
      expr = "probe_success";
      x = 0;
      y = 17;
      unit = "bool";
      min = 0;
      max = 1;
      legend = "{{job}}";
      fill = 20;
    })
    (series {
      id = 7;
      title = "Probe latency";
      description = "Full probe duration; compare public and origin variants.";
      expr = "probe_duration_seconds";
      x = 12;
      y = 17;
      unit = "s";
      legend = "{{job}}";
    })
    (series {
      id = 8;
      title = "HTTP phase duration";
      description = "DNS, connect, TLS, processing, and transfer time for public probes.";
      expr = "probe_http_duration_seconds{job=~\"blackbox-public-.*\"}";
      x = 0;
      y = 24;
      unit = "s";
      legend = "{{job}} {{phase}}";
    })
    (series {
      id = 9;
      title = "HTTP response status";
      description = "Final status code returned by each HTTP probe.";
      expr = "probe_http_status_code";
      x = 12;
      y = 24;
      legend = "{{job}}";
      fill = 0;
    })
    (row {
      id = 10;
      title = "TLS";
      y = 31;
    })
    (stat {
      id = 11;
      title = "Certificate lifetime remaining";
      description = "Days until the earliest certificate in each TLS chain expires.";
      expr = "(probe_ssl_earliest_cert_expiry - time()) / 86400";
      x = 0;
      y = 32;
      w = 24;
      h = 6;
      unit = "d";
      legend = "{{job}}";
      steps = [
        {
          color = "red";
          value = null;
        }
        {
          color = "orange";
          value = 21;
        }
        {
          color = "green";
          value = 30;
        }
      ];
    })
  ];
}
