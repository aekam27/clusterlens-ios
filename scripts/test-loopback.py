#!/usr/bin/env python3
"""Test the native Mac client against an isolated, disposable TLS MongoDB."""
from pathlib import Path
import json
import os
import secrets
import shutil
import socket
import subprocess
import tempfile
import time

from pymongo import MongoClient

ROOT = Path(__file__).resolve().parents[1]


def certificates(folder):
    def openssl(*args):
        subprocess.run(["openssl", *args], check=True, cwd=folder,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)

    (folder / "ca.cnf").write_text(
        "[req]\ndistinguished_name=dn\nx509_extensions=ca\n[dn]\n[ca]\n"
        "basicConstraints=critical,CA:TRUE\nkeyUsage=critical,keyCertSign,cRLSign\n")
    (folder / "server.cnf").write_text(
        "basicConstraints=critical,CA:FALSE\nsubjectAltName=IP:127.0.0.1,DNS:localhost\n"
        "extendedKeyUsage=serverAuth,clientAuth\n")
    openssl("req", "-new", "-newkey", "rsa:2048", "-nodes", "-x509", "-days", "1",
            "-config", "ca.cnf", "-subj", "/CN=ClusterLens Fixture CA",
            "-keyout", "ca.key", "-out", "cacert.pem")
    openssl("req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
            "-keyout", "server.key", "-out", "server.csr")
    openssl("x509", "-req", "-in", "server.csr", "-days", "1", "-extfile", "server.cnf",
            "-CA", "cacert.pem", "-CAkey", "ca.key", "-CAcreateserial", "-out", "server.crt")
    (folder / "server.pem").write_bytes((folder / "server.crt").read_bytes() +
                                        (folder / "server.key").read_bytes())


def check(folder, port):
    def client(**auth):
        return MongoClient("127.0.0.1", port, tls=True, tlsCAFile=str(folder / "cacert.pem"),
                           serverSelectionTimeoutMS=6000, directConnection=True, **auth)

    setup, loader, reader, writer = (secrets.token_hex(24) for _ in range(4))
    with client() as bootstrap:
        bootstrap.admin.command("createUser", "setup", pwd=setup, roles=[
            {"role": "userAdminAnyDatabase", "db": "admin"}])
    executable = folder / "Loopback"
    rows = json.loads(subprocess.check_output([executable, "--seed"]))
    if len(rows) != 18:
        raise RuntimeError("Unexpected sample size")
    with client(username="setup", password=setup, authSource="admin") as admin:
        admin.fixture.command("createUser", "loader", pwd=loader, roles=[{"role": "readWrite", "db": "fixture"}])
        admin.fixture.command("createUser", "reader", pwd=reader, roles=[{"role": "read", "db": "fixture"}])
        admin.scratch.command("createUser", "writer", pwd=writer, roles=[{"role": "readWrite", "db": "scratch"}])
    with client(username="loader", password=loader, authSource="fixture") as seed:
        db = seed.fixture
        db.orders.insert_many(rows)
        db.pages.insert_many([{"_id": i} for i in range(1, 42)])
        # Exercise the production trust bundle first. Only a separate test
        # process with the disposable CA should accept this loopback server.
        public = folder / "production"
        public.mkdir()
        shutil.copy2(executable, public / executable.name)
        shutil.copy2(ROOT / "ios/ClusterLens/Resources/cacert.pem", public / "cacert.pem")
        subprocess.run([public / executable.name, "--expect-untrusted", str(port)],
                       input=reader + "\n", text=True, cwd=public, check=True, timeout=25)
        subprocess.run([executable, str(port)], input=reader + "\n" + writer + "\n", text=True,
                       cwd=folder, check=True, timeout=75)
        if list(db.orders.find().sort("_id")) != rows or db.pages.count_documents({}) != 41:
            raise RuntimeError("Fixture changed unexpectedly")
        print("PASS fixture remains unchanged")
    with client(username="writer", password=writer, authSource="scratch") as scratch:
        if scratch.scratch.list_collection_names():
            raise RuntimeError("Temporary collection was not dropped")


def main():
    mongod = shutil.which(os.environ.get("MONGOD", "mongod"))
    if not mongod:
        raise SystemExit("Set MONGOD to a local MongoDB 8 server executable")
    with tempfile.TemporaryDirectory(prefix="clusterlens-qa-") as temp:
        folder = Path(temp).resolve()
        subprocess.run(["bash", ROOT / "tests/loopback/build.sh", folder], check=True)
        certificates(folder)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        (folder / "data").mkdir()
        args = [mongod, "--dbpath", "data", "--bind_ip", "127.0.0.1", "--port", str(port),
                "--auth", "--nounixsocket", "--tlsMode", "requireTLS",
                "--tlsCertificateKeyFile", "server.pem", "--tlsCAFile", "cacert.pem",
                "--tlsAllowConnectionsWithoutCertificates", "--setParameter",
                "diagnosticDataCollectionEnabled=false"]
        log_path = folder / "server.log"
        with log_path.open("wb") as log:
            server = subprocess.Popen(args, cwd=folder, stdout=log, stderr=subprocess.STDOUT)
            try:
                for _ in range(200):
                    if server.poll() is not None:
                        raise RuntimeError("Disposable MongoDB failed to start")
                    if "Waiting for connections" in log_path.read_text(errors="replace"):
                        break
                    time.sleep(0.1)
                else:
                    raise RuntimeError("Timed out starting disposable MongoDB")
                check(folder, port)
            finally:
                if server.poll() is None:
                    server.terminate()
                try:
                    server.wait(timeout=40)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()


if __name__ == "__main__":
    main()
