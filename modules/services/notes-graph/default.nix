# Notes graph: a page with the graph of the owner's Obsidian notes on one topic (MOC).
#
# Temporary setup for this site only: the server keeps a copy of just the notes that appear in
# the graph, in the owner's home (~/notes-graph/notes). The owner's laptop copies them over SSH
# with ./publish.sh; the repo is public, so the notes never enter git. Inside the container a
# service builds graph.json from that copy, and nginx serves it with the static page.
#
# Reachable on the LAN and over Tailscale at http://homelab-server:8080, so everyone at home
# can open it. The page is read-only and holds nothing but the copied notes.
{ pkgs, ... }:

let
  port = 8080;
  owner = "WanderVafla";
  # In the owner's home so publish.sh can write it over SSH without sudo.
  notesOnHost = "/home/${owner}/notes-graph/notes";
  notesInContainer = "/srv/notes";
  # publish.sh rewrites this file last; a change starts a new build.
  publishedMarker = "${notesInContainer}/.published";

  moc = "0 MOC_AI";
  tag = "topic/ai";
in
{
  # The bind mount needs the directory before the container starts.
  systemd.tmpfiles.rules = [
    "d /home/${owner}/notes-graph 0755 ${owner} users -"
    "d ${notesOnHost} 0755 ${owner} users -"
  ];

  containers.notes-graph = {
    autoStart = true;
    # The container shares the host network, so nginx listens on the host's port directly and
    # the host firewall below decides who reaches it. It keeps its own filesystem and
    # processes, and sees the notes read-only.
    privateNetwork = false;

    bindMounts.${notesInContainer} = {
      hostPath = notesOnHost;
      isReadOnly = true;
    };

    config = { pkgs, ... }:
      let
        python = pkgs.python3.withPackages (ps: [ ps.markdown ps.pyyaml ps.networkx ]);
      in
      {
        system.stateVersion = "26.05";

        users.users.notes-graph = {
          isSystemUser = true;
          group = "notes-graph";
        };
        users.groups.notes-graph = { };

        # Builds /var/lib/notes-graph/graph.json from the copied notes.
        systemd.services.notes-graph-build = {
          description = "Build the notes graph from the copied notes";
          wantedBy = [ "multi-user.target" ];
          # Nothing to build before the first publish.
          unitConfig.ConditionPathExists = publishedMarker;
          serviceConfig = {
            Type = "oneshot";
            User = "notes-graph";
            StateDirectory = "notes-graph";
            StateDirectoryMode = "0755";
            ExecStart = builtins.concatStringsSep " " [
              "${python}/bin/python3 ${./build}/build_graph.py"
              notesInContainer
              "'${moc}'"
              tag
              "/var/lib/notes-graph/graph.json"
              "--names ${./build/cluster-names.json}"
            ];
          };
        };

        systemd.paths.notes-graph-build = {
          wantedBy = [ "paths.target" ];
          pathConfig.PathChanged = publishedMarker;
        };

        services.nginx = {
          enable = true;
          recommendedGzipSettings = true;
          virtualHosts.notes-graph = {
            default = true;
            listen = [
              { addr = "0.0.0.0"; inherit port; }
              { addr = "[::]"; inherit port; }
            ];
            root = "${./site}";
            # A new publish must show up at once, so browsers revalidate the data every time.
            locations."/data/" = {
              alias = "/var/lib/notes-graph/";
              extraConfig = "add_header Cache-Control no-cache;";
            };
          };
        };
      };
  };

  # Open on every interface: the LAN for people at home; tailscale0 is trusted anyway.
  networking.firewall.allowedTCPPorts = [ port ];

  # publish.sh copies the notes with rsync, which must exist on the receiving side too.
  environment.systemPackages = [ pkgs.rsync ];
}
