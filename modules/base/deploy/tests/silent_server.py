"""Accepts connections and never answers them. Writes its port to the file given as argument."""

import socket
import sys
from pathlib import Path

server = socket.create_server(("127.0.0.1", 0))
Path(sys.argv[1]).write_text(str(server.getsockname()[1]))
connections = []
while True:
    connections.append(server.accept())  # kept open, otherwise the client sees the end
