"""A throwaway Foglio server with its own database. It never touches a real library."""

import json
import os
import pathlib
import secrets
import shutil
import signal
import socket
import subprocess
import tempfile
import time
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
WORK = ROOT / ".build" / "tester"
POSTGRES = "public.ecr.aws/docker/library/postgres:17-alpine"


class Problem(Exception):
    """Something the person running the tester has to fix. It is not a bug in Foglio."""


def run(*command, **options):
    done = subprocess.run(command, capture_output=True, text=True, **options)
    if done.returncode:
        raise Problem(f"{' '.join(map(str, command[:3]))} failed:\n{(done.stderr or done.stdout).strip()[-2000:]}")
    return done.stdout.strip()


def copy_server(source, folder):
    """Copies the server's code from a folder, branch or commit, and returns what it was."""
    folder.mkdir(parents=True)
    path = pathlib.Path(source).expanduser()
    if (path / "server" / "go.mod").is_file():
        shutil.copytree(path / "server", folder / "server")
        return f"the folder {path.resolve()}"
    try:
        commit = run("git", "-C", ROOT, "rev-parse", "--verify", "--end-of-options", source + "^{commit}")
    except Problem:
        raise Problem(f"There is no branch, commit or Foglio folder called {source}. Run git fetch if it is new.") from None
    archive = subprocess.Popen(["git", "-C", ROOT, "archive", commit, "server"], stdout=subprocess.PIPE)
    unpacked = subprocess.run(["tar", "-x", "-C", folder], stdin=archive.stdout)
    if archive.wait() or unpacked.returncode:
        raise Problem(f"Could not copy the server from {source}.")
    return f"{source} ({commit[:7]})"


def build(folder):
    binary = folder / "foglio"
    run("go", "build", "-C", folder / "server", "-o", binary, "./cmd/foglio")
    return binary


class Database:
    """One PostgreSQL container that keeps everything in memory. Each server gets its own database."""

    def __init__(self):
        self.name = "foglio-tester-" + secrets.token_hex(4)

    def start(self):
        try:
            run("docker", "info")
        except (Problem, FileNotFoundError):
            raise Problem("Start Docker, then try again.") from None
        run("docker", "run", "--detach", "--rm", "--name", self.name, "--tmpfs", "/var/lib/postgresql/data",
            "--env", "POSTGRES_PASSWORD=test", "--publish", "127.0.0.1::5432", POSTGRES, "-c", "max_connections=300")
        for _ in range(120):
            ready = subprocess.run(["docker", "exec", self.name, "pg_isready", "-q", "-h", "127.0.0.1", "-U", "postgres"])
            if ready.returncode == 0:
                self.address = run("docker", "port", self.name, "5432/tcp").splitlines()[0]
                return
            time.sleep(0.5)
        raise Problem("PostgreSQL did not start.")

    def create(self, name):
        run("docker", "exec", self.name, "createdb", "-h", "127.0.0.1", "-U", "postgres", name)
        return f"postgres://postgres:test@{self.address}/{name}?sslmode=disable"

    def stop(self):
        subprocess.run(["docker", "rm", "--force", self.name], capture_output=True)


class LocalDatabase:
    """The same from PostgreSQL's own programs, for machines without Docker such as GitHub's Macs."""

    def __init__(self, programs):
        self.programs, self.name = pathlib.Path(programs), tempfile.mkdtemp(prefix="foglio-tester-")

    def start(self):
        port = free_port()
        self.address = f"127.0.0.1:{port}"
        run(self.programs / "initdb", "--pgdata", self.name + "/data", "--username", "postgres", "--auth", "trust")
        # Its output goes to a file, because it keeps running after pg_ctl ends.
        run(self.programs / "pg_ctl", "start", "--wait", "--pgdata", self.name + "/data", "--log", self.name + "/log",
            "--options", f"-p {port} -c listen_addresses=127.0.0.1 -c unix_socket_directories= -c max_connections=300 -c fsync=off")

    def create(self, name):
        run(self.programs / "createdb", "-h", "127.0.0.1", "-p", self.address.split(":")[1], "-U", "postgres", name)
        return f"postgres://postgres@{self.address}/{name}?sslmode=disable"

    def stop(self):
        stop_local(self.programs, self.name)


def stop_local(programs, folder):
    subprocess.run([pathlib.Path(programs) / "pg_ctl", "stop", "--mode", "immediate", "--pgdata", folder + "/data"], capture_output=True)
    shutil.rmtree(folder, ignore_errors=True)


def new_database():
    """TESTER_POSTGRES is the folder with initdb and pg_ctl. Without it, the database runs in Docker."""
    programs = os.environ.get("TESTER_POSTGRES")
    return LocalDatabase(programs) if programs else Database()


def free_port():
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        return free.getsockname()[1]


class Server:
    def __init__(self, binary, dsn, log):
        self.binary, self.dsn, self.log = str(binary), dsn, pathlib.Path(log)

    def start(self):
        self.port = free_port()
        # Settings from the person's shell stay out, such as keys for the real GitHub.
        env = {"PATH": os.environ["PATH"], "DATABASE_URL": self.dsn, "HTTP_ADDR": f"127.0.0.1:{self.port}", "FOGLIO_LOCAL_DEV": "1"}
        run(self.binary, "migrate", env=env)
        with self.log.open("w") as log:
            self.process = subprocess.Popen([self.binary], env=env, stdout=log, stderr=log, start_new_session=True)
        self.pid = self.process.pid
        for _ in range(100):
            if self.process.poll() is not None:
                break
            try:
                direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))
                direct.open(f"http://127.0.0.1:{self.port}/healthz", timeout=2).close()
                return
            except OSError:
                time.sleep(0.1)
        raise Problem("The server did not start:\n" + self.log.read_text()[-2000:])

    def stop(self):
        self.process.terminate()
        self.process.wait(15)


def stop_saved(state):
    """Stops a world that an earlier command left running, and only that one."""
    command = subprocess.run(["ps", "-o", "command=", "-p", str(state["pid"])], capture_output=True, text=True).stdout
    if state["binary"] in command:
        os.kill(state["pid"], signal.SIGTERM)
    if state["programs"]:
        stop_local(state["programs"], state["container"])
    else:
        subprocess.run(["docker", "rm", "--force", state["container"]], capture_output=True)


def save(path, value):
    path.write_text(json.dumps(value, indent=1, ensure_ascii=False))
