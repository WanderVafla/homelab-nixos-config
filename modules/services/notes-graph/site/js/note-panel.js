// Side panel that slides in from the right and shows one rendered note.

const SWAP_MS = 180; // keep in sync with the fade in style.css

export class NotePanel {
  constructor(root, { onNavigate, onClose }) {
    this.root = root;
    this.onNavigate = onNavigate;
    this.$ = (id) => root.querySelector(`#${id}`);

    this.$("panel-close").addEventListener("click", onClose);
    document.addEventListener("keydown", (ev) => { if (ev.key === "Escape") onClose(); });

    // Wikilinks in the note body and neighbour chips open other notes.
    root.addEventListener("click", (ev) => {
      const link = ev.target.closest("[data-note]");
      if (!link) return;
      ev.preventDefault();
      this.onNavigate(link.dataset.note);
    });
  }

  get isOpen() {
    return this.root.classList.contains("open");
  }

  get width() {
    return this.root.getBoundingClientRect().width;
  }

  open(note, neighbours) {
    if (this.isOpen) {
      this.root.classList.add("swapping");
      clearTimeout(this.swapTimer);
      this.swapTimer = setTimeout(() => {
        this.fill(note, neighbours);
        this.root.classList.remove("swapping");
      }, SWAP_MS);
    } else {
      this.fill(note, neighbours);
      this.root.classList.add("open");
      this.root.setAttribute("aria-hidden", "false");
    }
  }

  close() {
    this.root.classList.remove("open");
    this.root.setAttribute("aria-hidden", "true");
  }

  fill(note, neighbours) {
    this.$("panel-path").textContent = `${note.folder} / ${note.id}`;
    this.$("panel-title").textContent = note.id;
    this.$("panel-props").replaceChildren(...properties(note));
    // The HTML is rendered at build time from the owner's own vault.
    this.$("panel-body").innerHTML = note.html;

    const chips = this.$("panel-neighbours");
    chips.replaceChildren(...neighbours
      .sort((a, b) => (a.order ?? 99) - (b.order ?? 99) || a.id.localeCompare(b.id))
      .map((n) => {
        const chip = document.createElement("button");
        chip.type = "button";
        chip.className = "chip";
        chip.dataset.note = n.id;
        chip.textContent = n.order ? `${n.order}. ${n.id}` : n.id;
        return chip;
      }));
    this.root.querySelector(".panel-scroll").scrollTop = 0;
  }
}

// Rows of the Properties block, like Obsidian shows a note's frontmatter.
function properties(note) {
  const rows = [
    ["шаг маршрута", note.order],
    ["source", note.source],
    ["created", note.created],
    ["tags", note.tags?.length ? note.tags : null],
  ];
  return rows.filter(([, value]) => value).flatMap(([name, value]) => {
    const dt = document.createElement("dt");
    dt.textContent = name;
    const dd = document.createElement("dd");
    if (Array.isArray(value)) {
      dd.append(...value.map((tag) => {
        const span = document.createElement("span");
        span.className = "tag";
        span.textContent = `#${tag}`;
        return span;
      }));
    } else {
      dd.textContent = value;
    }
    return [dt, dd];
  });
}
