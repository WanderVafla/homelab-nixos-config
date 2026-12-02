// Small force-directed layout: node repulsion, edge springs, gentle pull to the centre.
// Nodes get x, y, vx, vy; a node with fx/fy set stays pinned there (used while dragging).

// "hub" springs tie the MOC to every note; they are long and weak so the MOC
// does not pull the whole graph into one knot.
const SPRING_LENGTH = { route: 120, link: 160, up: 260, hub: 260 };
const SPRING_STRENGTH = { route: 0.05, link: 0.025, up: 0.004, hub: 0.004 };
const REPULSION = 14000;
const CENTER_PULL = 0.006;
const DAMPING = 0.6;
const ALPHA_DECAY = 0.985;
const ALPHA_MIN = 0.005;

export class ForceLayout {
  constructor(nodes, edges) {
    this.nodes = nodes;
    this.edges = edges;
    this.alpha = 1;
    // Screen height / width. The centre pull is stronger along the short side,
    // so the graph grows into the long side (tall phone, wide monitor).
    this.aspect = 1;
    this.placeOnCircle();
  }

  placeOnCircle() {
    const n = this.nodes.length;
    this.nodes.forEach((node, i) => {
      const angle = (i / n) * Math.PI * 2;
      const r = node.group === "moc" ? 0 : 160 + (i % 3) * 30;
      node.x = Math.cos(angle) * r;
      node.y = Math.sin(angle) * r;
      node.vx = node.vy = 0;
    });
  }

  get running() {
    return this.alpha > ALPHA_MIN;
  }

  reheat(alpha = 0.5) {
    this.alpha = Math.max(this.alpha, alpha);
  }

  tick() {
    const { nodes, edges, alpha } = this;

    for (let i = 0; i < nodes.length; i++) {
      const a = nodes[i];
      for (let j = i + 1; j < nodes.length; j++) {
        const b = nodes[j];
        let dx = b.x - a.x, dy = b.y - a.y;
        let d2 = dx * dx + dy * dy;
        if (d2 < 1) { dx = Math.random() - 0.5; dy = Math.random() - 0.5; d2 = 1; }
        const f = (REPULSION * alpha) / d2;
        const d = Math.sqrt(d2);
        a.vx -= (dx / d) * f; a.vy -= (dy / d) * f;
        b.vx += (dx / d) * f; b.vy += (dy / d) * f;
      }
    }

    for (const e of edges) {
      const a = e.sourceNode, b = e.targetNode;
      const dx = b.x - a.x, dy = b.y - a.y;
      const d = Math.sqrt(dx * dx + dy * dy) || 1;
      const kind = a.group === "moc" || b.group === "moc" ? "hub" : e.kind;
      const f = (d - SPRING_LENGTH[kind]) * SPRING_STRENGTH[kind] * alpha;
      a.vx += (dx / d) * f; a.vy += (dy / d) * f;
      b.vx -= (dx / d) * f; b.vy -= (dy / d) * f;
    }

    const pullX = CENTER_PULL * Math.max(1, this.aspect) ** 2;
    const pullY = CENTER_PULL * Math.max(1, 1 / this.aspect) ** 2;
    for (const n of nodes) {
      n.vx -= n.x * pullX * alpha;
      n.vy -= n.y * pullY * alpha;
      if (n.fx != null) {
        n.x = n.fx; n.y = n.fy; n.vx = n.vy = 0;
        continue;
      }
      n.vx *= DAMPING; n.vy *= DAMPING;
      n.x += n.vx; n.y += n.vy;
    }

    this.alpha *= ALPHA_DECAY;
  }
}
