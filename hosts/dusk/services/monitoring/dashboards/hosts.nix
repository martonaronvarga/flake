{
  green,
  health,
  healthMappings,
  nodeVariable,
  text,
  row,
  stat,
  series,
  ...
}: {
  uid = "host-resources";
  linkTitle = "Hosts";
  title = "Host resources";
  description = "USE-oriented CPU, memory, storage, network, thermal, power, and uptime drill-down.";
  variables = [nodeVariable];
  panels = [
    (text {
      id = 1;
      title = "Scope";
      y = 0;
      content = "Choose nodes above. **Utilization** shows how busy a resource is, **saturation** shows queued work, and error rates show faults. Rate queries use Grafana's adaptive `$__rate_interval`.";
    })
    (row {
      id = 2;
      title = "At a glance";
      y = 3;
    })
    (stat {
      id = 3;
      title = "Exporter status";
      description = "Prometheus scrape state for selected nodes.";
      expr = "up{job=~\"dusk|shade|gloam\",instance=~\"$node\"}";
      x = 0;
      y = 4;
      w = 8;
      steps = health;
      mappings = healthMappings;
    })
    (stat {
      id = 4;
      title = "Uptime";
      description = "Elapsed time since each node booted.";
      expr = "time() - node_boot_time_seconds{instance=~\"$node\"}";
      x = 8;
      y = 4;
      w = 8;
      unit = "s";
      steps = green;
      colorMode = "value";
    })
    (stat {
      id = 5;
      title = "Maximum temperature";
      description = "Highest positive hardware-monitor temperature per node.";
      expr = "max by (instance) (node_hwmon_temp_celsius{instance=~\"$node\"} > 0)";
      x = 16;
      y = 4;
      w = 8;
      unit = "celsius";
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "orange";
          value = 75;
        }
        {
          color = "red";
          value = 90;
        }
      ];
    })
    (row {
      id = 6;
      title = "CPU and memory";
      y = 8;
    })
    (series {
      id = 7;
      title = "CPU utilization";
      description = "Non-idle CPU percentage by node.";
      expr = "1 - avg by (instance) (rate(node_cpu_seconds_total{instance=~\"$node\",mode=\"idle\"}[$__rate_interval]))";
      x = 0;
      y = 9;
      unit = "percentunit";
      min = 0;
      max = 1;
    })
    (series {
      id = 8;
      title = "Load per CPU core";
      description = "Sustained values above 1 indicate queued work.";
      expr = "node_load1{instance=~\"$node\"} / on(instance) count by (instance) (node_cpu_seconds_total{instance=~\"$node\",mode=\"idle\"})";
      x = 12;
      y = 9;
      min = 0;
    })
    (series {
      id = 9;
      title = "Memory utilization";
      description = "Used memory after reclaimable cache.";
      expr = "1 - node_memory_MemAvailable_bytes{instance=~\"$node\"} / node_memory_MemTotal_bytes{instance=~\"$node\"}";
      x = 0;
      y = 16;
      unit = "percentunit";
      min = 0;
      max = 1;
    })
    (series {
      id = 10;
      title = "Swap utilization";
      description = "Used swap on nodes with swap configured.";
      expr = "(1 - node_memory_SwapFree_bytes{instance=~\"$node\"} / node_memory_SwapTotal_bytes{instance=~\"$node\"}) and node_memory_SwapTotal_bytes{instance=~\"$node\"} > 0";
      x = 12;
      y = 16;
      unit = "percentunit";
      min = 0;
      max = 1;
    })
    (row {
      id = 11;
      title = "Storage";
      y = 23;
    })
    (series {
      id = 12;
      title = "Filesystem utilization";
      description = "Used fraction of durable primary filesystems.";
      expr = "1 - node_filesystem_avail_bytes{instance=~\"$node\",mountpoint=~\"/|/persist\",fstype!~\"tmpfs|overlay|squashfs|ramfs\"} / node_filesystem_size_bytes{instance=~\"$node\",mountpoint=~\"/|/persist\",fstype!~\"tmpfs|overlay|squashfs|ramfs\"}";
      x = 0;
      y = 24;
      unit = "percentunit";
      min = 0;
      max = 1;
      legend = "{{instance}} {{mountpoint}}";
    })
    (series {
      id = 13;
      title = "Physical disk busy time";
      description = "Fraction of wall time spent servicing physical-disk I/O.";
      expr = "rate(node_disk_io_time_seconds_total{instance=~\"$node\",device=~\"sd[a-z]|nvme[0-9]+n[0-9]+\"}[$__rate_interval])";
      x = 12;
      y = 24;
      unit = "percentunit";
      min = 0;
      max = 1;
      legend = "{{instance}} {{device}}";
    })
    (series {
      id = 14;
      title = "Disk throughput";
      description = "Combined physical-disk read and write throughput.";
      expr = "sum by (instance) (rate(node_disk_read_bytes_total{instance=~\"$node\",device=~\"sd[a-z]|nvme[0-9]+n[0-9]+\"}[$__rate_interval]) + rate(node_disk_written_bytes_total{instance=~\"$node\",device=~\"sd[a-z]|nvme[0-9]+n[0-9]+\"}[$__rate_interval]))";
      x = 0;
      y = 31;
      unit = "Bps";
    })
    (series {
      id = 15;
      title = "I/O weighted queue time";
      description = "Weighted seconds per second spent queued or servicing I/O.";
      expr = "rate(node_disk_io_time_weighted_seconds_total{instance=~\"$node\",device=~\"sd[a-z]|nvme[0-9]+n[0-9]+\"}[$__rate_interval])";
      x = 12;
      y = 31;
      unit = "s";
      min = 0;
      legend = "{{instance}} {{device}}";
    })
    (row {
      id = 16;
      title = "Network and power";
      y = 38;
    })
    (series {
      id = 17;
      title = "Network receive";
      description = "Inbound traffic excluding loopback and common virtual interfaces.";
      expr = "sum by (instance) (rate(node_network_receive_bytes_total{instance=~\"$node\",device!~\"lo|veth.*|docker.*|br-.*\"}[$__rate_interval]))";
      x = 0;
      y = 39;
      unit = "Bps";
    })
    (series {
      id = 18;
      title = "Network transmit";
      description = "Outbound traffic excluding loopback and common virtual interfaces.";
      expr = "sum by (instance) (rate(node_network_transmit_bytes_total{instance=~\"$node\",device!~\"lo|veth.*|docker.*|br-.*\"}[$__rate_interval]))";
      x = 12;
      y = 39;
      unit = "Bps";
    })
    (series {
      id = 19;
      title = "Network errors and drops";
      description = "Receive/transmit errors and drops; healthy links stay at zero.";
      expr = "sum by (instance) (rate(node_network_receive_errs_total{instance=~\"$node\"}[$__rate_interval]) + rate(node_network_transmit_errs_total{instance=~\"$node\"}[$__rate_interval]) + rate(node_network_receive_drop_total{instance=~\"$node\"}[$__rate_interval]) + rate(node_network_transmit_drop_total{instance=~\"$node\"}[$__rate_interval]))";
      x = 0;
      y = 46;
      min = 0;
    })
    (series {
      id = 20;
      title = "Battery capacity";
      description = "Charge level for laptop-class nodes.";
      expr = "node_power_supply_capacity{instance=~\"$node\"} / 100";
      x = 12;
      y = 46;
      unit = "percentunit";
      min = 0;
      max = 1;
      legend = "{{instance}} {{power_supply}}";
    })
  ];
}
