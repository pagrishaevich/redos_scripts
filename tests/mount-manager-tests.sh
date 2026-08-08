#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="${ROOT_DIR}/mount-manager.sh"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_equals() {
  local expected="$1"
  local actual="$2"

  [[ "$actual" == "$expected" ]] || fail "ожидалось: ${expected}; получено: ${actual}"
}

assert_contains() {
  local haystack="$1"
  local needle="$2"

  [[ "$haystack" == *"$needle"* ]] || fail "ожидался текст: $needle"
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"

  [[ "$haystack" != *"$needle"* ]] || fail "не ожидался текст: $needle"
}

test_credentials_mount_options_use_login_user_owner() {
  local output

  output="$(MOUNT_MANAGER_TESTING=1 source "$SCRIPT"; build_credentials_mount_options "/root/.smbuser_test" 1000 1001)"

  assert_contains "$output" "credentials=/root/.smbuser_test"
  assert_contains "$output" "uid=1000"
  assert_contains "$output" "gid=1001"
  assert_contains "$output" "forceuid"
  assert_contains "$output" "forcegid"
  assert_contains "$output" "noperm"
  assert_contains "$output" "file_mode=0770"
  assert_contains "$output" "dir_mode=0770"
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
  assert_not_contains "$source_text" "Kerberos"
  assert_not_contains "$source_text" "realm"
  assert_not_contains "$source_text" "wbinfo"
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

test_interactive_add_uses_credentials_with_optional_domain() {
  local calls_file config_calls_file
  calls_file="$(mktemp)"
  config_calls_file="$(mktemp)"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  resolve_mount_owner() { echo "ivan:1000:1001"; }
  read() {
    if [[ "${1:-}" == "-r" ]]; then
      builtin read "$@"
      return
    fi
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
    printf '%s\n' "$1|$2|$3|$4|$5|$#" > "$config_calls_file"
  }

  interactive_add >/dev/null

  assert_equals "srv|docs|docs|/tmp/test-credentials|0|1000|1001" "$(cat "$calls_file")"
  assert_equals "docs|srv|docs|local-user||5" "$(cat "$config_calls_file")"
  rm -f "$calls_file" "$config_calls_file"
}

test_config_omits_password_and_domain_mode() {
  local config_file
  config_file="$(mktemp)"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  CONFIG_FILE="$config_file"
  set +u
  save_to_config "docs" "srv" "share" "ivan" "EXAMPLE" >/dev/null
  set -u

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
    if [[ "${1:-}" == "-r" ]]; then
      builtin read "$@"
      return
    fi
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
    if [[ "${1:-}" == "-r" ]]; then
      builtin read "$@"
      return
    fi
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

test_mount_owner_prompts_when_running_as_root() {
  local output

  output="$(MOUNT_MANAGER_TESTING=1 source "$SCRIPT";
    get_login_user() { echo root; }
    id() {
      if [[ "$1" == "-u" && "$2" == "ivan" ]]; then echo 1000; return 0; fi
      if [[ "$1" == "-g" && "$2" == "ivan" ]]; then echo 1001; return 0; fi
      if [[ "$1" == "-u" && "$2" == "root" ]]; then echo 0; return 0; fi
      if [[ "$1" == "-g" && "$2" == "root" ]]; then echo 0; return 0; fi
      return 1
    }
    read() {
      local var_name="${@: -1}"
      printf -v "$var_name" '%s' 'ivan'
    }
    resolve_mount_owner)"

  assert_contains "$output" "ivan:1000:1001"
}

test_fstab_entry_is_updated_when_share_already_exists() {
  local tmp_fstab
  tmp_fstab="$(mktemp)"

  printf '%s\n' '//srv/share /mnt/share/ cifs credentials=/old,iocharset=utf8 0 0' > "$tmp_fstab"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  FSTAB="$tmp_fstab"
  MOUNT_BASE="/mnt"
  backup_fstab() { :; }
  systemctl() { fail "unit-тест не должен вызывать настоящий systemctl"; }
  reload_systemd_daemon() { :; }

  add_to_fstab_entry "srv" "share" "share" "/root/.smbuser_test" "1000" "1001" >/dev/null

  local content
  content="$(cat "$tmp_fstab")"

  assert_contains "$content" "uid=1000"
  assert_contains "$content" "gid=1001"
  [[ "$(grep -c '^//srv/share /mnt/share/ cifs' "$tmp_fstab")" -eq 1 ]] || fail "запись fstab должна быть одна"

  rm -f "$tmp_fstab"
}

test_busy_mount_point_is_unmounted_before_mounting() {
  local calls=""

  mountpoint() {
    [[ "$1" == "-q" && "$2" == "/mnt/scan" ]]
  }
  findmnt() {
    echo "//old/server"
  }
  read() {
    local var_name="${@: -1}"
    printf -v "$var_name" '%s' 'y'
  }
  umount() {
    calls="${calls} umount:$1"
  }

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  ensure_mount_point_available "/mnt/scan" >/dev/null

  assert_contains "$calls" "umount:/mnt/scan"
}

test_fstab_update_reloads_systemd_daemon() {
  local tmp_fstab
  tmp_fstab="$(mktemp)"
  local calls=""

  printf '%s\n' '//srv/share /mnt/share/ cifs credentials=/old,iocharset=utf8 0 0' > "$tmp_fstab"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  FSTAB="$tmp_fstab"
  MOUNT_BASE="/mnt"
  backup_fstab() { :; }
  command() {
    [[ "$1" == "-v" && "$2" == "systemctl" ]]
  }
  systemctl() {
    calls="${calls} systemctl:$*"
  }

  add_to_fstab_entry "srv" "share" "share" "/root/.smbuser_test" "1000" "1001" >/dev/null

  assert_contains "$calls" "systemctl:daemon-reload"

  rm -f "$tmp_fstab"
}

test_fstab_entry_uses_network_automount_options() {
  local tmp_fstab
  tmp_fstab="$(mktemp)"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  FSTAB="$tmp_fstab"
  MOUNT_BASE="/mnt"
  backup_fstab() { :; }
  reload_systemd_daemon() { :; }

  add_to_fstab_entry "srv" "share" "share" "/root/.smbuser_test" "1000" "1001" >/dev/null

  local content
  content="$(cat "$tmp_fstab")"

  assert_contains "$content" "_netdev"
  assert_contains "$content" "nofail"
  assert_contains "$content" "x-systemd.automount"
  assert_contains "$content" "x-systemd.requires=network-online.target"
  assert_contains "$content" "x-systemd.after=network-online.target"

  rm -f "$tmp_fstab"
}

test_fstab_entry_does_not_duplicate_nofail() {
  local tmp_fstab
  tmp_fstab="$(mktemp)"

  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"
  FSTAB="$tmp_fstab"
  MOUNT_BASE="/mnt"
  backup_fstab() { :; }
  reload_systemd_daemon() { :; }

  add_to_fstab_entry "srv" "share" "share" "/root/.smbuser_test" "1000" "1001" >/dev/null

  local content
  content="$(cat "$tmp_fstab")"
  local options
  options="$(awk '{print $4}' "$tmp_fstab")"

  assert_contains "$content" "noperm"
  [[ "$(grep -o 'nofail' <<< "$options" | wc -l)" -eq 1 ]] || fail "nofail не должен дублироваться"

  rm -f "$tmp_fstab"
}

test_fstab_cifs_detection_allows_leading_spaces() {
  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"

  is_cifs_fstab_entry "   //10.82.101.211/scan /mnt/scan/ cifs credentials=/root/.smbuser 0 0" || \
    fail "fstab CIFS-запись с ведущими пробелами должна распознаваться"
}

test_fstab_cifs_detection_ignores_comments() {
  MOUNT_MANAGER_TESTING=1 source "$SCRIPT"

  if is_cifs_fstab_entry "# //10.82.101.211/scan /mnt/scan/ cifs credentials=/root/.smbuser 0 0"; then
    fail "закомментированная CIFS-запись не должна распознаваться как активная"
  fi
}

test_credentials_mount_options_use_login_user_owner
test_kerberos_support_is_removed
test_credentials_file_requires_username
test_credentials_file_requires_password
test_credentials_file_supports_optional_domain
test_interactive_add_uses_credentials_with_optional_domain
test_config_omits_password_and_domain_mode
test_load_config_prompts_for_password_before_mounting
test_load_config_rejects_missing_required_fields
test_mount_owner_prompts_when_running_as_root
test_fstab_entry_is_updated_when_share_already_exists
test_busy_mount_point_is_unmounted_before_mounting
test_fstab_update_reloads_systemd_daemon
test_fstab_entry_uses_network_automount_options
test_fstab_entry_does_not_duplicate_nofail
test_fstab_cifs_detection_allows_leading_spaces
test_fstab_cifs_detection_ignores_comments

echo "PASS: mount-manager"
