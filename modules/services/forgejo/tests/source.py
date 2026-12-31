import json
import shlex

REPO = "/var/lib/forgejo/repositories/vladyslav/homelab-nixos-config.git"
STATE = "/var/lib/homelab-deploy"
API = "http://10.231.0.1:3001/api/v1/repos/vladyslav/homelab-nixos-config"
SKILLS = "modules/hermes/agent-skills"
OWNER_URL = "ssh://git@127.0.0.1:2222/vladyslav/homelab-nixos-config.git"


def owner(command: str) -> str:
    return "cd /root/work && " + command


def agent(command: str) -> str:
    """The command as the agent's user in its container; fails when the command fails."""
    inner = f"cd /home/hermes/work 2>/dev/null; {command}"
    login = f"su - hermes -c {shlex.quote(inner)}"
    return f"systemd-run --quiet --pipe --wait -M hermes /run/current-system/sw/bin/bash -lc {shlex.quote(login)} 2>&1"


def as_agent(command: str) -> str:
    status, output = server.execute(agent(command))
    assert status == 0, f"{command}: {output}"
    return output


def main() -> str:
    return server.succeed(f"git -c safe.directory='*' -C {REPO} rev-parse main").strip()


def api(method: str, path: str, body: str = "") -> int:
    data = f"--json {shlex.quote(body)}" if body else ""
    return int(as_agent(
        f"curl -s -o /dev/null -w '%{{http_code}}' -X {method} "
        f"-H \"Authorization: token $(cat /run/secrets/forgejo/token)\" {data} {API}{path}"))


def expect_refused_push(what: str) -> None:
    before = main()
    output = server.fail(agent("git push origin HEAD:main"))
    assert "protected branch" in output, f"{what}: {output}"
    assert main() == before, f"{what} reached main"
    as_agent("git reset -q --hard origin/main")


def deployer_run() -> None:
    server.succeed("homelab-deploy run")


def pending() -> str:
    return server.succeed(f"cat {STATE}/pending-rev").strip()


server.wait_for_unit("multi-user.target")
server.wait_for_unit("container@hermes.service")
server.succeed(
    "git config --global user.name owner", "git config --global user.email owner@example.org",
    "git config --global init.defaultBranch main",
    f"install -m 600 {owner_key} /root/key",
    "git config --global core.sshCommand 'ssh -i /root/key -o StrictHostKeyChecking=no'")

with subtest("Without the repository the rights wait, and nothing fails"):
    server.fail("test -e /var/lib/forgejo-hermes/token")
    server.succeed("systemctl is-failed --quiet forgejo-hermes-access && exit 1 || true")

with subtest("The owner creates the repository by a push, then the rights apply"):
    server.succeed(
        f"mkdir -p /root/work/modules/base /root/work/{SKILLS}/one && cd /root/work && git init -q "
        f"&& seq 50 > modules/base/lifeline.nix && echo one > {SKILLS}/one/SKILL.md "
        f"&& git add . && git commit -qm first && git remote add origin {OWNER_URL} && git push -q -u origin main",
        "systemctl restart forgejo-hermes-access", "systemctl restart forgejo-hermes-access")
    # Forgejo notices in the background that the repository is no longer empty.
    server.wait_until_succeeds("curl -sf -H \"Authorization: token $(cat /var/lib/forgejo-hermes/token)\" "
                               "http://127.0.0.1:3001/api/v1/repos/vladyslav/homelab-nixos-config | jq -e '.empty | not'")
    server.succeed("test $(stat -c %a:%g /var/lib/forgejo-hermes/token) = 640:2000")

with subtest("The agent clones, pushes a branch, opens a pull request and reads it"):
    as_agent("git clone -q http://10.231.0.1:3001/vladyslav/homelab-nixos-config.git work")
    as_agent("git switch -qc topic && echo new > new.nix && git add . && git commit -qm topic && git push -q origin topic")
    as_agent("homelab-pr create 'A title' <<<'Why it is needed'")
    assert "A title" in as_agent("homelab-pr list")
    view = json.loads(as_agent("homelab-pr view 1"))
    assert view["state"] == "open" and view["body"].strip() == "Why it is needed", view

with subtest("The agent can neither merge nor change the protection"):
    before = main()
    for merge in ('{"Do": "squash"}', '{"Do": "squash", "force_merge": true}'):
        assert api("POST", "/pulls/1/merge", merge) == 405
    assert api("POST", "/contents/x.nix", '{"content": "eA==", "branch": "main", "message": "x"}') == 403
    assert api("PATCH", "/branch_protections/main", '{"enable_push_whitelist": false}') == 403
    assert api("DELETE", "/branch_protections/main") == 403
    assert api("PATCH", "", '{"default_branch": "topic"}') == 403
    assert api("PUT", "/collaborators/hermes", '{"permission": "admin"}') == 403
    assert main() == before

with subtest("On main the agent may push its skills and nothing else"):
    as_agent("git switch -q main")
    as_agent(f"mkdir -p {SKILLS}/two && echo two > {SKILLS}/two/SKILL.md && echo more >> {SKILLS}/one/SKILL.md && git add . && git commit -qm skills && git push -q origin HEAD:main")
    assert main() == as_agent("git rev-parse HEAD").strip()
    as_agent(f"git rm -q {SKILLS}/one/SKILL.md && git commit -qm removed && git push -q origin HEAD:main")
    for what, change in {
        "another file": "echo x >> modules/base/lifeline.nix",
        "a Nix file among the skills": f"echo x > {SKILLS}/two/default.nix",
        "a skill with another file": f"echo x > {SKILLS}/two/more.md; echo x > flake.nix",
        "a protected file moved to the skills": f"git mv modules/base/lifeline.nix {SKILLS}/two/lifeline.md",
        "a look-alike directory": "mkdir -p modules/hermes/agent-skills-x && echo x > modules/hermes/agent-skills-x/a.md",
    }.items():
        as_agent(f"{change}; git add -A && git commit -qm change")
        expect_refused_push(what)
    server.fail(agent("git push --force origin origin/topic:main"))
    server.fail(agent("git push origin :main"))

with subtest("The owner pushes and merges"):
    server.succeed(owner("git pull -q --rebase && echo y > owner.nix && git add . && git commit -qm owner && git push -q origin main"))
    server.succeed("curl -sf -X POST -H \"Authorization: token $(cat /var/lib/forgejo-owner/token)\" "
                   "--json '{\"Do\": \"squash\"}' http://127.0.0.1:3001/api/v1/repos/vladyslav/homelab-nixos-config/pulls/1/merge")
    server.succeed(owner("git pull -q && test -e new.nix"))
    view = json.loads(as_agent("homelab-pr view 1"))
    assert view["merged"], view

with subtest("The deployer offers main while Forgejo is stopped"):
    server.succeed("systemctl stop forgejo")
    deployer_run()
    assert pending() == main()
    assert "http://homelab-server:3001/" not in server.succeed("homelab-deploy summary")
    server.succeed("systemctl start forgejo")
    server.wait_until_succeeds("curl -sf http://127.0.0.1:3001/api/healthz")

with subtest("Nothing in Forgejo's repository runs as root"):
    server.succeed(f"cd {REPO} && printf '[core]\\n\\tfsmonitor = touch /root/owned\\n[uploadpack]\\n\\tpackObjectsHook = touch /root/owned;\\n' >> config")
    server.succeed(f"echo /root/work/.git/objects > {REPO}/objects/info/alternates")
    deployer_run()
    server.fail("test -e /root/owned")
    server.succeed(f"rm {REPO}/objects/info/alternates")

with subtest("An older main is never offered"):
    newest = main()
    server.succeed(f"echo {newest} > {STATE}/deployed-rev; rm {STATE}/pending-rev")
    server.succeed(f"runuser -u forgejo -- git -C {REPO} update-ref refs/heads/main {newest}~2")
    server.fail("homelab-deploy run")
    server.fail(f"test -e {STATE}/pending-rev")
    assert "does not contain the running commit" in server.succeed(f"cat {STATE}/fetch-error.json")
    server.succeed(f"runuser -u forgejo -- git -C {REPO} update-ref refs/heads/main {newest}")
    server.succeed(owner("echo z > owner.nix && git commit -qam next && git push -q origin main"))
    deployer_run()
    server.fail(f"test -e {STATE}/fetch-error.json")
    assert pending() == main() != newest
    assert f"http://homelab-server:3001/vladyslav/homelab-nixos-config/compare/{newest}...{main()}" in server.succeed("homelab-deploy summary")

with subtest("A copy that fails is recorded and leaves no failed unit"):
    server.succeed("systemctl start homelab-github-copy")
    assert "IDENTIFICATION HAS CHANGED" in server.succeed("cat /var/lib/homelab-github-copy/error.json")
    server.fail("systemctl is-failed homelab-github-copy")
    server.succeed("test $(stat -c %a /var/lib/homelab-github-copy/key) = 600")
    deployer_run()

with subtest("With the key registered, main is copied and never forced"):
    server.succeed("/run/booted-system/specialisation/known/bin/switch-to-configuration test")
    server.succeed("systemctl start homelab-github-copy")
    assert "Permission denied" in server.succeed("cat /var/lib/homelab-github-copy/error.json")
    server.succeed(
        "runuser -u git -- sh -c 'cd && mkdir -p .ssh WanderVafla && git init -q --bare -b main WanderVafla/homelab-nixos-config.git'",
        "install -o git -m 600 /var/lib/homelab-github-copy/key.pub /home/git/.ssh/authorized_keys",
        "systemctl start homelab-github-copy")
    server.fail("test -e /var/lib/homelab-github-copy/error.json")
    github = "runuser -u git -- git -C /home/git/WanderVafla/homelab-nixos-config.git"
    assert server.succeed(f"{github} for-each-ref --format='%(refname) %(objectname)'").split() == ["refs/heads/main", main()]
    server.succeed(f"{github} -c user.name=x -c user.email=x@x commit-tree -m other main^{{tree}} > /tmp/other",
                   f"{github} update-ref refs/heads/main $(cat /tmp/other)", "systemctl start homelab-github-copy")
    assert "rejected" in server.succeed("cat /var/lib/homelab-github-copy/error.json")

with subtest("The database survives an update of Forgejo that is rolled back"):
    database = "/var/lib/forgejo/data/forgejo.db"
    migrations = f"sqlite3 {database} 'select count(*) from forgejo_migration'"
    count = server.succeed(migrations)
    server.succeed("/run/booted-system/specialisation/updated/bin/switch-to-configuration test")
    server.succeed("ls /var/lib/forgejo/update-copy/*.db")
    server.succeed("systemctl stop forgejo",
                   f"sqlite3 {database} \"insert into forgejo_migration select 'v99z_future', created_unix from forgejo_migration limit 1\"")
    server.succeed("/run/booted-system/bin/switch-to-configuration test")
    server.wait_until_succeeds("curl -sf http://127.0.0.1:3001/api/healthz")
    assert server.succeed(migrations) == count
    server.succeed("systemctl restart forgejo forgejo-hermes-access")
    assert server.succeed(migrations) == count
    server.succeed("test -z \"$(systemctl list-units --state=failed --no-legend --plain)\"")
