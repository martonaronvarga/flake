{
  health,
  healthMappings,
  text,
  row,
  stat,
  series,
  ...
}: {
  uid = "matrix-service";
  linkTitle = "Matrix";
  title = "Matrix service";
  description = "Continuwuity, discovery, federation, edge/backend latency, and recovery freshness.";
  from = "now-7d";
  panels = [
    (text {
      id = 1;
      title = "Request path";
      y = 0;
      content = "Public client and federation probes traverse Cloudflare and Gloam; the backend probe reaches Continuwuity directly over WireGuard. Well-known probes validate discovery metadata.";
    })
    (row {
      id = 2;
      title = "Current state";
      y = 3;
    })
    (stat {
      id = 3;
      title = "Continuwuity";
      description = "Current homeserver systemd state.";
      expr = "node_systemd_unit_state{name=\"continuwuity.service\",state=\"active\"}";
      x = 0;
      y = 4;
      steps = health;
      mappings = healthMappings;
    })
    (stat {
      id = 4;
      title = "Matrix probe ratio";
      description = "Current success fraction across public and backend checks.";
      expr = "sum(probe_success{job=~\"blackbox-(public|backend)-matrix-.*\"}) / count(probe_success{job=~\"blackbox-(public|backend)-matrix-.*\"})";
      x = 6;
      y = 4;
      unit = "percentunit";
      min = 0;
      max = 1;
      steps = [
        {
          color = "red";
          value = null;
        }
        {
          color = "orange";
          value = 0.99;
        }
        {
          color = "green";
          value = 1;
        }
      ];
    })
    (stat {
      id = 5;
      title = "Database backup age";
      description = "Age of the latest online database backup.";
      expr = "time() - continuwuity_backup_last_success_seconds";
      x = 12;
      y = 4;
      unit = "s";
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "orange";
          value = 86400;
        }
        {
          color = "red";
          value = 129600;
        }
      ];
    })
    (stat {
      id = 6;
      title = "Weekly archives";
      description = "Retained compressed database and media archives.";
      expr = "continuwuity_weekly_archive_count";
      x = 18;
      y = 4;
      steps = [
        {
          color = "red";
          value = null;
        }
        {
          color = "orange";
          value = 1;
        }
        {
          color = "green";
          value = 2;
        }
      ];
    })
    (stat {
      id = 7;
      title = "Matrix endpoint status";
      description = "Public, discovery, federation, support, and backend checks.";
      expr = "probe_success{job=~\"blackbox-(public|backend)-matrix-.*\"}";
      x = 0;
      y = 8;
      w = 24;
      h = 6;
      legend = "{{job}}";
      steps = health;
      mappings = healthMappings;
    })
    (row {
      id = 8;
      title = "Request path";
      y = 14;
    })
    (series {
      id = 9;
      title = "Matrix probe latency";
      description = "End-to-end public and direct-backend latency.";
      expr = "probe_duration_seconds{job=~\"blackbox-(public|backend)-matrix-.*\"}";
      x = 0;
      y = 15;
      w = 24;
      unit = "s";
      legend = "{{job}}";
    })
    (series {
      id = 10;
      title = "Matrix HTTP phases";
      description = "DNS, connect, TLS, processing, and transfer time.";
      expr = "probe_http_duration_seconds{job=~\"blackbox-public-matrix-.*\"}";
      x = 0;
      y = 22;
      unit = "s";
      legend = "{{job}} {{phase}}";
    })
    (series {
      id = 11;
      title = "Matrix availability";
      description = "Success history for every Matrix probe.";
      expr = "probe_success{job=~\"blackbox-(public|backend)-matrix-.*\"}";
      x = 12;
      y = 22;
      unit = "bool";
      min = 0;
      max = 1;
      legend = "{{job}}";
      fill = 20;
    })
    (row {
      id = 12;
      title = "Recovery history";
      y = 29;
    })
    (series {
      id = 13;
      title = "Database backup age";
      description = "Sawtooth age; resets confirm successful maintenance.";
      expr = "time() - continuwuity_backup_last_success_seconds";
      x = 0;
      y = 30;
      unit = "s";
      legend = "database backup";
    })
    (series {
      id = 14;
      title = "Weekly archive age";
      description = "Sawtooth age of the compressed database/media archive.";
      expr = "time() - continuwuity_weekly_archive_last_success_seconds";
      x = 12;
      y = 30;
      unit = "s";
      legend = "weekly archive";
    })
  ];
}
