"""Group notes into clusters of densely linked notes, for node colours.

Uses greedy modularity communities (deterministic). Hub notes such as the MOC, which
link to everything, are left out; otherwise they would merge all clusters into one.
"""

import networkx as nx
from networkx.algorithms.community import greedy_modularity_communities


def clusters(node_ids, edges, skip=()):
    """Map node id -> cluster number (0 = largest cluster). Skipped nodes are absent."""
    graph = nx.Graph()
    graph.add_nodes_from(i for i in node_ids if i not in skip)
    graph.add_edges_from((a, b) for a, b in edges if a in graph and b in graph)

    communities = greedy_modularity_communities(graph)
    ordered = sorted(communities, key=lambda c: (-len(c), min(c)))
    return {node: n for n, community in enumerate(ordered) for node in community}
