{
  utilization,
  text,
  row,
  stat,
  series,
  ...
}: {
  uid = "storage-backup";
  linkTitle = "Storage & backups";
  title = "Storage and backup";
  description = "Capacity, filesystem integrity, disk pressure, backup freshness, and failed jobs.";
  from = "now-7d";
  panels = [
    (text {
      id = 1;
      title = "Data-safety status";
      y = 0;
      content = "A successful job is not the same as a recoverable backup. Recovery also requires an **independent copy and a tested restore**. The external backup remains visibly unconfigured until its success metric exists.";
    })
    (row {
      id = 2;
      title = "Capacity and integrity";
      y = 3;
    })
    (stat {
      id = 3;
      title = "/persist used";
      description = "Dusk persistent-storage utilization.";
      expr = "1 - node_filesystem_avail_bytes{instance=\"dusk\",mountpoint=\"/persist\"} / node_filesystem_size_bytes{instance=\"dusk\",mountpoint=\"/persist\"}";
      x = 0;
      y = 4;
      unit = "percentunit";
      min = 0;
      max = 1;
      steps = utilization;
    })
    (stat {
      id = 4;
      title = "/persist available";
      description = "Bytes available to ordinary processes on /persist.";
      expr = "node_filesystem_avail_bytes{instance=\"dusk\",mountpoint=\"/persist\"}";
      x = 6;
      y = 4;
      unit = "bytes";
      steps = [
        {
          color = "red";
          value = null;
        }
        {
          color = "orange";
          value = 107374182400;
        }
        {
          color = "green";
          value = 214748364800;
        }
      ];
    })
    (stat {
      id = 5;
      title = "Failed backup units";
      description = "Backup-related services currently failed.";
      expr = "sum(node_systemd_unit_state{name=~\"restic-backups-.*\\\\.service|backup-vaultwarden.service|forgejo-dump.service|continuwuity-(maintenance|weekly-archive)\\\\.service\",name!~\".*-sleep-inhibitor\\\\.service\",state=\"failed\"})";
      x = 12;
      y = 4;
    })
    (stat {
      id = 6;
      title = "Filesystem errors";
      description = "Filesystem statistics that node_exporter could not collect on dusk.";
      expr = "sum(node_filesystem_device_error{instance=\"dusk\"})";
      x = 18;
      y = 4;
    })
    (row {
      id = 7;
      title = "Backup freshness";
      y = 8;
    })
    (stat {
      id = 8;
      title = "Matrix database";
      description = "Age of the latest online database backup.";
      expr = "time() - continuwuity_backup_last_success_seconds";
      x = 0;
      y = 9;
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
      id = 9;
      title = "Matrix weekly archive";
      description = "Age of the latest compressed database and media archive.";
      expr = "time() - continuwuity_weekly_archive_last_success_seconds";
      x = 6;
      y = 9;
      unit = "s";
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "orange";
          value = 604800;
        }
        {
          color = "red";
          value = 777600;
        }
      ];
    })
    (stat {
      id = 10;
      title = "Vaultwarden backup";
      description = "Age of the last successful Vaultwarden backup in seconds.";
      expr = "time() - vaultwarden_backup_last_success_seconds{job=\"dusk\"}";
      x = 12;
      y = 9;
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
      id = 11;
      title = "Forgejo dump";
      description = "Age of the last successful Forgejo dump in seconds.";
      expr = "time() - forgejo_dump_last_success_seconds{job=\"dusk\"}";
      x = 18;
      y = 9;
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
      id = 12;
      title = "Shade home snapshot on Dusk";
      description = "Age of the last successful Shade home snapshot on Dusk in seconds.";
      expr = "time() - shade_restic_last_success_seconds{job=\"dusk\"}";
      x = 0;
      y = 13;
      w = 8;
      unit = "s";
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "orange";
          value = 129600;
        }
        {
          color = "red";
          value = 172800;
        }
      ];
    })
    (stat {
      id = 13;
      title = "External backup";
      description = "Age of the encrypted removable backup; N/A means not configured.";
      expr = "time() - dusk_external_backup_last_success_seconds";
      x = 8;
      y = 13;
      w = 8;
      unit = "s";
      noValue = "NOT CONFIGURED";
      steps = [
        {
          color = "green";
          value = null;
        }
        {
          color = "orange";
          value = 1209600;
        }
        {
          color = "red";
          value = 2592000;
        }
      ];
    })
    (stat {
      id = 14;
      title = "Weekly archives retained";
      description = "Count of retained compressed Matrix archives.";
      expr = "continuwuity_weekly_archive_count";
      x = 16;
      y = 13;
      w = 8;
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
    (row {
      id = 15;
      title = "Storage behavior";
      y = 17;
    })
    (series {
      id = 16;
      title = "Dusk disk throughput";
      description = "Combined physical-disk reads and writes.";
      expr = "rate(node_disk_read_bytes_total{instance=\"dusk\",device=\"sda\"}[$__rate_interval]) + rate(node_disk_written_bytes_total{instance=\"dusk\",device=\"sda\"}[$__rate_interval])";
      x = 0;
      y = 18;
      unit = "Bps";
      legend = "total";
    })
    (series {
      id = 17;
      title = "Dusk disk saturation";
      description = "Fraction of wall time the disk is busy.";
      expr = "rate(node_disk_io_time_seconds_total{instance=\"dusk\",device=\"sda\"}[$__rate_interval])";
      x = 12;
      y = 18;
      unit = "percentunit";
      min = 0;
      max = 1;
      legend = "sda";
    })
    (series {
      id = 18;
      title = "/persist utilization trend";
      description = "Seven-day capacity trend for storage planning.";
      expr = "1 - node_filesystem_avail_bytes{instance=\"dusk\",mountpoint=\"/persist\"} / node_filesystem_size_bytes{instance=\"dusk\",mountpoint=\"/persist\"}";
      x = 0;
      y = 25;
      w = 24;
      unit = "percentunit";
      min = 0;
      max = 1;
      legend = "/persist";
    })
  ];
}
