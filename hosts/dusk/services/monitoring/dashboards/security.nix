{
  interface,
  health,
  healthMappings,
  text,
  row,
  stat,
  series,
  ...
}: {
  uid = "security-posture";
  linkTitle = "Security";
  title = "Security posture";
  description = "Hardening services, failed units, clock synchronization, filesystem faults, and WireGuard state.";
  panels = [
    (text {
      id = 1;
      title = "Interpretation";
      y = 0;
      content = "This shows **detectable controls**, not proof of security. A green tile means the expected service or condition is present. Use the security audit for controls not represented by metrics.";
    })
    (row {
      id = 2;
      title = "Hardening controls";
      y = 3;
    })
    (stat {
      id = 3;
      title = "Auditd";
      description = "Audit daemon state on NixOS nodes.";
      expr = "node_systemd_unit_state{name=\"auditd.service\",state=\"active\"}";
      x = 0;
      y = 4;
      w = 8;
      steps = health;
      mappings = healthMappings;
    })
    (stat {
      id = 4;
      title = "AppArmor";
      description = "AppArmor policy-loader state on NixOS nodes.";
      expr = "node_systemd_unit_state{name=\"apparmor.service\",state=\"active\"}";
      x = 8;
      y = 4;
      w = 8;
      steps = health;
      mappings = healthMappings;
    })
    (stat {
      id = 5;
      title = "SMART monitoring";
      description = "smartd state on managed hosts.";
      expr = "node_systemd_unit_state{name=\"smartd.service\",state=\"active\"}";
      x = 16;
      y = 4;
      w = 8;
      steps = health;
      mappings = healthMappings;
    })
    (row {
      id = 6;
      title = "Fault indicators";
      y = 8;
    })
    (stat {
      id = 7;
      title = "Failed systemd units";
      description = "Any nonzero value needs investigation.";
      expr = "sum by (instance) (node_systemd_unit_state{state=\"failed\"})";
      x = 0;
      y = 9;
      w = 8;
    })
    (stat {
      id = 8;
      title = "Btrfs scrub failures";
      description = "Scrub units currently failed.";
      expr = "sum(node_systemd_unit_state{name=~\"btrfs-scrub.*\\\\.service\",state=\"failed\"})";
      x = 8;
      y = 9;
      w = 8;
    })
    (stat {
      id = 9;
      title = "Filesystem collection errors";
      description = "Filesystems the exporter could not inspect.";
      expr = "sum by (instance) (node_filesystem_device_error)";
      x = 16;
      y = 9;
      w = 8;
    })
    (stat {
      id = 10;
      title = "Clock synchronized";
      description = "Kernel time synchronization required by TLS and distributed services.";
      expr = "node_timex_sync_status";
      x = 0;
      y = 13;
      w = 8;
      steps = health;
      mappings = healthMappings;
    })
    (stat {
      id = 11;
      title = "Unexpected read-only filesystems";
      description = "Primary filesystems that became read-only.";
      expr = "sum by (instance) (node_filesystem_readonly{mountpoint=~\"/|/persist\"})";
      x = 8;
      y = 13;
      w = 8;
    })
    (stat {
      id = 12;
      title = "WireGuard services";
      description = "Active WireGuard systemd services.";
      expr = "node_systemd_unit_state{name=~\"wg-quick-${interface}.service|wg-quick@${interface}.service\",state=\"active\"}";
      x = 16;
      y = 13;
      w = 8;
      steps = health;
      mappings = healthMappings;
    })
    (row {
      id = 13;
      title = "Time and thermal trends";
      y = 17;
    })
    (series {
      id = 14;
      title = "Clock offset";
      description = "Estimated local clock offset reported by timex.";
      expr = "node_timex_offset_seconds";
      x = 0;
      y = 18;
      unit = "s";
    })
    (series {
      id = 15;
      title = "Maximum positive temperature";
      description = "Highest valid hardware-monitor temperature by node.";
      expr = "max by (instance) (node_hwmon_temp_celsius > 0)";
      x = 12;
      y = 18;
      unit = "celsius";
    })
  ];
}
