# Automatic release deployment

After tests and publication, `.github/workflows/release.yml` can send the exact
`coa-<7-character-sha>` to the application's restricted SSH deployment account.
Only successful pushes to `main` qualify. PRs cannot deploy. Deployment jobs run
one at a time without cancelling an active deployment; queued runs whose commit
is no longer the current `main` are skipped. A failed current build therefore
does not deploy an older queued commit.

## Enable after preparing the server

First install and verify the restricted SSH entry point described in
[Infra's deployment guide](https://github.com/haikoschol/cats-of-asia-infra/blob/main/reloaded/DEPLOYMENT.md).
That guide becomes available on `main` when the corresponding Infra change is
merged. Supply your chosen dedicated username and deployment public key there.
Verify actual SSH access and the systemd worker before enabling automation.

In this GitHub repository's **Settings → Secrets and variables → Actions**, add:

| Repository secret | Value |
| --- | --- |
| `DEPLOY_HOST` | Server IPv4 address or DNS name; SSH port 22 |
| `DEPLOY_USER` | Dedicated deployment account, as configured on the server |
| `DEPLOY_SSH_KEY` | Its complete private SSH key, usable without a passphrase |
| `DEPLOY_KNOWN_HOSTS` | Verified OpenSSH known_hosts entry matching `DEPLOY_HOST` |

Obtain and verify the host key independently through a trusted server console
or an already verified administrator connection. Do not trust an unverified
`ssh-keyscan` result. Never commit private keys or put them in logs.

Finally set the repository **variable** `DEPLOY_ENABLED` to `true`. If absent or
different, releases still publish and deployment is skipped. Removing the
variable disables future jobs; it does not stop a deployment already running.
Once enabled, the next successful push to `main` deploys its release. Rerunning
the complete workflow can deploy the existing release only while its commit is
still the current `main`.

The runner pins the supplied host key, stores SSH material in temporary private
files and removes those files on exit. It makes one SSH attempt. Nonzero server
exit status fails the job, including a failed upgrade with successful rollback.
After a connection loss or cancellation the server worker may still finish;
inspect the server journal before taking recovery action (see the Infra guide).
No database rollback is performed.
