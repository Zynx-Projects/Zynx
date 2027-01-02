#!/usr/bin/env python3
"""Enforces the architectural boundary of Zynx `std/net/net.zx`.

`std/net/net.zx` is restricted to lowest-level cross-platform OS networking primitives
(raw sockets, sockaddr codecs, socket options, shutdown, poll, L2 Ethernet/BPF, and
stateless IP/CIDR/MAC value types & parsers).

High-level application networking conveniences (DNS, HTTP/TLS, buffered streams,
line readers, connection pooling, endpoint hostname resolution, MemPipe, etc.) belong
in `Zynx-Packages` (`zx-net`, `zx-dns`, `zx-tls`, `zx-http`).
"""

from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
STD_NET = ROOT / "std" / "net" / "net.zx"

# Explicit allowlist of scoped public symbols (`<symbol>` at top level or `<Class>.<member>`).
ALLOWED_SYMBOLS = frozenset({
    # Constants & init
    "SHUT_RD", "SHUT_WR", "SHUT_RDWR",
    "POLL_IN", "POLL_OUT", "POLL_ERR", "POLL_HUP", "POLL_NVAL",
    "ETH_HDR_LEN", "ETH_TYPE_IPV4", "ETH_TYPE_ARP", "ETH_TYPE_IPV6", "ETH_P_ALL",
    "AF_INET", "afInet6", "SOCK_STREAM", "SOCK_DGRAM", "IPPROTO_TCP", "IPPROTO_UDP",
    "netInit",
    # Raw sockaddr codecs & socket options / queries
    "encodeSockAddrV4", "encodeSockAddrV6", "decodeSockAddr",
    "setSocketRecvTimeout", "setSocketSendTimeout", "setSocketReuseAddr",
    "setSocketNoDelay", "setSocketKeepAlive", "setNonBlocking",
    "shutdownSocket", "getSocketLocalAddr", "getSocketPeerAddr",
    # Low-level connect & poll
    "tcpConnectFd", "tcpConnectTimeout", "tcpConnectV6", "tcpConnectV6Timeout",
    "PollFd", "pollFds", "pollOne",
    # Raw RAII handles
    "TcpStream",
    "TcpStream.rawFd", "TcpStream.isOpen", "TcpStream.send", "TcpStream.recv",
    "TcpStream.close", "TcpStream.setTimeout", "TcpStream.setRecvTimeout",
    "TcpStream.setSendTimeout", "TcpStream.setNoDelay", "TcpStream.setKeepAlive",
    "TcpStream.shutdownWrite", "TcpStream.localAddr", "TcpStream.peerAddr",
    "TcpStream.setNonBlocking",
    "TcpListener",
    "TcpListener.bindAndListen", "TcpListener.bindAndListenV6", "TcpListener.bindAddr",
    "TcpListener.acceptFd", "TcpListener.localAddr", "TcpListener.rawFd",
    "TcpListener.setNonBlocking", "TcpListener.close",
    "UdpSocket",
    "UdpSocket.bind", "UdpSocket.bindV6", "UdpSocket.bindAddr",
    "UdpSocket.sendTo", "UdpSocket.sendToV6", "UdpSocket.sendToAddr",
    "UdpSocket.recvFrom", "UdpSocket.recvFromAddr", "UdpSocket.localAddr",
    "UdpSocket.rawFd", "UdpSocket.setRecvTimeout", "UdpSocket.setNonBlocking",
    "UdpSocket.close",
    # Layer-2 Ethernet / BPF primitives
    "MacAddr", "EthHeader", "parseMac", "encodeEthHeader", "decodeEthHeader",
    "ifaceIndex", "ifaceMacAddr",
    "L2Socket", "L2Socket.rawFd", "L2Socket.open", "L2Socket.sendFrame",
    "L2Socket.recvFrame", "L2Socket.close",
    # Stateless IP / CIDR / SocketAddr / MAC value types & pure helpers
    "Ipv4Addr", "parseIpv4", "ipv4Eq", "ipv4ToU32", "ipv4FromU32", "formatIpv4",
    "ipv4IsUnspecified", "ipv4IsBroadcast", "ipv4IsLoopback", "ipv4IsLinkLocal",
    "ipv4IsMulticast", "ipv4IsPrivate",
    "Ipv6Addr", "ipv6Eq", "ipv6ToIpv4Mapped", "ipv6IsUnspecified", "ipv6IsLoopback",
    "ipv6IsMulticast", "ipv6IsLinkLocal", "ipv6IsUniqueLocal", "parseIpv6", "formatIpv6",
    "IpAddr", "parseIp", "formatIp", "ipIsLoopback", "ipIsUnspecified",
    "ipIsMulticast", "ipIsPrivate",
    "Ipv4Cidr", "parseIpv4Cidr", "ipv4CidrNetmask", "ipv4CidrNetwork",
    "ipv4CidrBroadcast", "ipv4CidrContains", "formatIpv4Cidr",
    "Ipv6Cidr", "parseIpv6Cidr", "ipv6CidrContains", "ipv6CidrNetwork", "formatIpv6Cidr",
    "SocketAddr", "parseSocketAddr", "formatSocketAddr",
    "macEq", "macIsZero", "macIsBroadcast", "macIsMulticast", "macIsUnicast",
    "macIsLocalAdmin", "macIsGlobalUnique", "macOui", "formatMac", "formatMacColon",
})

# High-level helpers permanently forbidden in `std/net/net.zx` (belong in `zx-net` or higher packages).
FORBIDDEN_NAMES = frozenset({
    "TcpStream.sendAllRaw", "TcpStream.sendAll", "TcpStream.sendAllTimeout",
    "TcpStream.recvSome", "TcpStream.recvExact", "TcpStream.readLine",
    "TcpStream.readAll", "TcpStream.localPort",
    "TcpListener.bind", "TcpListener.bindWithBacklog", "TcpListener.acceptStream",
    "TcpListener.localPort",
    "UdpSocket.bindStr", "UdpSocket.localPort",
    "tcpConnectSocketAddr", "tcpConnectAddr",
})

FORBIDDEN_SUBSTR_RE = re.compile(
    r"(Http|Https|Dns|Tls|Cookie|Router|Pool|Redirect|Gzip|Endpoint|MemPipe|ByteTransport)"
)

PUB_DECL_RE = re.compile(
    r"^pub\s+(?:fn|struct|class|enum|interface|val(?:\s+\w+)?)\s+([A-Za-z_]\w*)"
)
CLASS_DECL_RE = re.compile(r"^pub\s+class\s+([A-Za-z_]\w*)")


def extract_public_symbols(path: pathlib.Path) -> list[tuple[int, str]]:
    found: list[tuple[int, str]] = []
    depth = 0
    current_class: str | None = None
    class_depth = -1
    for lineno, raw in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        stripped = raw.strip()
        if not stripped.startswith("//"):
            if depth == 0:
                cm = CLASS_DECL_RE.match(stripped)
                if cm:
                    current_class = cm.group(1)
                    class_depth = 0
            pm = PUB_DECL_RE.match(stripped)
            if pm:
                name = pm.group(1)
                if current_class is not None and depth == class_depth + 1:
                    found.append((lineno, f"{current_class}.{name}"))
                elif depth == 0:
                    found.append((lineno, name))
        # Track brace depth crudely while ignoring string literals.
        in_str = False
        esc = False
        for ch in raw:
            if esc:
                esc = False
                continue
            if ch == "\\" and in_str:
                esc = True
                continue
            if ch == '"':
                in_str = not in_str
                continue
            if in_str:
                continue
            if ch == "/" and not in_str:
                pass
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if current_class is not None and depth == class_depth:
                    current_class = None
                    class_depth = -1
    return found


def main() -> int:
    if not STD_NET.exists():
        print(f"check_net_boundary: missing {STD_NET}", file=sys.stderr)
        return 2
    syms = extract_public_symbols(STD_NET)
    errors: list[str] = []
    for lineno, sym in syms:
        if sym in FORBIDDEN_NAMES:
            errors.append(
                f"{STD_NET.relative_to(ROOT)}:{lineno}: forbidden high-level symbol '{sym}' (use zx-net)"
            )
        elif FORBIDDEN_SUBSTR_RE.search(sym.split(".")[-1]):
            errors.append(
                f"{STD_NET.relative_to(ROOT)}:{lineno}: high-level protocol symbol '{sym}' belongs in Zynx-Packages"
            )
        elif sym not in ALLOWED_SYMBOLS:
            errors.append(
                f"{STD_NET.relative_to(ROOT)}:{lineno}: unapproved pub symbol '{sym}' in std/net/net.zx "
                "(keep std/net/net minimal; put app conveniences in zx-net)"
            )
    if errors:
        for err in errors:
            print(f"[FAIL] {err}", file=sys.stderr)
        return 1
    print(f"[PASS] std/net/net.zx boundary verified ({len(syms)} pub symbols, all low-level)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
