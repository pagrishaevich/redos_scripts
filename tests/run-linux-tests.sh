#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if ! command -v docker >/dev/null 2>&1; then
  echo "Ошибка: Docker CLI не найден. Установите: brew install colima docker" >&2
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "Ошибка: Docker daemon недоступен. Запустите: colima start" >&2
  exit 1
fi

exec docker run --rm \
  -v "${ROOT_DIR}:/workspace:ro" \
  -w /workspace \
  rockylinux:8 \
  bash -lc '
    set -euo pipefail

    for script_file in \
      mount-manager.sh \
      usb-guard.sh \
      sleep-guard-redos8.sh \
      tests/mount-manager-tests.sh \
      tests/usb-guard-tests.sh \
      tests/sleep-guard-redos8-tests.sh \
      tests/run-linux-tests.sh \
      tests/run-linux-tests-tests.sh
    do
      bash -n "$script_file"
    done

    bash tests/mount-manager-tests.sh
    bash tests/usb-guard-tests.sh
    bash tests/sleep-guard-redos8-tests.sh
  '
