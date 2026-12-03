# ssh ProxyCommand: TCP connect with SO_BINDTODEVICE so the route lookup skips
# Tailscale's table 52 (exit node active, LAN access off). Errors propagate to ssh.
import os, selectors, socket, sys

host, port, dev = sys.argv[1], int(sys.argv[2]), sys.argv[3]
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BINDTODEVICE, dev.encode())
s.settimeout(10)
s.connect((host, port))
s.settimeout(None)

def write_all(fd, data):
    while data:
        data = data[os.write(fd, data):]

sel = selectors.DefaultSelector()
sel.register(0, selectors.EVENT_READ, "stdin")
sel.register(s, selectors.EVENT_READ, "sock")
while True:
    for key, _ in sel.select():
        if key.data == "stdin":
            data = os.read(0, 65536)
            if data:
                s.sendall(data)
            else:
                sel.unregister(0)
                s.shutdown(socket.SHUT_WR)
        else:
            data = s.recv(65536)
            if not data:
                sys.exit(0)
            write_all(1, data)
