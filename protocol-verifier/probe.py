"""Inspect the first ADB transport reply from a local lab endpoint."""

import argparse
import json
import socket
import struct
import time


HEADER = struct.Struct("<4sIIIII")
LEGACY_VERSION = 0x01000000
SKIP_CHECKSUM_VERSION = 0x01000001
MAX_PAYLOAD = 4096
TIMEOUT = 5.0


class ProtocolError(ValueError):
    pass


def command_magic(command: bytes) -> int:
    return int.from_bytes(command, "little") ^ 0xFFFFFFFF


def read_exact(conn: socket.socket, length: int, deadline: float) -> bytes:
    data = bytearray()
    while len(data) < length:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise TimeoutError("ADB reply timed out")
        conn.settimeout(remaining)
        chunk = conn.recv(length - len(data))
        if not chunk:
            raise ProtocolError("ADB reply ended early")
        data.extend(chunk)
    return bytes(data)


def probe(port: int) -> dict:
    banner = b"host::\0"
    request = HEADER.pack(
        b"CNXN", LEGACY_VERSION, MAX_PAYLOAD, len(banner), sum(banner), command_magic(b"CNXN")
    ) + banner

    deadline = time.monotonic() + TIMEOUT
    with socket.create_connection(("127.0.0.1", port), timeout=TIMEOUT) as conn:
        conn.sendall(request)
        header = read_exact(conn, HEADER.size, deadline)
        command, arg0, arg1, length, checksum, magic = HEADER.unpack(header)
        if magic != command_magic(command) or length > MAX_PAYLOAD:
            raise ProtocolError("Malformed or oversized ADB header")
        payload = read_exact(conn, length, deadline)

    outcome = None
    if command == b"CNXN" and arg0 in (LEGACY_VERSION, SKIP_CHECKSUM_VERSION) and arg1 > 0:
        outcome = "connect-response"
    if command == b"AUTH" and arg0 == 1 and arg1 == 0 and length == 20:
        outcome = "authorization-required"
    if command == b"STLS" and length == 0:
        outcome = "tls-required"
    if outcome is None:
        raise ProtocolError("Unexpected first ADB reply")
    if checksum != sum(payload) and not (
        command == b"CNXN" and arg0 == SKIP_CHECKSUM_VERSION and checksum == 0
    ):
        raise ProtocolError("Incorrect ADB payload checksum")

    return {
        "outcome": outcome,
        "reply": command.decode("ascii"),
        "payload_bytes": length,
        "version": f"0x{arg0:08x}" if command == b"CNXN" else None,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, required=True, help="Explicit port on IPv4 loopback")
    args = parser.parse_args()
    if not 1 <= args.port <= 65535:
        parser.error("--port must be 1 through 65535")
    try:
        print(json.dumps(probe(args.port)))
    except (OSError, ProtocolError) as exc:
        parser.exit(1, f"ADB probe failed: {exc}\n")


if __name__ == "__main__":
    main()
