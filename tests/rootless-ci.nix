{
  pkgs,
  self,
  ...
}: let
  runner = self.nixosConfigurations.dusk.config.systemd.services.gitea-runner-dusk;
  duskFirewall = self.nixosConfigurations.dusk.config.networking.firewall;
  image = pkgs.dockerTools.buildLayeredImage {
    name = "ci-network-test";
    tag = "latest";
    contents = [pkgs.curl pkgs.busybox];
    config.Cmd = ["/bin/sh"];
  };
in {
  name = "rootless-ci";
  requiredFeatures.kvm = false;
  nodes.machine = {pkgs, ...}: {
    imports = [../modules/nixos/services/rootless-ci.nix ../modules/nixos/host-hardening.nix];
    services = {
      smartd.enable = false;
      btrfs.autoScrub.enable = false;
      openssh = {
        enable = true;
        openFirewall = false;
      };
      prometheus.exporters.node = {
        enable = true;
        listenAddress = "127.0.0.1";
        enabledCollectors = ["systemd" "cpu" "diskstats" "filesystem" "loadavg" "meminfo" "netdev"];
      };
    };
    local.rootlessCi = {
      enable = true;
      images = [image];
    };
    systemd.services.ci-client = {
      inherit (runner) environment;
      after = ["user@986.service"];
      requires = ["user@986.service"];
      serviceConfig =
        builtins.removeAttrs runner.serviceConfig ["ExecStart" "Restart" "RestartSec"]
        // {
          Type = "oneshot";
          ExecStart = "${pkgs.curl}/bin/curl --fail --unix-socket /run/user/986/podman/podman.sock http://localhost/_ping";
        };
    };
    virtualisation.memorySize = 2048;
    environment.systemPackages = [pkgs.curl pkgs.python3 pkgs.netcat-openbsd pkgs.apparmor-utils];
    networking.firewall = {
      allowedTCPPorts = [8080];
      inherit (duskFirewall) extraInputRules;
      interfaces.wg0.allowedTCPPorts = [22];
    };
  };
  testScript = ''
    import shlex

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("prometheus-node-exporter.service")
    machine.succeed("curl --fail http://127.0.0.1:9100/metrics | grep '^node_cpu_seconds_total'")
    machine.succeed("printf 'private-fixture' > /tmp/exporter-secret && chmod 0644 /tmp/exporter-secret")
    machine.fail("aa-exec -p node-exporter -- cat /tmp/exporter-secret")
    machine.succeed("aa-exec -p node-exporter -- cat /proc/stat")
    machine.wait_for_unit("user@986.service")
    user = "runuser -u gitea-runner -- env HOME=/var/lib/gitea-runner XDG_RUNTIME_DIR=/run/user/986 "
    machine.succeed("systemctl start ci-client.service")
    machine.succeed(user + "curl --fail --unix-socket /run/user/986/podman/podman.sock http://localhost/_ping")
    machine.succeed(user + "podman info --format '{{.Host.Security.Rootless}}' | grep '^true$'")
    machine.succeed("test ! -S /run/podman/podman.sock")
    machine.fail("id -nG gitea-runner | grep -w podman")

    # A separate network namespace provides deterministic public/private
    # destinations without depending on Internet availability in the sandbox.
    machine.succeed("ip netns add fixture")
    machine.succeed("ip link add enp0s31f6 type veth peer name lan-peer")
    machine.succeed("ip link set lan-peer netns fixture")
    machine.succeed("ip addr add 192.168.0.21/24 dev enp0s31f6 && ip link set enp0s31f6 up")
    machine.succeed("ip -n fixture addr add 192.168.0.22/24 dev lan-peer && ip -n fixture link set lan-peer up")
    machine.succeed("ip -n fixture addr add 198.51.100.22/32 dev lan-peer && ip route add 198.51.100.22/32 via 192.168.0.22")
    machine.succeed("ip addr add 2001:db8:20::1/64 dev enp0s31f6 && ip -n fixture addr add 2001:db8:20::2/64 dev lan-peer")
    machine.succeed("ip link add wg0 type veth peer name wg-peer && ip link set wg-peer netns fixture")
    machine.succeed("ip addr add 10.200.201.1/24 dev wg0 && ip link set wg0 up")
    machine.succeed("ip -n fixture addr add 10.200.201.2/24 dev wg-peer && ip -n fixture link set wg-peer up")
    machine.succeed("ip netns exec fixture nc -z -w 3 192.168.0.21 22")
    machine.succeed("ip netns exec fixture nc -z -w 3 10.200.201.1 22")
    machine.fail("ip netns exec fixture nc -z -w 3 -s 198.51.100.22 192.168.0.21 22")
    machine.fail("ip netns exec fixture nc -6 -z -w 3 2001:db8:20::1 22")
    machine.succeed("ip link add fixture-host type veth peer name fixture-peer")
    machine.succeed("ip link set fixture-peer netns fixture")
    machine.succeed("ip addr add 10.77.0.1/24 dev fixture-host")
    machine.succeed("ip link set fixture-host up")
    machine.succeed("ip -n fixture addr add 10.77.0.2/24 dev fixture-peer")
    machine.succeed("ip -n fixture link set fixture-peer up")
    machine.succeed("ip -n fixture link set lo up")
    machine.succeed("ip -n fixture addr add 8.8.8.8/32 dev lo")
    machine.succeed("ip -n fixture addr add 10.200.200.3/32 dev lo")
    machine.succeed("ip route add 8.8.8.8/32 via 10.77.0.2")
    machine.succeed("ip route add 10.200.200.3/32 via 10.77.0.2")
    machine.succeed("ip addr add 8.8.4.4/32 dev lo")
    machine.succeed("systemd-run --unit=fixture ip netns exec fixture ${pkgs.python3}/bin/python3 -m http.server 8080")
    machine.succeed("systemd-run --unit=host-http ${pkgs.python3}/bin/python3 -m http.server 8080 --bind ::")
    machine.wait_until_succeeds("curl --fail --max-time 2 http://8.8.8.8:8080", timeout=30)
    machine.wait_until_succeeds("curl --fail --max-time 2 http://127.0.0.1:8080", timeout=30)
    machine.succeed("curl --fail http://[::1]:8080")
    machine.succeed("curl --fail http://8.8.4.4:8080")

    def container(command, options="--network=podman"):
        return user + "podman run --rm " + options + " ci-network-test:latest /bin/sh -c " + shlex.quote(command)

    def check_policy():
        machine.succeed(container("curl --fail --max-time 10 http://8.8.8.8:8080"))
        for address in ["10.77.0.1", "10.77.0.2", "10.200.200.3", "169.254.169.254", "8.8.4.4"]:
            command = "curl --fail --max-time 2 http://" + address + ":8080; code=$?; test $code = 7 -o $code = 28"
            machine.succeed(container(command))
        for options in ["--network=host", "--network=host --user=1000"]:
            for address in ["127.0.0.1", "[::1]", "10.200.200.3", "8.8.4.4"]:
                command = "curl --fail --max-time 2 http://" + address + ":8080; code=$?; test $code = 7 -o $code = 28"
                machine.succeed(container(command, options))

    check_policy()
    machine.succeed("systemctl reload nftables.service")
    machine.succeed(user + "podman network create recreated")
    machine.succeed(container("curl --fail --max-time 10 http://8.8.8.8:8080", "--network=recreated"))
    machine.succeed(container("curl --fail --max-time 2 http://10.200.200.3:8080; code=$?; test $code = 7 -o $code = 28", "--network=recreated"))
    check_policy()
    machine.succeed("systemctl stop nftables.service")
    machine.wait_until_fails("systemctl is-active user@986.service")
  '';
}
