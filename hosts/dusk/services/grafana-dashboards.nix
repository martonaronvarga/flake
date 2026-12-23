{
  lib,
  pkgs,
  interface,
}: let
  green = [
    {
      color = "green";
      value = null;
    }
  ];
  health = [
    {
      color = "red";
      value = null;
    }
    {
      color = "green";
      value = 1;
    }
  ];
  problems = [
    {
      color = "green";
      value = null;
    }
    {
      color = "orange";
      value = 1;
    }
    {
      color = "red";
      value = 2;
    }
  ];
  utilization = [
    {
      color = "green";
      value = null;
    }
    {
      color = "orange";
      value = 0.7;
    }
    {
      color = "red";
      value = 0.9;
    }
  ];
  healthMappings = [
    {
      type = "value";
      options = {
        "0" = {
          color = "red";
          text = "DOWN";
        };
        "1" = {
          color = "green";
          text = "UP";
        };
      };
    }
  ];
  dashboards = map (file:
    import file {
      inherit interface green health problems utilization healthMappings nodeVariable text row stat series;
    }) [
    ./monitoring/dashboards/overview.nix
    ./monitoring/dashboards/hosts.nix
    ./monitoring/dashboards/services.nix
    ./monitoring/dashboards/storage.nix
    ./monitoring/dashboards/security.nix
    ./monitoring/dashboards/matrix.nix
  ];
  dashboardLinks =
    map (dashboard: {
      asDropdown = false;
      icon = "external link";
      includeVars = true;
      keepTime = true;
      tags = [];
      targetBlank = false;
      type = "link";
      title = dashboard.linkTitle;
      url = "/d/${dashboard.uid}";
    })
    dashboards;
  nodeVariable = {
    name = "node";
    label = "Node";
    type = "query";
    datasource = {
      type = "prometheus";
      uid = "PBFA97CFB590B2093";
    };
    definition = "label_values(node_uname_info, instance)";
    query = {
      query = "label_values(node_uname_info, instance)";
      refId = "PrometheusVariableQueryEditor-VariableQuery";
    };
    current = {
      selected = true;
      text = ["All"];
      value = ["$__all"];
    };
    includeAll = true;
    allValue = ".*";
    multi = true;
    refresh = 1;
    sort = 1;
  };
  mkDashboard = {
    uid,
    title,
    description,
    panels,
    variables ? [],
    from ? "now-24h",
    ...
  }:
    pkgs.writeText "${uid}.json" (builtins.toJSON {
      inherit uid title description panels;
      editable = false;
      graphTooltip = 1;
      links = dashboardLinks;
      refresh = "1m";
      schemaVersion = 41;
      tags = ["dusk" "operations" "provisioned"];
      templating.list = variables;
      time = {
        inherit from;
        to = "now";
      };
      timezone = "browser";
      version = 2;
    });
  text = {
    id,
    title,
    content,
    y,
    h ? 3,
  }: {
    inherit id title;
    type = "text";
    gridPos = {
      inherit h y;
      w = 24;
      x = 0;
    };
    options = {
      mode = "markdown";
      inherit content;
    };
  };
  row = {
    id,
    title,
    y,
  }: {
    inherit id title;
    type = "row";
    collapsed = false;
    gridPos = {
      h = 1;
      w = 24;
      x = 0;
      inherit y;
    };
    panels = [];
  };
  stat = {
    id,
    title,
    description,
    expr,
    x,
    y,
    w ? 6,
    h ? 4,
    unit ? "short",
    legend ? "{{instance}}",
    steps ? problems,
    mappings ? [],
    min ? null,
    max ? null,
    noValue ? "N/A",
    colorMode ? "background",
  }: {
    inherit id title description;
    type = "stat";
    gridPos = {inherit h w x y;};
    targets = [
      {
        refId = "A";
        inherit expr;
        legendFormat = legend;
        instant = true;
        range = false;
      }
    ];
    fieldConfig.defaults =
      {
        inherit unit mappings noValue;
        color.mode = "thresholds";
        thresholds = {
          mode = "absolute";
          inherit steps;
        };
      }
      // lib.optionalAttrs (min != null) {inherit min;}
      // lib.optionalAttrs (max != null) {inherit max;};
    options = {
      inherit colorMode;
      graphMode = "none";
      justifyMode = "auto";
      orientation = "auto";
      reduceOptions = {
        calcs = ["lastNotNull"];
        fields = "";
        values = false;
      };
      textMode = "auto";
      wideLayout = true;
    };
  };
  series = {
    id,
    title,
    description,
    expr,
    x,
    y,
    w ? 12,
    h ? 7,
    unit ? "short",
    legend ? "{{instance}}",
    min ? null,
    max ? null,
    fill ? 10,
  }: {
    inherit id title description;
    type = "timeseries";
    gridPos = {inherit h w x y;};
    targets = [
      {
        refId = "A";
        inherit expr;
        legendFormat = legend;
      }
    ];
    fieldConfig.defaults =
      {
        inherit unit;
        color.mode = "palette-classic";
        custom = {
          axisCenteredZero = false;
          axisColorMode = "text";
          axisLabel = "";
          axisPlacement = "auto";
          barAlignment = 0;
          drawStyle = "line";
          fillOpacity = fill;
          gradientMode = "none";
          hideFrom = {
            legend = false;
            tooltip = false;
            viz = false;
          };
          lineInterpolation = "linear";
          lineWidth = 2;
          pointSize = 4;
          scaleDistribution.type = "linear";
          showPoints = "never";
          spanNulls = 300000;
          stacking = {
            group = "A";
            mode = "none";
          };
          thresholdsStyle.mode = "off";
        };
        thresholds = {
          mode = "absolute";
          steps = green;
        };
      }
      // lib.optionalAttrs (min != null) {inherit min;}
      // lib.optionalAttrs (max != null) {inherit max;};
    options = {
      legend = {
        calcs = ["lastNotNull" "max"];
        displayMode = "table";
        placement = "bottom";
        showLegend = true;
      };
      tooltip = {
        hideZeros = false;
        mode = "multi";
        sort = "desc";
      };
    };
  };
  installDashboard = dashboard: ''cp ${mkDashboard dashboard} "$out/${dashboard.uid}.json"'';
in
  assert lib.assertMsg (lib.allUnique (map (dashboard: dashboard.uid) dashboards)) "Grafana dashboard UIDs must be unique";
    pkgs.runCommand "dusk-grafana-dashboards" {} ''
      install -d "$out"
      ${lib.concatMapStringsSep "\n" installDashboard dashboards}
    ''
