#!/bin/bash
# Exercise the real client with stand-ins for gh and ssh; no keys or accounts.
set -euo pipefail
script=$(cd -- "$(dirname -- "$0")" && pwd)/deploy-release.sh
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
mkdir "$test_dir/bin" "$test_dir/tmp"
export TEST_DIR="$test_dir" TMPDIR="$test_dir/tmp"
export PATH="$test_dir/bin:$PATH"
export GITHUB_SHA=1111111111111111111111111111111111111111
export GITHUB_REPOSITORY=example/site VERSION=coa-1111111
export DEPLOY_HOST=deploy.example.invalid DEPLOY_USER
DEPLOY_USER=$(id -un)
# These are deliberately invalid markers, not generated test credentials.
export DEPLOY_SSH_KEY=NOT_A_PRIVATE_KEY DEPLOY_KNOWN_HOSTS=NOT_A_HOST_KEY
export GH_TOKEN=NOT_A_TOKEN

cat > "$test_dir/bin/gh" <<'MOCK'
#!/bin/bash
set -euo pipefail
[[ "$*" == "api repos/example/site/branches/main -H Cache-Control: no-cache --jq .commit.sha" ]]
case ${GH_MODE:-current} in
  current) echo "$GITHUB_SHA" ;;
  stale) echo 2222222222222222222222222222222222222222 ;;
  malformed) echo unknown ;;
  failed) exit 7 ;;
esac
MOCK
cat > "$test_dir/bin/ssh" <<'MOCK'
#!/bin/bash
set -euo pipefail
touch "$TEST_DIR/ssh-called"
[[ ! -v DEPLOY_SSH_KEY && ! -v DEPLOY_KNOWN_HOSTS && ! -v GH_TOKEN && ! -v GITHUB_TOKEN ]]
# The key is argument five (-F, config, -T, -i, key).
key=$5
expected=(-F /dev/null -T -i "$key"
  -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none
  -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no
  -o StrictHostKeyChecking=yes
  -o "UserKnownHostsFile=${key%/key}/known_hosts" -o GlobalKnownHostsFile=/dev/null
  -o ClearAllForwardings=yes -o ConnectionAttempts=1 -o ConnectTimeout=15
  -o ServerAliveInterval=15 -o ServerAliveCountMax=3
  -l "$DEPLOY_USER" -- "$DEPLOY_HOST" "$VERSION")
[[ $# == ${#expected[@]} ]]
for arg in "${expected[@]}"; do
  [[ $1 == "$arg" ]]
  shift
done
[[ $(cat "$key") == NOT_A_PRIVATE_KEY ]]
[[ $(cat "${key%/key}/known_hosts") == NOT_A_HOST_KEY ]]
[[ $(stat -c %a "$key") == 600 && $(stat -c %a "${key%/key}") == 700 ]]
exit "${SSH_STATUS:-0}"
MOCK
chmod +x "$test_dir/bin/gh" "$test_dir/bin/ssh"

check() {
  local expected_status=$1 expected_ssh=$2 status=0
  shift 2
  rm -f "$test_dir/ssh-called"
  env "$@" bash "$script" > "$test_dir/output" 2>&1 || status=$?
  if [[ $status != "$expected_status" ]]; then
    printf 'Expected status %s, got %s.\n' "$expected_status" "$status" >&2
    cat "$test_dir/output" >&2
    exit 1
  fi
  if [[ $expected_ssh == yes ]]; then
    [[ -f $test_dir/ssh-called ]]
  else
    [[ ! -e $test_dir/ssh-called ]]
  fi
  # Private files must be removed after success and failure alike.
  [[ -z $(find "$test_dir/tmp" -mindepth 1 -print -quit) ]]
}

check 0 yes
check 17 yes SSH_STATUS=17
check 255 yes SSH_STATUS=255
check 0 no GH_MODE=stale
check 7 no GH_MODE=failed
check 1 no GH_MODE=malformed
check 1 no VERSION=coa-2222222
check 1 no 'VERSION=coa-1111111; id'
check 1 no GITHUB_SHA=invalid
check 1 no GITHUB_REPOSITORY=bad/repo/extra
check 1 no DEPLOY_HOST=-oProxyCommand=bad
check 1 no 'DEPLOY_HOST=host; id'
check 1 no DEPLOY_USER=root/extra
check 1 no DEPLOY_HOST=
check 1 no DEPLOY_USER=
check 1 no DEPLOY_SSH_KEY=
check 1 no DEPLOY_KNOWN_HOSTS=
echo 'Deployment client checks passed.'
