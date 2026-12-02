"""Render an Obsidian note body to HTML for the side panel."""

import html
import re

import markdown

from vault import WIKILINK

CALLOUT = re.compile(r"^> \[!(\w+)\]\s*(.*)$")
DATAVIEW = re.compile(r"```dataview\n(.*?)\n```", re.S)
DATAVIEW_TAG_LIST = re.compile(r"^LIST FROM .*#([\w/-]+)\s*$", re.I)


def render(note, resolve, tagged):
    """HTML of a note body.

    resolve(name) -> node id or None, used to turn wikilinks into panel links.
    tagged(tag) -> node ids with that tag, used for simple Dataview LIST queries.
    """
    body = _strip_title(note.body)
    body = DATAVIEW.sub(lambda m: _dataview(m.group(1), tagged), body)
    body = _callouts(body)
    body = WIKILINK.sub(lambda m: _wikilink(m, resolve), body)
    return markdown.markdown(body, extensions=["tables", "fenced_code", "sane_lists"])


def _strip_title(body):
    # The panel shows the title in its header, so drop the leading "# title" line.
    return re.sub(r"\A\s*# .*\n", "", body, count=1)


def _dataview(query, tagged):
    m = DATAVIEW_TAG_LIST.match(query.strip())
    if not m:
        return "*Dataview-запрос не поддерживается на этой странице.*"
    return "\n".join(f"- [[{node_id}]]" for node_id in tagged(m.group(1)))


def _callouts(body):
    """Turn "> [!type] Title" blockquotes into <div class="callout"> blocks."""
    out, lines, i = [], body.split("\n"), 0
    while i < len(lines):
        m = CALLOUT.match(lines[i])
        if not m:
            out.append(lines[i])
            i += 1
            continue
        kind, title = m.group(1).lower(), m.group(2) or m.group(1).upper()
        content = []
        i += 1
        while i < len(lines) and lines[i].startswith(">"):
            content.append(lines[i][1:].removeprefix(" "))
            i += 1
        inner = markdown.markdown("\n".join(content))
        out.append(
            f'\n<div class="callout callout-{html.escape(kind)}">'
            f'<div class="callout-title">{html.escape(title)}</div>{inner}</div>\n'
        )
    return "\n".join(out)


def _wikilink(m, resolve):
    if m.group(1):  # embeds (![[...]]) are not supported
        return ""
    target, label = m.group(2).strip(), (m.group(4) or m.group(2)).strip()
    node_id = resolve(target)
    text = html.escape(label)
    if node_id is None:
        return f'<span class="wikilink missing">{text}</span>'
    return f'<a class="wikilink" href="#{html.escape(node_id)}" data-note="{html.escape(node_id)}">{text}</a>'
