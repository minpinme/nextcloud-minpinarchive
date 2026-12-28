<!--
SPDX-FileCopyrightText: 2026 MinPin
SPDX-License-Identifier: AGPL-3.0-or-later
-->
# MinPin Archive for Nextcloud

`minpinarchive` turns [Nextcloud Mail](https://github.com/nextcloud/mail) into a read-only window on a mail archive that
somebody else runs. People can read, search, download, star, and tag their old mail. They cannot send, add, move, or delete it.

**While this app is enabled, nobody on that server can use Mail for anything else, administrators included.** It is meant
for a Nextcloud server whose only use of Mail is the archive.

## What It Does

1. **Keeps the mailbox password away from Mail.** Mail's own table holds the placeholder `managed-by-minpinarchive`. The
   real password is in this app's table, encrypted with the server's secret. Each time Mail opens an IMAP connection, the
   app puts the password on the account object in memory, and only if the host, port, encryption, user, SMTP, and Sieve
   settings still equal the pinned values, only if no setting makes Mail delete, write, or send by itself, and only while
   Mail checks the server's certificate. Otherwise it refuses the connection.
2. **Blocks every Mail route that is not on a list.** The list is in `lib/Middleware/MailLockMiddleware.php`. A route that a
   later Mail version adds is refused until someone reviews it and adds it.
3. **Hides the matching parts of the interface**, so that people do not see buttons that cannot work.
4. **Offers a small HTTP API** with which a private service, the *broker*, creates and erases the accounts.

## Threat Model and Limits

It is built to stop a signed-in customer from:

- learning the IMAP password, for example by pointing their Mail account at a server they control. Stock Mail sends the
  stored password there; the tests demonstrate it;
- changing the archive or sending mail through Mail's API, whether or not the interface shows a button.

It does **not** protect against:

- **a server administrator, or anyone who can read both the database and `config.php`.** They can decrypt the password;
- **being disabled.** Without the app, Mail works in full again. It holds only the placeholder, so it cannot open the
  archive or leak the password, but customers could then add or delete Mail accounts. Nextcloud disables apps that do not
  support a new major version, so upgrade this app first;
- **mail servers that allow writes.** Let the IMAP server enforce the archive too. With Dovecot, the ACL `lrws` (look up,
  read, write flags, mark seen) is enough;
- **Mail accounts that already exist** or that an administrator creates with `occ`. The app does not manage those. Their
  passwords stay in Mail's table, although the routes are locked for them too.

Notes for operators:

- Leave Mail's `app.mail.verify-tls-peer` at its default, `true`. While it is `false`, no archive account gets its password,
  so none of them connects. `PUT` answers `503`, and `serverProblems` names the setting. If the IMAP server uses a private certificate authority,
  add it to the operating system's certificate store. Mail does not use certificates imported into Nextcloud.
- **Two more server settings must be off**, and both are on by default. Until they are, `PUT` answers `503`, and the status of
  every account names them in `serverProblems`. Accounts that already exist keep working.

  ```sh
  occ config:app:set core mail_providers_enabled --type=boolean --value=false
  occ config:app:set mail allow_new_mail_accounts --type=boolean --value=false
  ```

  With the first one on, Nextcloud hands calendar invitations to the customer's Mail account. Nothing is sent, but the event
  says that it was. With it off, invitations use the server's own mail settings, and a failure is shown in the
  event. The setting covers only calendar invitations. Another app that calls Mail's interface directly still cannot send
  through an archive account, but leaves a message in the hidden outbox.

  The second one also stops the import of Nextcloud's `user_migration` app from adding a Mail account, which happens without
  a Mail route. The import still adds labels, trusted senders, internal addresses, text blocks, S/MIME certificates with
  their private keys, and Mail preferences. Erasing removes all of them except the preferences; see below.
- If the mail server gives a special folder, such as Trash, a different role or name later, Mail keeps the old choice. The
  account is then not `intact`, and does not connect until the broker calls `PUT`.
- `DELETE` also removes what Mail has stored about the account and, if the user has no other Mail account, about the person;
  see [What Erasing Removes](#what-erasing-removes). If a call fails, repeat it; it continues where it stopped. A
  synchronization that is running at that moment may still store some messages. Mail's daily background job removes those,
  so background jobs must run.
- When Nextcloud deletes a user, this app erases everything at once, whether or not the user had an archive account.
- **Nothing is erased because a user cannot be found.** While the app that provides sign-in, such as OpenID Connect or LDAP,
  is off or failing, all its users look deleted. If a user with an archive account was deleted while `minpinarchive` was off,
  their data stays until the broker calls `DELETE`, which works without the user. `GET /unknown-users` lists the accounts to look at. **Never delete
  everything on that list.** Delete only users that the broker's own records say are gone, and if many users are on the
  list, repair the sign-in first.
- **Do not delete users while `minpinarchive` is off.** Afterwards the broker can erase only those who have an archive account.
  What Mail keeps for the others, such as text blocks and S/MIME keys, stays and is not listed. The same goes for a user
  with another Mail account: `DELETE` keeps what belongs to the person, and then the user is no longer listed.
- Mail's own daily job deletes the labels of users without a row in Nextcloud's `accounts` table. Nextcloud adds that row
  when it first stores a user's profile and removes it when the user is deleted, so an outage does not matter, but labels
  of a user who has never signed in may go. `PUT` makes the standard ones again.
- Mail's debug option (`app.mail.debug`, or `occ mail:account:debug`) writes connection logs to the data directory. They hold
  no password but do hold mail content, and erasing an account does not remove them.
- To give a user a different mailbox, call `DELETE` and then `PUT`, so that no stored message of the old one is left.
- The interface part is CSS and a script that match Mail's markup. A Mail update may make a hidden button visible again. The
  button still does not work.

### What Erasing Removes

Every table that Mail 6.0.0 has. `45-erase` fails if Mail has a table that is not listed here.

| Tables (`oc_mail_...`) | Removed |
|---|---|
| `accounts`, `aliases`, `mailboxes`, `messages`, `recipients`, `messages_retention`, `messages_snoozed`, `cc_tasks`, `local_messages`, `actions`, `action_step`, `delegations` | those of the archive account |
| `message_tags` | links from the user's labels to messages of the archive account, except messages that another Mail account of the user has too |
| `tags`, `coll_addresses`, `trusted_senders`, `internal_address`, `attachments` (and the files), `smime_certificates` (with private keys), `text_blocks`, `blocks_shares`, `delegations` to the user | all of the user's, unless they have another Mail account |
| `provisionings`, `oidc_providers` | never; they hold an administrator's settings for a domain, not customer data |

If Nextcloud deletes the user, other Mail accounts do not hold anything back. If Mail removed such an account first, its
stored messages go with Mail's daily job.

`DELETE` leaves Mail's preferences for the user (`oc_preferences`), such as the sort order. Nextcloud removes them with the user.

## Supported Versions

| | Version |
|---|---|
| Nextcloud | 35 (tested with 35.0.4) |
| Mail | 6.0.0 |
| Dovecot | tested with 2.4.5 |
| Database | tested with PostgreSQL 18 |

Run the tests and review new routes before using another Mail version. **Turn off Nextcloud's app store**, or Nextcloud
replaces Mail with the newest release by itself: not only from the app page, but also during every `occ upgrade`, even one
that is only for this app.

```sh
occ config:system:set appstoreenabled --type=boolean --value=false
```

This applies to the whole server: other apps then have to be installed and updated by hand or from an image too.

## Installation

Copy `minpinarchive/` into an apps directory, set the configuration below, then run `occ app:enable minpinarchive`. Mail must
be installed and enabled. When you change CSS or JavaScript, raise the version in `appinfo/info.xml`, or browsers keep the
old files.

If you run a modified copy, change `<repository>` in `minpinarchive/appinfo/info.xml` to where your source is. The "Source
code" link under Mail's folder list is read from there. The license requires that link.

## Configuration

These keys go in `config.php`, or use `occ config:system:set`.

| Key | Default | Meaning |
|---|---|---|
| `minpinarchive.imap_host` | none, required | IMAP host. All managed accounts use it. |
| `minpinarchive.imap_port` | `993` | IMAP port (integer) |
| `minpinarchive.imap_ssl` | `ssl` | `ssl` (TLS from the start) or `tls` (STARTTLS). Anything else is refused. |
| `minpinarchive.broker_token_sha256` | none | SHA-256 of the broker token, as 64 lower-case hexadecimal digits |
| `minpinarchive.broker_token_sha256_next` | none | The same for a second token, during rotation |

After a change to the host, port, or encryption, existing accounts stop connecting until the broker calls `PUT` for them.

## Broker API

The base path is `/index.php/apps/minpinarchive/api/v1`. Every call needs the header `X-MinPin-Broker-Token`. Bodies are JSON.
Send passwords only in the body, never in the URL.

| Call | Body | Answer |
|---|---|---|
| `PUT /accounts/{user}` | `email`, `imapUser`, `password`, optional `name` | `201` created, also when Mail had lost the account; `200` updated, also when settings were repaired; `404` no such Nextcloud user |
| `PUT /accounts/{user}/password` | `password` | `200`, or `404` without a managed account |
| `GET /accounts/{user}` | | `200` with the status, or `404`. With `?verify=1` it also tries to log in. |
| `DELETE /accounts/{user}` | | `200` with `{"removed": true}`, or `false` if there was nothing to remove |
| `GET /unknown-users` | | `200` with the accounts whose user Nextcloud does not know **right now** |

`GET /unknown-users` answers `{"managed": 120, "unknownToNextcloudNow": [{"uid": "...", "accountId": 7, "email": "..."}]}`.
`managed` is the number of all managed accounts. "Unknown" does not mean "deleted": see the notes for operators above.

Upper and lower case matter in `{user}`. If Nextcloud finds the user only under another spelling, a valid call answers `409`
and does nothing, unless an archive account exists under exactly the ID given; `PUT` answers `409` even then. For a user Nextcloud does not know it cannot tell, so pass `uid` to `DELETE` exactly as listed.

The status has `uid`, `accountId`, `email`, `present` (Mail still has the account), `intact` (it still equals the pinned
settings), `lastSync`, `serverProblems` (a list of server settings to correct), and, if asked for, `login`.

Other answers: `401` for a missing or wrong token, `409` for a user ID in another letter case, `422` for an invalid value (`error` names the field), `503` if a
server setting must be corrected first (`error` names it), and `500` if something failed. All calls can be repeated safely.
Calls that change the same user run one after the other.

- `user`: 1 to 64 of `A-Z a-z 0-9 _ . @ ' -`. Unlike Nextcloud itself, spaces are refused.
- `imapUser`: 1 to 255 of `A-Z a-z 0-9 . _ + @ -`, starting with a letter or digit. `*` is refused because Dovecot commonly
  uses it to log in as another user.
- `password`: 1 to 1024 printable ASCII characters. `name`: 1 to 64 characters without control characters.

Wrong tokens count towards Nextcloud's brute-force protection for the sender's address. The
answers get slower, and after more than 10 failures in 30 minutes Nextcloud refuses every call from that address with `429`,
also with the correct token. Set `trusted_proxies` correctly, or one attacker behind the same proxy can lock the broker out.
If you can, allow the API path only from the broker's network.

## Token Rotation

The token must have at least 32 characters. Generate one, and its hash:

```sh
token=$(openssl rand -hex 32)
printf %s "$token" | sha256sum | cut -d' ' -f1
```

1. Set the new hash as `minpinarchive.broker_token_sha256_next`. Both tokens now work.
2. Give the broker the new token, and check that its calls succeed.
3. Set the new hash as `minpinarchive.broker_token_sha256`, and delete `minpinarchive.broker_token_sha256_next`.
4. Check that the old token gets `401`.

PHP may keep the old `config.php` for as long as `opcache.revalidate_freq` says, which is 60 seconds in the official image.
A missing, empty, or malformed hash never matches.

## Container Image

`Containerfile` builds a small image that holds `minpinarchive` and the Mail release it is tested with, both with their
licenses. It is meant for a Kubernetes init container that copies them into Nextcloud's `custom_apps` volume. No image is
published; build it yourself.

Build from what Git has committed. A plain `podman build .` would also ship any untracked file in `minpinarchive/`.
`VERSION` has to equal the version in `appinfo/info.xml`, or the build fails.

```sh
version=$(git show HEAD:minpinarchive/appinfo/info.xml | sed -n 's:.*<version>\(.*\)</version>.*:\1:p')
git archive HEAD | podman build --build-arg VERSION="$version" -t minpinarchive -f Containerfile -
```

The entry point takes the destination directory (default `/custom_apps`). It runs as UID 33, needs no capabilities or
network, works with a read-only root file system, and writes only to the destination, which UID 33 must be able to write.

```yaml
initContainers:
  - name: minpinarchive
    image: registry.example/minpinarchive@sha256:... # your build
    securityContext:
      runAsUser: 33
      runAsNonRoot: true
      readOnlyRootFilesystem: true
      allowPrivilegeEscalation: false
      capabilities: { drop: [ALL] }
    volumeMounts:
      - { name: custom-apps, mountPath: /custom_apps }
```

- It replaces `minpinarchive/` and `mail/` as a whole, so files that the new version does not have are removed, along with
  any change made in place, such as a Mail update from Nextcloud's app store. It leaves other apps alone. An app that already
  matches is not rewritten.
- Each app is copied to a `.mpa-new.*` directory and then renamed. Nextcloud skips names that start with a dot when it lists
  apps. Both copies are made before anything is replaced, so the volume needs room for the old and the new version. If the
  copy fails, the old version stays.
- `mail/` is moved aside first and put back last, also when only the add-on changed, so an interrupted run does not leave
  Mail there without `minpinarchive`. The next run repairs what was left. An old copy that cannot be deleted stays as
  `.mpa-trash.*`, with a warning.
- Installers that start together on a shared volume take turns, through a lock on `.mpa-lock`; the volume must support file
  locks.
- The image only copies files. Enable the apps, and run `occ upgrade` after a new version, as usual, but not during a swap.

### Upgrading the Volume

**Do not replace the apps under a running Nextcloud.** While they are being replaced they are missing for a moment, and
running processes would get new code.

0. Check that the app store is off: `occ config:system:get --output=json appstoreenabled` must print `false` without
   quotes. `"false"` in quotes is a string, which Nextcloud takes for true. The environment variable
   `NC_appstoreenabled=false` has that effect and overrides `config.php`, so do not set it. If the store is on, step 4 may
   replace the Mail from the image with a newer one; see [Supported Versions](#supported-versions).
1. Stop background jobs. Suspend the CronJob **and wait for its running Jobs to finish**, or turn on maintenance mode
   (`occ maintenance:mode --on`) and wait for them; a cron run that starts in maintenance mode does nothing, but one that
   is already running goes on. The same goes for any other process that runs background jobs. A job runner that looks for a
   job's class while its app is missing deletes that job from the queue, for good.
2. Stop the web pods. The `Recreate` strategy does this for a Deployment's own pods only, not for cron pods.
3. Start the new web pods. Run the installer as an init container of the web pod only, never of the cron pod, which could
   then swap the files under running web pods.
4. Once it has finished, run `occ upgrade` if the version changed, turn maintenance mode off, and resume the CronJob.

Never run `occ upgrade` during a swap: it disables an enabled app whose directory it cannot find, which can leave Mail on
and unlocked.

`tests/image.sh` builds the image and checks the installer against temporary volumes. It needs Podman, Git, curl, and tar, and tests the committed tree.

## Running the Tests

You need Podman, curl, OpenSSL, and Python 3, on an x86-64 machine. The first run downloads several gigabytes of images.

```sh
tests/run.sh                       # everything, from a clean start; takes several minutes
tests/run.sh --keep                # the same, but leave the servers running
tests/run.sh --check 40-theft      # one check again, on the running servers
tests/run.sh --down                # remove them
```

The script starts pinned images, installs the official Mail release after verifying its checksum, creates a throwaway
certificate authority, and seeds synthetic mail. It exits with an error if any check fails, stops early, or does not run. It
does not install updated add-on files into a kept stack; start again after a change. Logs are in `tests/.out/`. The
environment variables are described at the top of the script.

| Check | What it shows |
|---|---|
| `10-broker` | authentication, validation, rollback, erasure, and where the password is stored |
| `15-interface` | what the page loads, and which changes to a message are possible |
| `20-routes` | every registered Mail route as a customer and as an administrator, including two routes added to Mail for the test |
| `30-rotation` | the two token hashes |
| `40-theft` | the password theft works against stock Mail and fails with the app |
| `42-export` | after a background job has connected, an export in the same process has only the placeholder |
| `45-erase` | erasing one customer, or deleting the user, leaves nothing of them in Mail's tables and does not touch another, nor another Mail account of the same user; every table of Mail is known |
| `46-outage` | while the sign-in app is off nothing is erased; the broker can list and erase such accounts |
| `47-overlap` | simultaneous calls for one user, and users deleted meanwhile, leave nothing behind; one deleted while the app was off is erased by `DELETE` |
| `50-cron` | the full `cron.php` runs without errors, synchronizes the archive, and leaves only the placeholder in Mail's table |
| `55-sieve` | Mail gives a Sieve server the IMAP password, but only the placeholder when the app manages the account |
| `60-sending` | calendar invitations and other apps cannot send through an archive account |
| `65-settings` | settings that make Mail delete, write, or send by itself block the login; server settings; reserved labels |
| `70-secrets` | with all debug options on, no password or token is in a log or an answer |
| `80-ui`, `85-labels` | the interface in a real browser |

To add a check, put `NN-name.sh` or `NN-name.py` in `tests/checks/`. It must print `PLAN n` and then exactly `n` lines that
start with `PASS`. Shell checks source `tests/lib.sh`; call `fresh` first so that the check does not depend on earlier ones.

The browser checks run the Playwright scripts in `tests/browser/`. If the browser cannot start, they fail.

## License

GNU Affero General Public License, version 3 or later. See [LICENSE](LICENSE).
