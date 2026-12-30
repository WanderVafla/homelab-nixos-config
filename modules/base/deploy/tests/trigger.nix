# The container owns the trigger directory: whatever it puts there must neither stop the deployer
# nor start it in a loop. A VM without network, so every run ends with a recorded fetch error.
# Not part of `nix flake check`; run it with `nix build .#deploy-trigger-test`.
{ testers }:

testers.runNixOSTest {
  name = "deploy-trigger";

  nodes.machine = {
    imports = [ ../default.nix ];
    users.users.agent = { isSystemUser = true; group = "agent"; uid = 2000; };
    users.groups.agent.gid = 2000;
    systemd.tmpfiles.rules = [ "d /var/lib/homelab-deploy-trigger 0755 agent agent -" ];
    # Only the trigger may start the service here.
    systemd.timers.homelab-deploy.enable = false;
  };

  testScript = ''
    trigger = "/var/lib/homelab-deploy-trigger"
    error = "/var/lib/homelab-deploy/fetch-error.json"

    def runs() -> int:
        lines = machine.succeed(
            "journalctl -u homelab-deploy.service -o cat | grep -c 'Starting Pull and apply' || true")
        return int(lines)

    def agent(command: str) -> None:
        machine.succeed(f"runuser -u agent -- sh -c '{command}'")

    def wait_for_end() -> None:
        machine.wait_until_succeeds(
            "systemctl show -P ActiveState homelab-deploy.service | grep -Ex 'failed|inactive'", timeout=60)

    def expect_run_after(command: str) -> None:
        before = runs()
        agent(command)
        machine.wait_until_succeeds(
            f"test $(journalctl -u homelab-deploy.service -o cat | grep -c 'Starting Pull and apply') -gt {before}",
            timeout=30)
        wait_for_end()

    machine.wait_for_unit("homelab-deploy-trigger.path")
    machine.succeed("mkdir /root/keep && touch /root/keep/file && chmod 755 /root")

    with subtest("Hostile content does not stop a run"):
        expect_run_after(f"mkdir -p {trigger}/folder/inner && ln -s /root/keep {trigger}/link && touch {trigger}/.hidden")
        machine.succeed(f"test -s {error}", "test -e /root/keep/file")

    with subtest("What is left there does not start the service again"):
        machine.sleep(5)
        before = runs()
        machine.sleep(15)
        assert runs() == before, "the service runs in a loop"

    with subtest("The same trigger file works every time"):
        for _ in range(3):
            expect_run_after(f"touch {trigger}/request")

    with subtest("Many triggers do not block a manual run"):
        agent(f"for i in $(seq 40); do touch {trigger}/request; sleep 0.1; done")
        wait_for_end()
        machine.succeed(f"rm {error}")
        machine.fail("homelab-deploy retry")
        machine.succeed(f"test -s {error}")
        machine.succeed("systemctl is-active homelab-deploy-trigger.path")
        machine.fail("journalctl -b -o cat | grep -E 'homelab-deploy.*(too quickly|start-limit-hit)'")
  '';
}
