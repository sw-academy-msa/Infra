#!/usr/bin/env bash
# Regression tests without AWS access or a Docker daemon.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf "$fixture"' EXIT
mkdir -p "$fixture/bin" "$fixture/host/repo/.git" "$fixture/host/repo/prometheus/targets"
cp "$root/hosts/monitoring/start.sh" "$fixture/host/start.sh"
printf '[]' > "$fixture/host/repo/prometheus/targets/health.json"
for cmd in chown chmod mkdir; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$fixture/bin/$cmd"
done
# mkdir must create relative paths but never touch the real /data directory.
cat > "$fixture/bin/mkdir" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *'/data/'* ]] || /bin/mkdir "$@"
MOCK
cat > "$fixture/bin/git" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" != *rev-parse* ]] || echo fixture
exit 0
MOCK
cat > "$fixture/bin/aws" <<'MOCK'
#!/usr/bin/env bash
printf 'aws %s\n' "$*" >> "$CALLS"
if [[ "$*" == *SLACK_WEBHOOK_URL* ]]; then
  case "$CASE" in
    present) printf '%s' "$TEST_WEBHOOK" ;;
    missing) echo 'An error occurred (ParameterNotFound) when calling the GetParameter operation: missing' >&2; exit 254 ;;
    denied) echo "An error occurred (AccessDeniedException): $TEST_WEBHOOK" >&2; exit 254 ;;
    invalid) printf '%s?invalid' "$TEST_WEBHOOK" ;;
  esac
else
  printf 'abcdefghijklmnopqrstuvwxyz0123456789'
fi
MOCK
cat > "$fixture/bin/docker" <<'MOCK'
#!/usr/bin/env bash
printf 'docker config=%s %s\n' "${ALERTMANAGER_CONFIG_NAME:-}" "$*" >> "$CALLS"
MOCK
chmod +x "$fixture/bin/"*
export PATH="$fixture/bin:$PATH" AWS_REGION=test
export TEST_WEBHOOK=https://hooks.slack.com/services/TEST/FAKE/NotARealWebhook
export CALLS="$fixture/calls"
for CASE in present missing denied invalid; do
  export CASE
  : > "$CALLS"
  secret="$fixture/host/repo/secrets/alertmanager/slack-webhook-url"
  /bin/mkdir -p "$(dirname "$secret")"
  printf stale > "$secret"
  status=0
  bash "$fixture/host/start.sh" > "$fixture/output" 2>&1 || status=$?
  ! grep -Fq "$TEST_WEBHOOK" "$fixture/output" "$CALLS"
  case "$CASE" in
    present|missing)
      [[ $status == 0 ]]
      config=alertmanager.yml
      if [[ "$CASE" == present ]]; then
        config=alertmanager.slack.yml
        [[ $(cat "$secret") == "$TEST_WEBHOOK" ]]
      else
        [[ ! -e "$secret" ]]
      fi
      grep -q "check-config /work/$config" "$CALLS"
      for action in 'config --quiet' 'up -d --wait --remove-orphans' 'kill -s SIGHUP prometheus alertmanager'; do
        grep -q "docker config=$config .* $action" "$CALLS"
      done
      [[ $(grep -n check-config "$CALLS" | cut -d: -f1) -lt $(grep -n 'config --quiet' "$CALLS" | cut -d: -f1) ]]
      ! grep -Eq 'restart|force-recreate' "$CALLS"
      ;;
    denied|invalid)
      [[ $status != 0 && $(cat "$secret") == stale ]]
      ! grep -q '^docker ' "$CALLS"
      ;;
  esac
  echo "PASS: $CASE (webhook withheld)"
done
