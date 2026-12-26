#!/bin/bash
# Checks the Go server the same way on every Mac and in CI.
#
#   scripts/backend.sh lint           format, bugs and import rules
#   scripts/backend.sh test [args]    every test, with a throwaway PostgreSQL
#   scripts/backend.sh check          both, side by side
#   scripts/backend.sh format         fix formatting and imports
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LINT_VERSION=2.16.0
LINT="$ROOT/.build/tools/golangci-lint-$LINT_VERSION"

checksum() {
    case "$1" in
        darwin-amd64) echo 7710ab59de86192b35ec8426689c2f872a76ee4bd9bb32d1b5250a46bcdbe073 ;;
        darwin-arm64) echo 8f3104e0d219eab74e020263cc3b7a19f5b8868bbf4778ccce2eaaa86bfe5bcf ;;
        linux-amd64) echo 9bb2f6f4a1d527a30f4dbf185efcb6435e86578f3bef62eb0a476467ca15e758 ;;
        linux-arm64) echo 528fd13315d32c624407cbd1f8e0193cbb469c3911ff5c998fbc5a40091e1066 ;;
        *) echo "No linter is set up for $1." >&2; return 1 ;;
    esac
}

# One pinned version, so a new release never changes what passes. It stays in .build.
install_linter() {
    [ ! -x "$LINT" ] || return 0
    local platform expected archive folder
    platform="$(go env GOHOSTOS)-$(go env GOHOSTARCH)"
    expected="$(checksum "$platform")"
    folder="$(mktemp -d)"
    archive="golangci-lint-$LINT_VERSION-$platform"
    echo "Getting golangci-lint $LINT_VERSION" >&2
    curl -fsSL --retry 3 -o "$folder/lint.tar.gz" \
        "https://github.com/golangci/golangci-lint/releases/download/v$LINT_VERSION/$archive.tar.gz"
    if ! echo "$expected  $folder/lint.tar.gz" | shasum -a 256 -c - >/dev/null; then
        rm -rf "$folder"
        echo "The linter download does not match its checksum." >&2
        return 1
    fi
    tar -xzf "$folder/lint.tar.gz" -C "$folder"
    mkdir -p "$(dirname "$LINT")"
    mv "$folder/$archive/golangci-lint" "$LINT"
    rm -rf "$folder"
}

lint() {
    install_linter
    cd "$ROOT/server"
    "$LINT" run ./...
}

format() {
    install_linter
    cd "$ROOT/server"
    "$LINT" fmt ./...
}

DATABASE=""
stop_database() {
    [ -z "$DATABASE" ] || docker rm -f "$DATABASE" >/dev/null 2>&1 || true
}

# Never the development database: its own container, port and memory-only storage.
start_database() {
    docker info >/dev/null 2>&1 || {
        echo "Start Docker Desktop, or set TEST_DATABASE_URL to a disposable PostgreSQL database." >&2
        return 1
    }
    trap stop_database EXIT
    trap 'exit 130' INT TERM
    DATABASE="foglio-test-$$"
    docker run --detach --rm --name "$DATABASE" --tmpfs /var/lib/postgresql/data \
        --env POSTGRES_PASSWORD=test --env POSTGRES_DB=foglio_test --publish 127.0.0.1::5432 \
        public.ecr.aws/docker/library/postgres:17-alpine >/dev/null || return 1
    local tries=0 address
    until docker exec "$DATABASE" pg_isready -q -h 127.0.0.1 -U postgres -d foglio_test; do
        tries=$((tries + 1))
        [ "$tries" -lt 60 ] || { echo "PostgreSQL did not start." >&2; return 1; }
        sleep 0.5
    done
    address="$(docker port "$DATABASE" 5432/tcp)" || return 1
    export TEST_DATABASE_URL="postgres://postgres:test@$address/foglio_test?sslmode=disable"
}

run_tests() {
    [ -n "${TEST_DATABASE_URL:-}" ] || start_database || return 1
    cd "$ROOT/server"
    [ $# -gt 0 ] || set -- ./...
    go test -race -count=1 "$@"
}

check() {
    local log status=0 linting
    log="$(mktemp)"
    ( lint ) >"$log" 2>&1 &
    linting=$!
    ( run_tests ) || status=1
    wait "$linting" || status=1
    echo "Linter:"
    cat "$log"
    rm -f "$log"
    return "$status"
}

command="${1:-}"
[ $# -eq 0 ] || shift
case "$command" in
    lint) lint ;;
    format) format ;;
    test) run_tests "$@" ;;
    check) check ;;
    *) sed -n '2,7p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
