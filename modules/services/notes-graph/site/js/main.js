// Entry point: load graph.json, wire the graph to the side panel, keep the open note in the URL hash.

import { GraphView } from "./graph-view.js";
import { Legend } from "./legend.js";
import { NotePanel } from "./note-panel.js";

const response = await fetch("data/graph.json");
if (!response.ok) {
  // Nothing published yet: publish.sh on the owner's laptop uploads graph.json.
  document.querySelector("#graph-title").textContent = "Граф ещё не опубликован";
  document.querySelector("#graph-stats").textContent = "Запусти modules/services/notes-graph/publish.sh на ноутбуке.";
  document.querySelector("#legend").hidden = true;
  throw new Error(`data/graph.json: HTTP ${response.status}`);
}
const graph = await response.json();
const notes = new Map(graph.nodes.map((n) => [n.id, n]));

document.title = `${graph.title} — граф`;
document.querySelector("#graph-title").textContent = graph.title;
document.querySelector("#graph-stats").textContent =
  `${graph.nodes.length} заметок · ${graph.edges.length} связей`;

const go = (id) => { location.hash = encodeURIComponent(id); };
const view = new GraphView(document.querySelector("#graph"), graph, { onSelect: go });
new Legend(document.querySelector("#legend"), graph, view);
const panel = new NotePanel(document.querySelector("#panel"), {
  onNavigate: go,
  onClose: () => {
    if (!shown) return;
    history.pushState(null, "", location.pathname + location.search);
    show(null);
  },
});

let shown = null;

function show(id) {
  const note = id && notes.get(id);
  if ((note || null) === shown) return;
  shown = note || null;
  if (!note) {
    panel.close();
    view.select(null);
    return;
  }
  panel.open(note, view.neighboursOf(id));
  view.select(id, window.innerWidth > 700 ? panel.width : 0); // panel covers the left side
}

const current = () => decodeURIComponent(location.hash.slice(1));
// hashchange covers both clicks (go) and the browser's back/forward buttons.
window.addEventListener("hashchange", () => show(current()));
show(current());
