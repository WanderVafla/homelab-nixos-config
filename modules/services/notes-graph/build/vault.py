"""Read Obsidian notes: frontmatter, body, and wikilink targets."""

import re
from dataclasses import dataclass, field
from pathlib import Path

import yaml

WIKILINK = re.compile(r"(!?)\[\[([^\]|#]+)(#[^\]|]*)?(?:\|([^\]]+))?\]\]")
FRONTMATTER = re.compile(r"\A---\n(.*?)\n---\n?", re.S)


@dataclass
class Note:
    id: str  # file name without .md
    path: Path
    meta: dict
    body: str
    tags: list = field(default_factory=list)

    @property
    def title(self):
        return self.id

    def links(self):
        """Wikilink targets in the body, in order of appearance."""
        return [m.group(2).strip() for m in WIKILINK.finditer(self.body)]

    def meta_link(self, key):
        """Target of a frontmatter link such as up: "[[x]]", or None."""
        value = self.meta.get(key)
        if not isinstance(value, str):
            return None
        m = WIKILINK.search(value)
        return m.group(2).strip() if m else None


def read_note(path):
    text = path.read_text(encoding="utf-8")
    meta, body = {}, text
    m = FRONTMATTER.match(text)
    if m:
        body = text[m.end():]
        try:
            meta = yaml.safe_load(m.group(1)) or {}
        except yaml.YAMLError:
            meta = {}  # templates hold placeholders such as {{date}}
    if not isinstance(meta, dict):
        meta = {}
    tags = meta.get("tags") or []
    if isinstance(tags, str):
        tags = [tags]
    return Note(id=path.stem, path=path, meta=meta, body=body, tags=tags)


class Vault:
    """Index of every note in the vault, looked up by file name, title or alias."""

    def __init__(self, root):
        self.root = Path(root)
        self.by_name = {}
        for path in sorted(self.root.rglob("*.md")):
            if any(part.startswith(".") for part in path.relative_to(self.root).parts):
                continue
            self.by_name.setdefault(path.stem, path)
        self._cache = {}
        self._aliases = None

    def get(self, name):
        """The note a link target points to, or None if it does not exist."""
        path = self.by_name.get(name) or self._alias_index().get(name)
        if path is None:
            return None
        if path not in self._cache:
            self._cache[path] = read_note(path)
        return self._cache[path]

    def _alias_index(self):
        # Built lazily: reading every note is only needed for links that miss by file name.
        if self._aliases is None:
            self._aliases = {}
            for path in self.by_name.values():
                note = read_note(path)
                names = [note.meta.get("title")] + list(note.meta.get("aliases") or [])
                for name in names:
                    if isinstance(name, str):
                        self._aliases.setdefault(name, path)
        return self._aliases
