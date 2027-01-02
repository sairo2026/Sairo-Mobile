"""Test TLS rejection on this runner without sending an app request off device."""
import socket
import ssl
import subprocess
import tempfile
from pathlib import Path


def disposable_context():
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    with tempfile.TemporaryDirectory() as folder:
        key = Path(folder) / "key.pem"
        cert = Path(folder) / "cert.pem"
        subprocess.run(
            ["openssl", "req", "-newkey", "rsa:2048", "-nodes", "-x509", "-days", "1",
             "-subj", "/CN=localhost", "-keyout", str(key), "-out", str(cert)],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        context.load_cert_chain(cert, key)
    return context


context = disposable_context()
with socket.socket() as listener:
    listener.bind(("127.0.0.1", 9443))
    listener.listen()
    print("ready", flush=True)
    while True:
        client, _ = listener.accept()
        with client:
            client.settimeout(5)
            try:
                with context.wrap_socket(client, server_side=True) as secure:
                    secure.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
            except OSError:
                # The expected client rejects this untrusted certificate.
                continue
