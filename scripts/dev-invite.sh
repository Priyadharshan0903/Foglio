#!/usr/bin/env bash
# Create a single local test invitation without using anyone's Keychain identity.
set -euo pipefail
port="${1:-8788}"
[[ "$port" =~ ^[0-9]{1,5}$ ]] || exit 2
owner="$(openssl rand -hex 32)"
post_local_fixture() {
  printf 'Authorization: Bearer %s\n' "$owner" |
    curl -q --noproxy '*' --fail --silent --show-error --max-time 10 \
      -H @- -H 'Content-Type: application/json' --data "$2" "http://127.0.0.1:$port/v1/$1"
}
team="$(post_local_fixture orgs '{"organizationName":"Demo Studio","teamName":"Design","ticketKey":"DSN"}' |
  plutil -extract selectedTeamId raw -o - -)"
code="$(post_local_fixture "teams/$team/invites" '{}' | plutil -extract code raw -o - -)"
printf 'Demo Studio / Design — paste this single-use code in Join organization\n%s\n' "$code"
