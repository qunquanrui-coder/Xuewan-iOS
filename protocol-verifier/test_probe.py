import socket
import struct
import unittest
from concurrent.futures import ThreadPoolExecutor

from probe import ProtocolError, probe


def frame(code: bytes, arg0: int, arg1: int, data: bytes) -> bytes:
    return struct.pack(
        "<4sIIIII", code, arg0, arg1, len(data), sum(data), (~int.from_bytes(code, "little")) & 0xFFFFFFFF
    ) + data


class HandshakeTests(unittest.TestCase):
    def exchange(self, reply: bytes) -> dict:
        def serve() -> None:
            connection, _ = peer.accept()
            with connection, connection.makefile("rb") as source:
                connection.settimeout(2)
                self.assertEqual(source.read(24), bytes.fromhex(
                    "434e584e00000001001000000700000032020000bcb1a7b1"
                ))
                self.assertEqual(source.read(7), b"host::\0")
                connection.sendall(reply)
                connection.shutdown(socket.SHUT_WR)
                self.assertEqual(source.read(1), b"")

        with socket.socket() as peer, ThreadPoolExecutor(max_workers=1) as workers:
            peer.settimeout(2)
            peer.bind(("127.0.0.1", 0))
            peer.listen()
            server = workers.submit(serve)
            try:
                return probe(peer.getsockname()[1])
            finally:
                server.result(timeout=3)

    def test_connect(self):
        result = self.exchange(frame(b"CNXN", 0x01000000, 4096, b"device::\0"))
        self.assertEqual(result["outcome"], "connect-response")

    def test_authorization_requested_and_no_reply_sent(self):
        result = self.exchange(frame(b"AUTH", 1, 0, bytes(range(20))))
        self.assertEqual(result["outcome"], "authorization-required")

    def test_tls_requested_and_no_upgrade_sent(self):
        result = self.exchange(frame(b"STLS", 0x01000000, 0, b""))
        self.assertEqual(result["outcome"], "tls-required")

    def test_corrupt_checksum(self):
        with self.assertRaisesRegex(ProtocolError, "checksum"):
            self.exchange(frame(b"AUTH", 1, 0, bytes(range(20)))[:-1] + b"Z")

    def test_short_reply(self):
        with self.assertRaisesRegex(ProtocolError, "ended early"):
            self.exchange(b"CNXN")

    def test_oversized_header(self):
        head = bytearray(frame(b"AUTH", 1, 0, bytes(range(20)))[:24])
        struct.pack_into("<I", head, 12, 4097)
        with self.assertRaisesRegex(ProtocolError, "oversized"):
            self.exchange(head)


if __name__ == "__main__":
    unittest.main()
