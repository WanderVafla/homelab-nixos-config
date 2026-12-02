// Colour legend: one row per cluster plus the MOC and outer notes.
// Hovering (or tapping) a cluster row lights up its notes in the graph.

const CLUSTER_COLORS = 6; // keep in sync with graph-view.js and style.css
const PHONE = "(max-width: 700px)";

export class Legend {
  constructor(details, graph, view) {
    this.view = view;
    const list = details.querySelector("#legend-list");
    const outerCount = graph.nodes.filter((n) => n.group === "outer").length;

    list.replaceChildren(
      ...graph.clusters.map((c) => this.row(`cluster-${c.id % CLUSTER_COLORS}`, c.name, c.size, c.id)),
      separator(),
      this.row("node-moc", "Карта темы (MOC)", null),
      this.row("node-outer", "Смежные заметки", outerCount || null),
    );

    // Open on wide screens; on a phone the legend starts folded to save space.
    details.open = !window.matchMedia(PHONE).matches;
  }

  row(colorClass, name, count, cluster) {
    const li = document.createElement("li");
    li.className = colorClass;
    const swatch = document.createElement("span");
    swatch.className = "swatch";
    const label = document.createElement("span");
    label.textContent = name;
    li.append(swatch, label);
    if (count) {
      const span = document.createElement("span");
      span.className = "count";
      span.textContent = count;
      li.append(span);
    }
    if (cluster != null) {
      li.dataset.cluster = cluster;
      li.addEventListener("pointerenter", () => this.view.highlightCluster(cluster));
      li.addEventListener("pointerleave", () => this.view.highlightCluster(null));
    }
    return li;
  }
}

function separator() {
  const li = document.createElement("li");
  li.className = "separator";
  return li;
}
