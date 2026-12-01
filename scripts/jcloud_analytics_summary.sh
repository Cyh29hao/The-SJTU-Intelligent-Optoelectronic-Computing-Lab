#!/usr/bin/env bash
set -euo pipefail

fail() { printf '%s\n' "$*" >&2; exit 1; }

service=lab-web.service
root=$(cd -- "$(dirname -- "$0")/.." && pwd)
override_dir=/etc/systemd/system/lab-web.service.d
override="$override_dir/60-analytics-summary.conf"
expected=$'# Managed by scripts/jcloud_analytics_summary.sh\n[Service]\nEnvironment=SUPABASE_ANALYTICS_SUMMARY_ENABLED=1\n'
site_host=opticompt-lab.sjtu.edu.cn
mode=--enable
if (( $# > 0 )); then mode=$1; fi
[[ $# -le 1 && ( $mode == --enable || $mode == --disable || $mode == --check ) ]] ||
  fail 'Usage: sudo bash scripts/jcloud_analytics_summary.sh [--enable|--disable|--check]'
if [[ $mode != --check ]]; then
  [[ $EUID == 0 ]] || fail 'Run as root or with sudo.'
  [[ $(systemctl show -p FragmentPath --value "$service") == /etc/systemd/system/lab-web.service ]] ||
    fail 'The existing lab-web systemd unit was not found at its expected location.'
fi
cd "$root"

if [[ $mode != --disable ]]; then
  [[ -x .venv/bin/python && -f .env ]] || fail 'The site .env or Python virtual environment is missing.'
  .venv/bin/python -m scripts.jcloud_analytics_probe
  if [[ $mode == --check ]]; then exit 0; fi
fi

[[ ! -L $override_dir && ! -L $override ]] || fail 'Check the symbolic link at the analytics override path.'
install -d -m 0755 "$override_dir"
exec 9>"$override_dir/.analytics-summary.lock"
flock -n 9 || fail 'Another analytics configuration change is running.'
was_enabled=0
if [[ -e $override ]]; then
  [[ -f $override ]] && cmp -s "$override" <(printf '%s' "$expected") ||
    fail 'The existing analytics override has different contents. Inspect it before proceeding.'
  was_enabled=1
fi
desired=0
[[ $mode != --enable ]] || desired=1

write_override() {
  if [[ $1 == 1 ]]; then
    local candidate
    candidate=$(mktemp "$override_dir/.analytics-summary.XXXXXXXX")
    if ! printf '%s' "$expected" >"$candidate" || ! chmod 0644 "$candidate" || ! mv -f -- "$candidate" "$override"; then
      rm -f -- "$candidate"
      return 1
    fi
  else
    rm -f -- "$override"
  fi
}

restart_and_check() {
  local expected_mode=$1 code pid actual_mode
  systemctl daemon-reload && systemctl restart "$service" || return 1
  for _ in {1..8}; do
    if systemctl is-active --quiet "$service"; then
      pid=$(systemctl show -p MainPID --value "$service")
      if [[ $pid =~ ^[1-9][0-9]*$ && -r /proc/$pid/environ ]]; then
        actual_mode=0
        grep -zFxq 'SUPABASE_ANALYTICS_SUMMARY_ENABLED=1' "/proc/$pid/environ" && actual_mode=1
        if [[ $actual_mode == "$expected_mode" ]]; then
          code=$(curl --silent --head --noproxy '*' --max-time 2 --resolve "$site_host:80:127.0.0.1" \
            --output /dev/null --write-out '%{http_code}' "http://$site_host/editor/login") || code=''
          [[ $code != 200 ]] || return 0
        fi
      fi
    fi
    sleep 1
  done
  return 1
}

if [[ $desired != "$was_enabled" ]]; then
  write_override "$desired"
fi
if ! restart_and_check "$desired"; then
  printf '%s\n' 'Verification failed. Restoring the previous analytics override and restarting.' >&2
  write_override "$was_enabled" && restart_and_check "$was_enabled" ||
    fail 'The previous override could not be verified. Check journalctl -u lab-web.service.'
  exit 1
fi
printf 'Analytics summary enabled: %s. Local login verified.\n' "$desired"
