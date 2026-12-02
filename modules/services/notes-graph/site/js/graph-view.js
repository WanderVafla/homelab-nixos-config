// SVG rendering of the notes graph: zoom, pan, node drag, hover highlight and selection.

import { ForceLayout } from "./force-layout.js";

const SVG_NS = "http://www.w3.org/2000/svg";
const CLUSTER_COLORS = 6; // number of --cluster-N colours in style.css
const CLICK_SLOP = 4; // pixels a pointer may move and still count as a click

function el(name, attrs = {}, parent) {
  const node = document.createElementNS(SVG_NS, name);
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
  if (parent) parent.appendChild(node);
  return node;
}

// Obsidian-style sizes: dots that grow with the number of links. Notes on the
// route are larger so their step number fits inside.
function radius(node) {
  if (node.order) return 8.5 + Math.sqrt(node.degree) * 1.1;
  return 4 + Math.sqrt(node.degree) * 1.8;
}

// Labels fade in between these zoom levels, like Obsidian's "text fade threshold".
const LABEL_FADE = [0.3, 0.45];
// Labels scale with the zoom like in Obsidian, but below LABEL_MIN_ZOOM they shrink
// much more slowly, so they stay readable on a phone where the whole graph is small.
const LABEL_SIZE = 11;
const LABEL_MIN_ZOOM = 0.85;
function labelScreenSize(k) {
  if (k >= LABEL_MIN_ZOOM) return LABEL_SIZE * k;
  return LABEL_SIZE * LABEL_MIN_ZOOM * (k / LABEL_MIN_ZOOM) ** 0.15;
}

const clampZoom = (k) => Math.min(4, Math.max(0.15, k));

export class GraphView {
  constructor(svg, graph, { onSelect }) {
    this.svg = svg;
    this.onSelect = onSelect;
    this.view = { x: 0, y: 0, k: 1 };
    this.selected = null;

    this.nodes = graph.nodes.map((n) => ({ ...n, degree: 0, neighbours: new Set() }));
    const byId = new Map(this.nodes.map((n) => [n.id, n]));
    this.byId = byId;
    this.edges = graph.edges.map((e) => {
      const edge = { ...e, sourceNode: byId.get(e.source), targetNode: byId.get(e.target) };
      for (const [a, b] of [[edge.sourceNode, edge.targetNode], [edge.targetNode, edge.sourceNode]]) {
        a.degree++;
        a.neighbours.add(b.id);
      }
      return edge;
    });

    this.layout = new ForceLayout(this.nodes, this.edges);
    const rect = svg.getBoundingClientRect();
    this.layout.aspect = rect.height / rect.width;
    this.build();
    this.bindPanZoom();
    this.fit();
    this.loop();
  }

  build() {
    this.root = el("g", {}, this.svg);
    const edgeLayer = el("g", {}, this.root);
    const nodeLayer = el("g", {}, this.root);

    for (const e of this.edges) {
      e.line = el("line", { class: `edge edge-${e.kind}` }, edgeLayer);
    }
    // Draw the outer ring first so core nodes and labels sit on top.
    const order = { outer: 0, core: 1, moc: 2 };
    for (const n of [...this.nodes].sort((a, b) => order[a.group] - order[b.group])) {
      n.r = radius(n);
      const color = n.cluster == null ? "" : ` cluster-${n.cluster % CLUSTER_COLORS}`;
      n.g = el("g", { class: `node node-${n.group}${color}`, tabindex: 0, role: "button" }, nodeLayer);
      el("circle", { class: "halo", r: n.r + 4 }, n.g);
      el("circle", { class: "dot", r: n.r }, n.g);
      if (n.order) el("text", { class: "num" }, n.g).textContent = n.order;
      el("text", { class: "label", y: n.r + 12 }, n.g).textContent = n.id;
      this.bindNode(n);
    }
  }

  bindNode(n) {
    n.g.addEventListener("pointerenter", () => { n.g.classList.add("hover"); this.highlight(n); });
    n.g.addEventListener("pointerleave", () => { n.g.classList.remove("hover"); this.highlight(this.selected); });
    n.g.addEventListener("keydown", (ev) => {
      if (ev.key === "Enter" || ev.key === " ") { ev.preventDefault(); this.onSelect(n.id); }
    });
    n.g.addEventListener("pointerdown", (ev) => {
      ev.stopPropagation();
      n.g.setPointerCapture(ev.pointerId);
      const start = { x: ev.clientX, y: ev.clientY };
      let moved = false;
      const move = (mv) => {
        if (!moved && Math.hypot(mv.clientX - start.x, mv.clientY - start.y) < CLICK_SLOP) return;
        moved = true;
        const p = this.toGraph(mv.clientX, mv.clientY);
        n.fx = p.x; n.fy = p.y;
        this.layout.reheat(0.3);
      };
      const up = () => {
        n.g.removeEventListener("pointermove", move);
        n.g.removeEventListener("pointerup", up);
        n.fx = n.fy = null;
        if (!moved) this.onSelect(n.id);
      };
      n.g.addEventListener("pointermove", move);
      n.g.addEventListener("pointerup", up);
    });
  }

  bindPanZoom() {
    this.svg.addEventListener("wheel", (ev) => {
      ev.preventDefault();
      const k = clampZoom(this.view.k * Math.exp(-ev.deltaY * 0.0015));
      this.zoomAround(ev.clientX, ev.clientY, k);
    }, { passive: false });

    // One pointer pans; two pointers (touch) pinch-zoom around their midpoint.
    const pointers = new Map();
    let pinch = null;

    const startPinch = () => {
      const [a, b] = [...pointers.values()];
      const mid = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
      pinch = { dist: Math.hypot(a.x - b.x, a.y - b.y) || 1, k: this.view.k, anchor: this.toGraph(mid.x, mid.y) };
    };

    this.svg.addEventListener("pointerdown", (ev) => {
      this.stopCamera();
      this.svg.setPointerCapture(ev.pointerId);
      pointers.set(ev.pointerId, { x: ev.clientX, y: ev.clientY });
      this.svg.classList.add("panning");
      if (pointers.size === 2) startPinch();
    });

    this.svg.addEventListener("pointermove", (ev) => {
      const last = pointers.get(ev.pointerId);
      if (!last) return;
      const now = { x: ev.clientX, y: ev.clientY };
      pointers.set(ev.pointerId, now);
      if (pointers.size >= 2 && pinch) {
        const [a, b] = [...pointers.values()];
        const rect = this.svg.getBoundingClientRect();
        const k = clampZoom(pinch.k * Math.hypot(a.x - b.x, a.y - b.y) / pinch.dist);
        this.view.k = k;
        this.view.x = (a.x + b.x) / 2 - rect.left - pinch.anchor.x * k;
        this.view.y = (a.y + b.y) / 2 - rect.top - pinch.anchor.y * k;
      } else {
        this.view.x += now.x - last.x;
        this.view.y += now.y - last.y;
      }
      this.applyView();
    });

    const release = (ev) => {
      pointers.delete(ev.pointerId);
      if (pointers.size < 2) pinch = null;
      if (pointers.size === 0) this.svg.classList.remove("panning");
    };
    this.svg.addEventListener("pointerup", release);
    this.svg.addEventListener("pointercancel", release);

    window.addEventListener("resize", () => this.applyView());
    // Rotating a phone changes the whole viewport: frame the graph again.
    window.addEventListener("orientationchange", () => setTimeout(() => this.fit(), 200));
  }

  zoomAround(cx, cy, k) {
    this.stopCamera();
    const p = this.toGraph(cx, cy);
    const rect = this.svg.getBoundingClientRect();
    this.view.k = k;
    this.view.x = cx - rect.left - p.x * k;
    this.view.y = cy - rect.top - p.y * k;
    this.applyView();
  }

  toGraph(clientX, clientY) {
    const rect = this.svg.getBoundingClientRect();
    return {
      x: (clientX - rect.left - this.view.x) / this.view.k,
      y: (clientY - rect.top - this.view.y) / this.view.k,
    };
  }

  applyView() {
    const { x, y, k } = this.view;
    this.root.setAttribute("transform", `translate(${x},${y}) scale(${k})`);
    const [lo, hi] = LABEL_FADE;
    const fade = Math.min(1, Math.max(0, (k - lo) / (hi - lo)));
    this.svg.style.setProperty("--label-opacity", fade);
    this.svg.style.setProperty("--label-size", `${labelScreenSize(k) / k}px`);
  }

  // Settle the layout off-screen, then frame the whole graph.
  fit() {
    for (let i = 0; i < 600 && this.layout.running; i++) this.layout.tick();
    const xs = this.nodes.map((n) => n.x), ys = this.nodes.map((n) => n.y);
    const rect = this.svg.getBoundingClientRect();
    // Screen-pixel margins: room for half a label at the sides, the title on top.
    const padX = Math.min(110, rect.width * 0.2);
    const padY = 70;
    const w = Math.max(...xs) - Math.min(...xs);
    const h = Math.max(...ys) - Math.min(...ys);
    const k = Math.min(1.4, (rect.width - padX * 2) / w, (rect.height - padY * 2) / h);
    this.view.k = k;
    this.view.x = rect.width / 2 - ((Math.max(...xs) + Math.min(...xs)) / 2) * k;
    this.view.y = rect.height / 2 - ((Math.max(...ys) + Math.min(...ys)) / 2) * k;
    this.applyView();
  }

  loop() {
    if (this.layout.running) this.layout.tick();
    this.draw();
    requestAnimationFrame(() => this.loop());
  }

  draw() {
    for (const e of this.edges) {
      const a = e.sourceNode, b = e.targetNode;
      e.line.setAttribute("x1", a.x); e.line.setAttribute("y1", a.y);
      e.line.setAttribute("x2", b.x); e.line.setAttribute("y2", b.y);
    }
    for (const n of this.nodes) n.g.setAttribute("transform", `translate(${n.x},${n.y})`);
  }

  // Light up one colour group (legend hover); null restores the normal view.
  highlightCluster(cluster) {
    if (cluster == null) {
      this.highlight(this.selected);
      return;
    }
    this.svg.classList.add("focus");
    for (const n of this.nodes) n.g.classList.toggle("lit", n.cluster === cluster);
    for (const e of this.edges) {
      e.line.classList.toggle("lit", e.sourceNode.cluster === cluster && e.targetNode.cluster === cluster);
    }
  }

  highlight(node) {
    this.svg.classList.toggle("focus", Boolean(node));
    for (const n of this.nodes) {
      n.g.classList.toggle("lit", Boolean(node) && (n === node || node.neighbours.has(n.id)));
    }
    for (const e of this.edges) {
      e.line.classList.toggle("lit", Boolean(node) && (e.sourceNode === node || e.targetNode === node));
    }
  }

  // Mark a node as selected and glide it to the centre of the visible area.
  // leftInset is the width covered by the note panel on the left.
  select(id, leftInset = 0) {
    const node = this.byId.get(id) || null;
    if (this.selected) this.selected.g.classList.remove("selected");
    this.selected = node;
    this.highlight(node);
    if (!node) return;
    node.g.classList.add("selected");
    const rect = this.svg.getBoundingClientRect();
    const k = Math.max(this.view.k, 1);
    const cx = leftInset + (rect.width - leftInset) / 2;
    this.animateTo({ x: cx - node.x * k, y: rect.height / 2 - node.y * k, k });
  }

  neighboursOf(id) {
    const node = this.byId.get(id);
    return node ? [...node.neighbours].map((n) => this.byId.get(n)) : [];
  }

  animateTo(target, duration = 450) {
    this.stopCamera();
    const from = { ...this.view };
    const t0 = performance.now();
    const ease = (t) => 1 - Math.pow(1 - t, 3);
    const step = (now) => {
      const t = Math.min(1, (now - t0) / duration);
      for (const key of ["x", "y", "k"]) this.view[key] = from[key] + (target[key] - from[key]) * ease(t);
      this.applyView();
      if (t < 1) this.cameraFrame = requestAnimationFrame(step);
    };
    this.cameraFrame = requestAnimationFrame(step);
  }

  stopCamera() {
    cancelAnimationFrame(this.cameraFrame);
  }
}
