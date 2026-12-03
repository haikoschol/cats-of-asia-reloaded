#!/bin/bash
# Called by the serialized deployment job, after publishing its exact release.
set -euo pipefail

if [[ $# -ne 0 || ! ${GITHUB_SHA:-} =~ ^[0-9a-f]{40}$ ||
      ! ${GITHUB_REPOSITORY:-} =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ||
      ! ${VERSION:-} =~ ^coa-[0-9a-f]{7}$ || $VERSION != "coa-${GITHUB_SHA:0:7}" ]]; then
  echo 'Invalid deployment commit, repository or release version.' >&2
  exit 1
fi

# Concurrency does not guarantee commit order. Never deploy a queued old run
# over a newer release; an API failure must also stop before SSH.
main_sha=$(gh api "repos/$GITHUB_REPOSITORY/branches/main" \
  -H 'Cache-Control: no-cache' --jq '.commit.sha')
if [[ ! $main_sha =~ ^[0-9a-f]{40}$ ]]; then
  echo 'Could not determine the current main commit.' >&2
  exit 1
fi
if [[ $main_sha != "$GITHUB_SHA" ]]; then
  echo 'Skipping deployment: this release is no longer the current main commit.'
  exit 0
fi

for setting in DEPLOY_HOST DEPLOY_USER DEPLOY_SSH_KEY DEPLOY_KNOWN_HOSTS; do
  if [[ -z ${!setting:-} ]]; then
    printf 'Missing deployment setting: %s\n' "$setting" >&2
    exit 1
  fi
done
if [[ ! $DEPLOY_HOST =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ||
      ! $DEPLOY_USER =~ ^[a-z][a-z0-9_-]{0,30}$ ]]; then
  echo 'Invalid deployment host or username.' >&2
  exit 1
fi

umask 077
ssh_dir=$(mktemp -d)
trap 'rm -rf -- "$ssh_dir"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
printf '%s\n' "$DEPLOY_SSH_KEY" > "$ssh_dir/key"
printf '%s\n' "$DEPLOY_KNOWN_HOSTS" > "$ssh_dir/known_hosts"
# Do not pass the private key or GitHub token into the SSH process environment.
unset DEPLOY_SSH_KEY DEPLOY_KNOWN_HOSTS GH_TOKEN GITHUB_TOKEN

# The server's forced command accepts only the version, never a shell command.
# No retries: after a connection loss the systemd worker may still be running.
ssh -F /dev/null -T -i "$ssh_dir/key" \
  -o BatchMode=yes -o IdentitiesOnly=yes -o IdentityAgent=none \
  -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no \
  -o StrictHostKeyChecking=yes \
  -o "UserKnownHostsFile=$ssh_dir/known_hosts" -o GlobalKnownHostsFile=/dev/null \
  -o ClearAllForwardings=yes -o ConnectionAttempts=1 -o ConnectTimeout=15 \
  -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
  -l "$DEPLOY_USER" -- "$DEPLOY_HOST" "$VERSION"
