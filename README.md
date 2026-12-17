# VirtHelm

VirtHelm is an Android app for managing your Proxmox VE servers. Browse nodes,
QEMU virtual machines, LXC containers, and storage, then review tasks and
perform supported guest operations from your phone. The app connects directly
to your servers over HTTPS. It does not require a separate cloud account or
backend.

## Download for Android

[Download VirtHelm APKs from GitHub Releases](https://github.com/s4daharu/VirtHelm/releases).
Open a release’s **Assets** and choose `arm64-v8a` for most modern ARM phones or
`armeabi-v7a` for 32-bit ARM phones. Android 8.0 or later is required. Compare the
download against the release’s `SHA256SUMS.txt` before installing.

These are signed **prerelease** builds, not production-certified releases.

## Connect to Proxmox VE

1. Connect your phone to a trusted private network or VPN that can reach your
   server. Use the server’s HTTPS address, for example
   `https://pve.example.com:8006`. Avoid exposing port 8006 directly to the internet.
2. Create a dedicated Proxmox VE API token with only the permissions you need.
   Start with read-only access and grant specific action privileges only if
   required. In VirtHelm, add a connection and enter the token ID
   (`user@realm!tokenid`) and secret in their separate fields.
3. Select **Test connection**, then **Save connection**. Keep certificate
   verification enabled. Fix certificate or hostname errors at the server
   rather than bypassing verification. The app stores token secrets in Android
   secure storage.

See [API token and TLS guidance](docs/07-security-auth.md) or
[private network and VPN setup](docs/326-implementation-vpn-guidance.md).

## What you can do

- **Monitor your cluster:** Search inventory, favorite guests and nodes, save
  guest views, and inspect capacity and performance history.
- **Review tasks and incidents:** Filter recent tasks, inspect logs on demand,
  and opt into Android notifications and scheduled health checks.
- **Manage individual guests:** Review and confirm supported power, migration,
  provisioning, backup, and snapshot operations. Available actions depend on
  the guest, the inventory, and your token’s permissions.
- **Review recovery options:** Browse available backup archives and run
  read-only restore preflight checks. The separate, read-only
  [Proxmox Backup Server (PBS) preview](docs/180-implementation-pbs-browser-preview.md)
  uses a session-only connection to browse visible datastores and see reported
  verification, prune, and garbage collection status.

## Preview limits

Live guest consoles, terminals, host shell access, ticket/MFA sign-in, bulk
execution, and restore execution are not available. The optional
[offline console and terminal demos](docs/349-validation-qemu-console-demo.md)
use synthetic data and never connect to a guest. Proxmox VE 9.2 is the primary
target, with 8.4 as a regression target. See the
[release acceptance checklist](docs/278-release-acceptance-handoff.md) for the
remaining live, physical Android, and security checks.

## Build from source

Install Flutter **3.44.4**, JDK **17**, Python **3**, and the Android SDK. OpenSSL is required
for the TLS tests. From the repository root:

```bash
bash scripts/bootstrap_android.sh
cd app
flutter analyze --fatal-infos
flutter test --coverage
flutter build apk --debug
```

See the [developer setup handbook](docs/18-setup-handbook.md) for toolchain and
test details, [contribution guidelines](CONTRIBUTING.md) for pull requests,
and the [security policy](SECURITY.md) for private vulnerability reporting.

## Documentation

- [Project status and verification](PROJECT_STATUS.json)
- [Browse documentation](docs/) and [API endpoint reference](docs/api-endpoint-index.csv)
- [Planned feature catalog](docs/premium-feature-catalog.csv)

VirtHelm is independent and is not affiliated with or endorsed by Proxmox.
The source is public, but no open-source license has been selected.
