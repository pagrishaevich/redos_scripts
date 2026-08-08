# Linux Shell Testing and Credentials Authentication Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Enable reliable Linux shell-script tests on macOS and reduce `mount-manager.sh` to username/password authentication with an optional manually entered domain.

**Architecture:** Colima provides a lightweight Linux VM and Docker runtime on macOS. A repository-owned runner launches the existing test suites in an unprivileged, read-only `rockylinux:8` container; `mount-manager.sh` then keeps one credentials-based CIFS path and a new password-free preset format.

**Tech Stack:** Bash, Colima, Docker CLI, Rocky Linux 8 container, existing shell test harnesses, Graphify, Git/GitHub CLI.

---

## File structure

- Create `tests/run-linux-tests.sh`: macOS-facing entrypoint that validates Docker and runs all checks in Linux.
- Create `tests/run-linux-tests-tests.sh`: host-safe tests for runner diagnostics and Docker arguments.
- Modify `mount-manager.sh`: remove Kerberos and old preset fields; keep one credentials flow.
- Modify `tests/mount-manager-tests.sh`: replace Kerberos coverage with credentials, preset, and interactive-flow coverage.
- Modify `sleep-guard-redos8.sh` file mode: make the documented executable script runnable in Linux tests.
- Modify `README.md`: document macOS setup, the Linux runner, optional domains, and the new preset format.

### Task 1: Provision the macOS Linux runtime

**Files:**
- No repository files change in this task.

- [ ] **Step 1: Confirm the current runtime is absent or stopped**

Run:

```bash
command -v docker || true
command -v colima || true
```

Expected before setup: one or both commands produce no path.

- [ ] **Step 2: Install the supported host tools**

Run:

```bash
brew install colima docker
```

Expected: Homebrew installs the stable Colima formula, Docker CLI, and required Lima dependencies without errors.

- [ ] **Step 3: Start the Linux VM**

Run:

```bash
colima start
```

Expected: Colima reports a running Docker runtime.

- [ ] **Step 4: Verify Linux container execution**

Run:

```bash
docker run --rm rockylinux:8 bash -lc 'printf "os=%s bash=%s\n" "$(uname -s)" "$BASH_VERSION"'
```

Expected: output begins with `os=Linux bash=4` or a newer Bash version.

### Task 2: Add a tested Linux test runner

**Files:**
- Create: `tests/run-linux-tests-tests.sh`
- Create: `tests/run-linux-tests.sh`
- Modify mode: `sleep-guard-redos8.sh`

- [ ] **Step 1: Write failing tests for runner diagnostics and invocation**

Create `tests/run-linux-tests-tests.sh`:

```bash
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
```

- [ ] **Step 2: Run the runner tests and verify RED**

Run:

```bash
bash tests/run-linux-tests-tests.sh
```

Expected: FAIL because `tests/run-linux-tests.sh` does not exist.

- [ ] **Step 3: Implement the minimal Linux runner**

Create `tests/run-linux-tests.sh`:

```bash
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
```

Make both entrypoints executable:

```bash
chmod +x tests/run-linux-tests.sh tests/run-linux-tests-tests.sh
```

- [ ] **Step 4: Verify the runner unit tests are GREEN**

Run:

```bash
bash tests/run-linux-tests-tests.sh
```

Expected: `PASS: run-linux-tests`.

- [ ] **Step 5: Run the real Linux suite and capture the existing mode failure**

Run:

```bash
tests/run-linux-tests.sh
```

Expected at this point: mount-manager and usb-guard tests pass; sleep-guard tests fail with `Permission denied` because `sleep-guard-redos8.sh` is currently mode `100644`.

- [ ] **Step 6: Make the documented sleep-guard entrypoint executable**

Run:

```bash
chmod +x sleep-guard-redos8.sh
```

- [ ] **Step 7: Verify the complete baseline in Linux**

Run:

```bash
tests/run-linux-tests.sh
```

Expected:

```text
PASS: mount-manager
PASS: usb-guard
PASS: sleep-guard-redos8
```

- [ ] **Step 8: Commit the Linux runner**

```bash
git add tests/run-linux-tests.sh tests/run-linux-tests-tests.sh sleep-guard-redos8.sh
git commit -m "test: add Rocky Linux shell test runner"
```

### Task 3: Remove Kerberos and retain one validated credentials path

**Files:**
- Modify: `tests/mount-manager-tests.sh:26-141,143-258,276-290`
- Modify: `mount-manager.sh:90-386,389-532`

- [ ] **Step 1: Replace Kerberos tests with failing credentials-only tests**

Remove the five `test_kerberos_*` functions, `test_domain_mode_detects_realm_membership`, and their calls. Add these helpers and tests to `tests/mount-manager-tests.sh`:

```bash
assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  [[ "$haystack" != *"$needle"* ]] || fail "не ожидался текст: $needle"
}

test_kerberos_support_is_removed() {
  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"

  local function_name
  for function_name in \
    is_domain_joined \
    detect_domain_name \
    build_kerberos_principal \
    run_as_login_user \
    ensure_kerberos_ticket \
    build_kerberos_mount_options \
    resolve_kerberos_server_name \
    select_kerberos_server_name \
    mount_share_kerberos
  do
    if declare -F "$function_name" >/dev/null; then
      fail "Kerberos-функция должна быть удалена: $function_name"
    fi
  done

  local source_text
  source_text="$(cat "$SCRIPT")"
  assert_not_contains "$source_text" "cifs.upcall"
  assert_not_contains "$source_text" "kinit"
  assert_not_contains "$source_text" "sec=krb5"
}

test_credentials_file_requires_username() {
  local cred_file
  cred_file="$(mktemp)"
  rm -f "$cred_file"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  if create_credentials_file "" "secret" "" "$cred_file" >/dev/null 2>&1; then
    fail "пустой логин должен отклоняться"
  fi
  [[ ! -e "$cred_file" ]] || fail "credentials-файл не должен создаваться"
}

test_credentials_file_requires_password() {
  local cred_file
  cred_file="$(mktemp)"
  rm -f "$cred_file"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  if create_credentials_file "ivan" "" "" "$cred_file" >/dev/null 2>&1; then
    fail "пустой пароль должен отклоняться"
  fi
  [[ ! -e "$cred_file" ]] || fail "credentials-файл не должен создаваться"
}

test_credentials_file_supports_optional_domain() {
  local without_domain with_domain
  without_domain="$(mktemp)"
  with_domain="$(mktemp)"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  create_credentials_file "local-user" "secret" "" "$without_domain" >/dev/null
  create_credentials_file "domain-user" "secret" "EXAMPLE" "$with_domain" >/dev/null

  assert_not_contains "$(cat "$without_domain")" "domain="
  assert_contains "$(cat "$with_domain")" "domain=EXAMPLE"

  rm -f "$without_domain" "$with_domain"
}
```

Call the new tests before the existing fstab tests:

```bash
test_kerberos_support_is_removed
test_credentials_file_requires_username
test_credentials_file_requires_password
test_credentials_file_supports_optional_domain
```

Update every fstab test to the final six-argument interface:

```bash
add_to_fstab_entry "srv" "share" "share" "/root/.smbuser_test" "1000" "1001" >/dev/null
```

- [ ] **Step 2: Verify RED in Linux**

Run:

```bash
tests/run-linux-tests.sh
```

Expected: FAIL with `Kerberos-функция должна быть удалена` before implementation.

- [ ] **Step 3: Remove Kerberos dependencies and helper functions**

Replace `check_dependencies()` with:

```bash
check_dependencies() {
    command -v mount.cifs &>/dev/null || {
        echo -e "${RED}Ошибка: не установлен cifs-utils${NC}"
        echo "Установите: dnf install cifs-utils"
        exit 1
    }

    if ! command -v smbclient &>/dev/null; then
        echo -e "${YELLOW}Предупреждение: smbclient не найден (для диагностики может потребоваться)${NC}"
    fi
}
```

Delete the complete definitions of:

```text
is_domain_joined
detect_domain_name
build_kerberos_principal
run_as_login_user
ensure_kerberos_ticket
build_kerberos_mount_options
is_ipv4_address
resolve_kerberos_server_name
select_kerberos_server_name
mount_share_kerberos
```

- [ ] **Step 4: Reject missing credentials before creating a file**

Add this block near the beginning of `create_credentials_file()`, before calculating `cred_file`:

```bash
    if [[ -z "$username" || -z "$password" ]]; then
        echo -e "${RED}Ошибка: имя пользователя и пароль обязательны${NC}" >&2
        return 1
    fi
```

Keep the existing conditional write of `domain=` only when `domain` is nonempty.

- [ ] **Step 5: Simplify mount and fstab function interfaces**

Use these final argument layouts:

```bash
mount_share() {
    local server="$1"
    local share="$2"
    local mount_name="$3"
    local cred_file="$4"
    local add_to_fstab="$5"
    local user_uid="${6:-}"
    local user_gid="${7:-}"
```

Remove the direct-mount `is_domain`/`nofail` conditional. Use this fstab call after a successful mount:

```bash
            add_to_fstab_entry "$server" "$share" "$mount_name" "$cred_file" "$user_uid" "$user_gid"
```

Use this final fstab interface and one option builder:

```bash
add_to_fstab_entry() {
    local server="$1"
    local share="$2"
    local mount_name="$3"
    local cred_file="$4"
    local user_uid="${5:-}"
    local user_gid="${6:-}"

    local mount_point="${MOUNT_BASE}/${mount_name}/"
    local fstab_opts=""

    if [[ -z "$user_uid" || -z "$user_gid" ]]; then
        local owner_info
        local owner_user
        if ! owner_info=$(resolve_mount_owner); then
            return 1
        fi
        IFS=':' read -r owner_user user_uid user_gid <<< "$owner_info"
    fi

    fstab_opts="$(build_credentials_mount_options "$cred_file" "$user_uid" "$user_gid")"
    fstab_opts="$(build_fstab_mount_options "$fstab_opts")"
```

Keep the existing backup, replacement, append, and daemon-reload behavior below this block.

- [ ] **Step 6: Verify GREEN in Linux**

Run:

```bash
tests/run-linux-tests.sh
```

Expected: all three suites print `PASS`.

- [ ] **Step 7: Commit the credentials-only mount path**

```bash
git add mount-manager.sh tests/mount-manager-tests.sh
git commit -m "refactor!: remove Kerberos mount mode"
```

### Task 4: Replace the preset format and prompt for passwords at load time

**Files:**
- Modify: `tests/mount-manager-tests.sh`
- Modify: `mount-manager.sh:647-740`

- [ ] **Step 1: Add failing tests for the new preset contract**

Add to `tests/mount-manager-tests.sh`:

```bash
test_config_omits_password_and_domain_mode() {
  local config_file
  config_file="$(mktemp)"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  CONFIG_FILE="$config_file"
  save_to_config "docs" "srv" "share" "ivan" "EXAMPLE" >/dev/null

  local content
  content="$(cat "$config_file")"
  assert_contains "$content" "username=ivan"
  assert_contains "$content" "domain=EXAMPLE"
  assert_not_contains "$content" "password="
  assert_not_contains "$content" "is_domain="

  rm -f "$config_file"
}

test_load_config_prompts_for_password_before_mounting() {
  local config_file calls_file
  config_file="$(mktemp)"
  calls_file="$(mktemp)"
  printf '%s\n' \
    '[docs]' \
    'server=srv' \
    'share=share' \
    'username=ivan' \
    'domain=EXAMPLE' > "$config_file"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  CONFIG_FILE="$config_file"

  read() {
    local variable_name="${@: -1}"
    case "$variable_name" in
      preset_num) printf -v "$variable_name" '%s' '1' ;;
      password) printf -v "$variable_name" '%s' 'secret' ;;
      confirm) printf -v "$variable_name" '%s' 'y' ;;
      *) fail "неожиданный запрос: $variable_name" ;;
    esac
  }
  create_credentials_file() {
    assert_equals "ivan" "$1"
    assert_equals "secret" "$2"
    assert_equals "EXAMPLE" "$3"
    echo "/tmp/test-credentials"
  }
  mount_share() {
    printf '%s\n' "$1|$2|$3|$4|$5" > "$calls_file"
  }

  load_from_config >/dev/null

  assert_equals "srv|share|docs|/tmp/test-credentials|1" "$(cat "$calls_file")"
  rm -f "$config_file" "$calls_file"
}

test_load_config_rejects_missing_required_fields() {
  local config_file output
  config_file="$(mktemp)"
  printf '%s\n' \
    '[broken]' \
    'server=srv' \
    'share=share' \
    'domain=EXAMPLE' > "$config_file"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  CONFIG_FILE="$config_file"
  read() {
    local variable_name="${@: -1}"
    case "$variable_name" in
      preset_num) printf -v "$variable_name" '%s' '1' ;;
      *) fail "пароль и подтверждение не должны запрашиваться для неверного пресета" ;;
    esac
  }

  if output="$(load_from_config 2>&1)"; then
    fail "пресет без username должен отклоняться"
  fi
  assert_contains "$output" "обязательны server, share и username"
  rm -f "$config_file"
}
```

Add all three calls before the fstab tests:

```bash
test_config_omits_password_and_domain_mode
test_load_config_prompts_for_password_before_mounting
test_load_config_rejects_missing_required_fields
```

- [ ] **Step 2: Verify RED in Linux**

Run:

```bash
tests/run-linux-tests.sh
```

Expected: FAIL because the existing `save_to_config` requires the old password and `is_domain` arguments.

- [ ] **Step 3: Implement the new save format**

Replace `save_to_config()` with:

```bash
save_to_config() {
    local name="$1"
    local server="$2"
    local share="$3"
    local username="$4"
    local domain="${5:-}"

    cat >> "$CONFIG_FILE" <<EOF
[${name}]
server=${server}
share=${share}
username=${username}
domain=${domain}

EOF

    chmod 600 "$CONFIG_FILE"
    echo -e "${GREEN}Конфигурация сохранена: ${CONFIG_FILE}${NC}"
}
```

- [ ] **Step 4: Implement password prompting and strict new-format loading**

In `load_from_config()`, parse only these variables:

```bash
    local in_section=0
    local server="" share="" username="" domain=""
```

Keep only these keys:

```bash
                server) server="$value" ;;
                share) share="$value" ;;
                username) username="$value" ;;
                domain) domain="$value" ;;
```

Replace the old post-parse block with:

```bash
    if [[ -z "$server" || -z "$share" || -z "$username" ]]; then
        echo -e "${RED}Пресет имеет неверный формат: обязательны server, share и username${NC}"
        return 1
    fi

    echo -e "${GREEN}Загружен пресет: ${preset_name}${NC}"
    echo "  Сервер: //${server}/${share}"
    echo "  Пользователь: ${username}"
    echo "  Домен: ${domain:-не указан}"

    local password
    read -rsp "Пароль для ${username}: " password
    echo ""
    if [[ -z "$password" ]]; then
        echo -e "${RED}Пароль не может быть пустым${NC}"
        return 1
    fi

    read -rp "Смонтировать? (y/n): " confirm
    if [[ "$confirm" == "y" || "$confirm" == "Y" ]]; then
        local cred_file
        cred_file=$(create_credentials_file "$username" "$password" "$domain")
        mount_share "$server" "$share" "$preset_name" "$cred_file" "1"
    fi
```

- [ ] **Step 5: Verify GREEN in Linux**

Run:

```bash
tests/run-linux-tests.sh
```

Expected: all suites print `PASS`.

- [ ] **Step 6: Commit the new preset format**

```bash
git add mount-manager.sh tests/mount-manager-tests.sh
git commit -m "feat!: replace CIFS preset format"
```

### Task 5: Simplify the interactive add flow

**Files:**
- Modify: `tests/mount-manager-tests.sh`
- Modify: `mount-manager.sh:743-838`

- [ ] **Step 1: Add a failing test for an optional-domain interactive flow**

Add to `tests/mount-manager-tests.sh`:

```bash
test_interactive_add_uses_credentials_with_optional_domain() {
  local calls_file config_calls_file
  calls_file="$(mktemp)"
  config_calls_file="$(mktemp)"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  resolve_mount_owner() { echo "ivan:1000:1001"; }
  read() {
    local variable_name="${@: -1}"
    case "$variable_name" in
      server) printf -v "$variable_name" '%s' 'srv' ;;
      share) printf -v "$variable_name" '%s' 'docs' ;;
      mount_name) printf -v "$variable_name" '%s' 'docs' ;;
      username) printf -v "$variable_name" '%s' 'local-user' ;;
      password) printf -v "$variable_name" '%s' 'secret' ;;
      domain) printf -v "$variable_name" '%s' '' ;;
      add_fstab_answer) printf -v "$variable_name" '%s' 'n' ;;
      save_config_answer) printf -v "$variable_name" '%s' 'y' ;;
      *) fail "неожиданный запрос: $variable_name" ;;
    esac
  }
  create_credentials_file() {
    assert_equals "local-user" "$1"
    assert_equals "secret" "$2"
    assert_equals "" "$3"
    echo "/tmp/test-credentials"
  }
  mount_share() {
    printf '%s\n' "$1|$2|$3|$4|$5|$6|$7" > "$calls_file"
  }
  save_to_config() {
    printf '%s\n' "$1|$2|$3|$4|$5" > "$config_calls_file"
  }

  interactive_add >/dev/null

  assert_equals "srv|docs|docs|/tmp/test-credentials|0|1000|1001" "$(cat "$calls_file")"
  assert_equals "docs|srv|docs|local-user|" "$(cat "$config_calls_file")"
  rm -f "$calls_file" "$config_calls_file"
}
```

Add its invocation with the other credentials tests:

```bash
test_interactive_add_uses_credentials_with_optional_domain
```

- [ ] **Step 2: Verify RED in Linux**

Run:

```bash
tests/run-linux-tests.sh
```

Expected: FAIL with `неожиданный запрос: kerberos_answer` or `is_domain_answer`.

- [ ] **Step 3: Replace the authentication section of `interactive_add()`**

Keep the existing server/share/mount-name and owner prompts. Replace everything after the owner message with:

```bash
    read -rp "Имя пользователя: " username
    read -rsp "Пароль: " password
    echo ""
    read -rp "Домен (необязательно, Enter для локальной учётной записи): " domain

    if [[ -z "$username" || -z "$password" ]]; then
        echo -e "${RED}Имя пользователя и пароль обязательны${NC}"
        return 1
    fi

    read -rp "Добавить в /etc/fstab? (y/n): " add_fstab_answer
    local add_to_fstab="0"
    if [[ "$add_fstab_answer" == "y" || "$add_fstab_answer" == "Y" ]]; then
        add_to_fstab="1"
    fi

    read -rp "Сохранить пресет без пароля? (y/n): " save_config_answer

    local cred_file
    cred_file=$(create_credentials_file "$username" "$password" "$domain")

    mount_share "$server" "$share" "$mount_name" "$cred_file" "$add_to_fstab" "$user_uid" "$user_gid"

    if [[ "$save_config_answer" == "y" || "$save_config_answer" == "Y" ]]; then
        save_to_config "$mount_name" "$server" "$share" "$username" "$domain"
    fi
```

- [ ] **Step 4: Verify GREEN in Linux**

Run:

```bash
tests/run-linux-tests.sh
```

Expected: all suites print `PASS`.

- [ ] **Step 5: Confirm Kerberos and old config tokens are absent**

Run:

```bash
if rg -n 'Kerberos|kerberos|realm|wbinfo|klist|kinit|cifs\.upcall|is_domain' mount-manager.sh; then
  echo "FAIL: найден старый Kerberos или config-код" >&2
  exit 1
fi
```

Expected: no matches and exit status 0. The `password=` line remains valid only inside the credentials-file heredoc, so check its count separately:

```bash
[[ "$(rg -c '^password=' mount-manager.sh)" -eq 1 ]]
```

Expected: exactly one match in `create_credentials_file()`.

- [ ] **Step 6: Commit the simplified prompts**

```bash
git add mount-manager.sh tests/mount-manager-tests.sh
git commit -m "refactor: simplify CIFS credential prompts"
```

### Task 6: Update documentation and complete verification

**Files:**
- Modify: `README.md:53-126,215-230`

- [ ] **Step 1: Replace Kerberos and secret-storage documentation**

Update the script table entry to:

```markdown
| `mount-manager.sh` | Интерактивное управление CIFS/SMB-шарами через credentials-файлы, необязательный домен, пресеты без паролей и `/etc/fstab`. |
```

Replace the CIFS requirement with:

```markdown
- Для CIFS/SMB: `cifs-utils`, опционально `smbclient` для диагностики.
```

Replace the Kerberos section with:

```markdown
Аутентификация:

1. Скрипт запрашивает логин и пароль для SMB-сервера.
2. Домен вводится необязательно; пустое значение используется для локальной учётной записи SMB-сервера.
3. Пароль хранится только в `/root/.smbuser_*` с правами `600`, необходимом для текущего монтирования и `/etc/fstab`.
4. Пресеты в `/etc/mount-manager.conf` содержат только сервер, шару, логин и необязательный домен. При загрузке пароль запрашивается заново.
5. Старый формат пресетов с `password` и `is_domain` не поддерживается; пересоздайте такие пресеты через меню.
```

Use only these CIFS install commands:

```bash
sudo dnf install cifs-utils
sudo dnf install samba-client
```

- [ ] **Step 2: Document macOS Linux testing**

Replace `## Проверка Синтаксиса` with:

````markdown
## Проверка в Linux на macOS

Установите Colima и Docker CLI один раз:

```bash
brew install colima docker
colima start
```

Запустите все синтаксические и unit-тесты в Rocky Linux 8:

```bash
tests/run-linux-tests.sh
```

Контейнер работает без `--privileged` и подключает репозиторий только для чтения. Реальные операции монтирования, `systemd` и `udev` в этом прогоне не выполняются.
````

Replace the security statements about saved config passwords and Kerberos with:

```markdown
- `mount-manager.sh` не сохраняет пароль в `/etc/mount-manager.conf`; пароль остаётся только в CIFS credentials-файле с правами `600`.
- Не добавляйте credentials-файлы, пароли, токены и приватные ключи в репозиторий.
```

- [ ] **Step 3: Verify documentation contains no obsolete claims**

Run:

```bash
if rg -n 'Kerberos|kerberos|krb5|realmd|winbind|is_domain' README.md; then
  echo "FAIL: README содержит устаревшее описание" >&2
  exit 1
fi
```

Expected: no matches.

- [ ] **Step 4: Run all Linux checks from macOS**

Run:

```bash
tests/run-linux-tests.sh
```

Expected:

```text
PASS: mount-manager
PASS: usb-guard
PASS: sleep-guard-redos8
```

- [ ] **Step 5: Refresh and query Graphify**

Run:

```bash
graphify update .
graphify query "Как теперь устроены CIFS-аутентификация, пресеты и Linux-тестирование?" --budget 3000
```

Expected: the graph contains the credentials-only `mount_share`, new preset flow, and `tests/run-linux-tests.sh`; it contains no Kerberos helper nodes.

- [ ] **Step 6: Inspect the complete diff**

Run:

```bash
git diff origin/main...HEAD --check
git diff origin/main...HEAD --stat
git status --short --branch
```

Expected: no whitespace errors, only scoped files are changed, and `graphify-out/` is not staged.

- [ ] **Step 7: Commit documentation**

```bash
git add README.md
git commit -m "docs: describe credentials-only CIFS workflow"
```

### Task 7: Publish the branch and open a pull request

**Files:**
- No additional repository files change in this task.

- [ ] **Step 1: Push the feature branch**

Run:

```bash
git push -u origin codex/simplify-mount-manager
```

Expected: GitHub creates or updates `codex/simplify-mount-manager` without force-pushing.

- [ ] **Step 2: Open a ready pull request**

Run:

```bash
gh pr create \
  --base main \
  --head codex/simplify-mount-manager \
  --title "Упростить CIFS-аутентификацию и добавить Linux-тесты на macOS" \
  --body "$(printf '%s\n' \
    '## Что изменено' \
    '- удалён Kerberos и автоматическое получение домена' \
    '- домен стал необязательным ручным полем' \
    '- новый формат пресетов не хранит пароль' \
    '- добавлен Rocky Linux test runner через Colima/Docker' \
    '' \
    '## Как проверено' \
    '- tests/run-linux-tests.sh' \
    '- graphify update .')"
```

Expected: `gh` prints the URL of a ready pull request targeting `main`.
