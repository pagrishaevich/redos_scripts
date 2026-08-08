#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNNER="${ROOT_DIR}/tests/run-linux-tests.sh"
TMP_DIR="$(mktemp -d)"

cleanup() {
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  [[ "$haystack" == *"$needle"* ]] || fail "ожидался текст: $needle"
}

write_fake_docker() {
  local body="$1"
  printf '%s\n' '#!/usr/bin/env bash' "$body" > "${TMP_DIR}/docker"
  chmod +x "${TMP_DIR}/docker"
}

test_missing_docker_has_install_hint() {
  local output
  if output="$(PATH="/usr/bin:/bin" bash "$RUNNER" 2>&1)"; then
    fail "runner должен завершиться ошибкой без Docker CLI"
  fi
  assert_contains "$output" "brew install colima docker"
}

test_stopped_daemon_has_colima_hint() {
  write_fake_docker 'exit 1'
  local output
  if output="$(PATH="${TMP_DIR}:/usr/bin:/bin" bash "$RUNNER" 2>&1)"; then
    fail "runner должен завершиться ошибкой при недоступном daemon"
  fi
  assert_contains "$output" "colima start"
}

test_runner_uses_read_only_rocky_linux_container() {
  local call_log="${TMP_DIR}/docker-call"
  write_fake_docker 'if [[ "$1" == "info" ]]; then exit 0; fi
printf "%s\n" "$*" > "$DOCKER_CALL_LOG"'

  DOCKER_CALL_LOG="$call_log" PATH="${TMP_DIR}:/usr/bin:/bin" bash "$RUNNER"

  local call
  call="$(cat "$call_log")"
  assert_contains "$call" "run --rm"
  assert_contains "$call" ":/workspace:ro"
  assert_contains "$call" "rockylinux:8"
  assert_contains "$call" "tests/mount-manager-tests.sh"
}

test_missing_docker_has_install_hint
test_stopped_daemon_has_colima_hint
test_runner_uses_read_only_rocky_linux_container

echo "PASS: run-linux-tests"
