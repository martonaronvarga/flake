{
  health,
  healthMappings,
  text,
  row,
  stat,
  series,
  ...
}: {
  uid = "fleet-overview";
  linkTitle = "Overview";
  title = "Operations overview";
  description = "Active incidents, user-visible endpoints, critical services, and fleet saturation.";
  panels = [
    (text {
      id = 1;
      title = "Start here";
      y = 0;
      content = "**Check alerts and probes first.** If users are affected, open Services. If a node is saturated, open Hosts. If data is at risk, open Storage & backups. Shade is a laptop and may legitimately be absent.";
    })
    (row {
      id = 2;
      title = "Current state";
      y = 3;
    })
    (stat {
      id = 3;
      title = "Firing alerts";
      description = "Prometheus alerts currently firing; zero is healthy.";
      expr = "count(ALERTS{alertstate=\"firing\"})";
      x = 0;
      y = 4;
    })
    (stat {
      id = 4;
      title = "Infrastructure nodes";
      description = "Reachable exporters for dusk, shade, and gloam.";
      expr = "sum(up{job=~\"dusk|shade|gloam\"})";
      x = 6;
      y = 4;
      steps = [
        {
          color = "red";
          value = null;
        }
        {
          color = "orange";
          value = 2;
        }
        {
          color = "green";
          value = 3;
        }
      ];
    })
    (stat {
      id = 5;
      title = "Probe availability";
      description = "Current success ratio across every blackbox probe.";
      expr = "sum(probe_success) / count(probe_success)";
      x = 12;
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
          value = 0.95;
        }
        {
          color = "green";
          value = 1;
        }
      ];
    })
    (stat {
      id = 6;
      title = "Critical services";
      description = "Active fraction of six core dusk services.";
      expr = "sum(node_systemd_unit_state{instance=\"dusk\",name=~\"vaultwarden.service|nginx.service|grafana.service|prometheus.service|forgejo.service|continuwuity.service\",state=\"active\"}) / 6";
      x = 18;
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
    (row {
      id = 7;
      title = "User-visible health";
      y = 8;
    })
    (stat {
      id = 8;
      title = "Endpoint status";
      description = "Current result for each public, origin, and backend check.";
      expr = "probe_success";
      x = 0;
      y = 9;
      w = 24;
      h = 7;
      legend = "{{job}}";
      steps = health;
      mappings = healthMappings;
    })
    (series {
      id = 9;
      title = "Probe latency";
      description = "Compare public versus origin/backend duration to localize slowness.";
      expr = "probe_duration_seconds";
      x = 0;
      y = 16;
      w = 24;
      unit = "s";
      legend = "{{job}}";
    })
    (row {
      id = 10;
      title = "Fleet saturation";
      y = 23;
    })
    (series {
      id = 11;
      title = "CPU utilization";
      description = "Non-idle CPU time normalized across logical cores.";
      expr = "1 - avg by (instance) (rate(node_cpu_seconds_total{mode=\"idle\"}[$__rate_interval]))";
      x = 0;
      y = 24;
      unit = "percentunit";
      min = 0;
      max = 1;
    })
    (series {
      id = 12;
      title = "Memory utilization";
      description = "Used memory after reclaimable cache is accounted for.";
      expr = "1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes";
      x = 12;
      y = 24;
      unit = "percentunit";
      min = 0;
      max = 1;
    })
    (series {
      id = 13;
      title = "Load per core";
      description = "One-minute runnable load normalized by logical CPU count.";
      expr = "node_load1 / on(instance) count by (instance) (node_cpu_seconds_total{mode=\"idle\"})";
      x = 0;
      y = 31;
      min = 0;
    })
    (series {
      id = 14;
      title = "Primary filesystem utilization";
      description = "Used fraction of root filesystems and dusk /persist.";
      expr = "1 - node_filesystem_avail_bytes{mountpoint=~\"/|/persist\",fstype!~\"tmpfs|overlay|squashfs|ramfs\"} / node_filesystem_size_bytes{mountpoint=~\"/|/persist\",fstype!~\"tmpfs|overlay|squashfs|ramfs\"}";
      x = 12;
      y = 31;
      unit = "percentunit";
      min = 0;
      max = 1;
      legend = "{{instance}} {{mountpoint}}";
    })
  ];
}
