# Proton Pass for DMS

A launcher plugin for [DankMaterialShell](https://github.com/AvengeMedia/DankMaterialShell) that lets you search your
[Proton Pass](https://proton.me/pass) logins and copy the username, password or OTP code, using the official
[Proton Pass CLI](https://protonpass.github.io/pass-cli/) (`pass-cli`).

![Screenshot](screenshot.png)

## Features

- Search logins across all vaults by title, username, vault name or website domain (multiple words narrow the results).
- **Enter** copies the password. **Tab** opens the actions: copy username, copy OTP code (only for items with TOTP),
  lock the session, refresh the list.
- Passwords and OTP codes are fetched from `pass-cli` only when you copy them. The list is read on first use of the
  trigger, not at shell start, and holds titles, usernames, vault names and domains only. It needs
  `pass-cli item list --show-secrets` (without it `pass-cli` returns no usernames, websites or TOTP flags), but
  passwords are dropped inside the `jq` filter and never reach the plugin.
- Only a 6-8 digit OTP code is ever copied, never the `otpauth://` address with the 2FA secret.
- Copied passwords and OTP codes are marked as sensitive and cleared from the clipboard after a configurable time
  (default 45 s), unless something else was copied in the meantime.
- Supports `pass-cli` session locks: when the session is locked, the plugin asks for the lock code in a DMS prompt,
  unlocks the session and reopens the launcher. The lock code is never passed as a command-line argument.
- Duplicate logins (same title, username, vault and identical password, e.g. left over from an import) are merged into
  one entry. Items with different passwords are always shown separately.
- Follows the system language (`translations/`), with English as fallback.

## Requirements

- DMS 2.0 or newer
- [`pass-cli`](https://protonpass.github.io/pass-cli/get-started/installation), logged in with `pass-cli login`
- `jq`
- `wl-clipboard` (`wl-copy`, `wl-paste`), used instead of `dms cl copy` so passwords can be marked as sensitive and cleared later
- `script` from `util-linux`, used to pass the lock code to `pass-cli session unlock`, which reads it from a terminal

## Installation

```sh
git clone https://github.com/ultherego/dms-proton-pass.git ~/.config/DankMaterialShell/plugins/protonPass
dms ipc call plugins enable protonPass
```

Then open the launcher and type `pp`.

## Settings

- **Trigger**: the text that activates the plugin in the launcher (default `pp`).
- **Clear clipboard after**: how long copied passwords and OTP codes stay in the clipboard (10 to 300 s).
- **Notification time**: how long the plugin's notifications stay on screen (0 to 10 s, default 1 s; 0 uses the DMS
  notification settings).

## Session lock

`pass-cli` can protect the session with a lock code instead of your account password:

```sh
pass-cli session create-lock --idle-timeout 900   # 30 to 900 seconds
```

The plugin's **Lock now** action locks the session immediately and drops the cached item list.

## How it works

The QML component calls `ppass.sh`, a small helper script:

| Command | Description |
| --- | --- |
| `ppass.sh list` | JSON list of logins without secrets; exit code 3 when the session is locked |
| `ppass.sh copy SHARE_ID ITEM_ID user\|password\|totp` | Copies one field; prompts for the lock code if needed |
| `ppass.sh unlock` | Prompts for the lock code and unlocks the session |
| `ppass.sh check` | Exit code 0 if the session works, 3 if it is locked; no output |
| `ppass.sh lock` | Locks the session |

## Translations

Translations live in `translations/<locale>.json` in the DMS plugin translation format. Both the QML component and
the helper script read them. To add a language, copy `translations/pl.json` and translate the values.

## Locked session handling

A session can be locked outside the plugin (`pass-cli session lock`, idle timeout), and DMS gives launcher plugins
no "opened" hook. The cached list is therefore shown only if the session was confirmed in the last 10 seconds;
otherwise `ppass.sh check` runs first (`pass-cli vault list`, output discarded — `pass-cli info` is not used because it
keeps working on a locked session). Exit code 3 drops the cached list and shows the unlock entry. A failed copy also
forces a new check.

## License

[MIT](LICENSE)
