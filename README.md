# ssh-setup

Numbered-menu wizard for SSH keys, `Host` aliases, and server hardening.

Bash is the runtime on purpose: the script needs only `bash` 3.2+ and OpenSSH. No `gum`, `dialog`, Python, or Go binary.

## Run

On this computer, keep `start.sh` and the `lib/` folder together:

```bash
bash start.sh
```

The first screen is:

1. **Connect** — pick a saved server by number and sign in
2. **Setup** — keys, aliases, and server hardening

Quick connect, including a later shell alias or app launcher:

```bash
bash start.sh --connect
bash start.sh --connect test_server_8
```

Open setup directly:

```bash
bash start.sh --setup
bash start.sh --client
```

On the remote server, for local management or repair, copy the whole project folder, not only `start.sh`:

```bash
sudo bash start.sh --server
```

Server mode needs root. If you are not root, the script re-runs itself with `sudo`. First-time setup does not need the server menu.

## Recommended order

Press Enter to keep the default choice on each question. Type `0` to go back. The program runs the SSH checks itself.

First-time setup always starts on this computer.

1. Choose **Set up or manage a server from this computer**, then **Set up a new server connection**. Use **Repair SSH while already logged into the VPS** only when this program is running on the server itself, usually in the provider console.
2. Choose how you can sign in now:
   - **I have a login and password** — create a key and copy it with the current server password.
   - **I need a public SSH key first** — create a key, paste the public key in the VPS panel, then enter IP, port, and login.
   - **I already have a working SSH key for this server** — pick that key and save the alias.
3. Wait until the program reports **Key login works**.
4. Choose **Configure this server now**.
5. The program asks **Create a separate user?** If yes, it creates a normal login, asks whether to grant sudo, installs this computer's public key, switches the alias if sudo works, and tests the new login. Sudo can also be granted or removed later in **Manage accounts**.
6. It then asks **Remove this computer's key from root?** The recommended choice is to remove it. The provider console is the emergency path.
7. It then asks two separate questions. The recommended answer on both is yes, and you can leave either one open.
   - **Close password SSH for every user, keys only?** Password SSH is closed for every user, including `ubuntu` or `debian`. Those accounts stay on the server. Their passwords still work on the provider Recovery Console.
   - **Close root SSH login?** Closing it is safer. Some provider Web Consoles, including DigitalOcean, sign in as root over SSH. If you keep root SSH, root can still sign in with a key and that Web Console can keep working. The Recovery Console does not need root SSH.
8. The last setup step is an audit. Safe results are green: the saved sudo user can sign in with a key, and password SSH is closed. Root SSH can be closed, or left open for keys only if you chose that.

If the saved login is still `root`, setup stops before closing passwords or root SSH. Create a user with sudo first.

Later changes use **Manage a saved server**. You do not need to create the connection again.

**Manage accounts** first asks you to pick an account. The next screen shows that account and only the actions that fit it: change the password, grant or remove sudo, lock or unlock the password, open or close SSH password login, and delete this account. `root` cannot be deleted. The saved login cannot be deleted until the alias is switched to another user. Allowing SSH password login is weaker than key login and is never the recommended default.

**Audit SSH access** is also a separate menu item. It can check one saved server, several servers, or all saved servers at once.

If SSH from this computer no longer works, use the provider console and **Repair SSH while already logged into the VPS** → **Repair access**.

Do not start on the server first. Do not turn off passwords before key login works.

## Files

- `start.sh` — entry point
- `lib/ui.sh` — menus and prompts
- `lib/common.sh` — shared helpers
- `lib/config.sh` — saved `Host` aliases
- `lib/ssh.sh` — keys and login checks
- `lib/remote.sh` — sudo actions on a saved server
- `lib/setup.sh` — first-time connection setup
- `lib/manage.sh` — manage a saved server
- `lib/audit.sh` — SSH access audit
- `lib/accounts.sh` — server accounts
- `lib/server.sh` — repair menu on the VPS
- `lib/menus.sh` — Connect and Setup screens

## What it writes

Client:

- `~/.ssh/<alias>_key`
- `~/.ssh/<alias>_key.pub`
- `Host <alias>` block in `~/.ssh/config`
- a `# ssh-setup: ...` comment above that block, with the description

The description is shown in **Connect**, **Show saved servers**, and the other server lists. If it was left as the alias name, the list shows `-`.

An already working key can stay in its current file. The alias then points at that `IdentityFile`.

Server:

- target user's `~/.ssh/authorized_keys`
- `/etc/ssh/sshd_config.d/00-ssh-setup.conf`
- `/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf` only if an account was given or denied SSH password login

The drop-in name starts with `00` so it is read before cloud-init files such as `50-cloud-init.conf`. OpenSSH keeps the first value it reads.

Hardening can close SSH password login and root SSH. The recommended choice is to close both. You can leave either one open. It does not lock account passwords, and it does not stop services on the server.

To open SSH access again, use **Manage a saved server** → **Reopen password and root SSH**, or delete `/etc/ssh/sshd_config.d/00-ssh-setup.conf` and `/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf` and reload SSH. Keep a working session open while you do that. If key login no longer works, use the provider console and **Repair SSH while already logged into the VPS** → **Repair access**.

To set a host up again, use **From this computer → Remove a server and its keys**. That deletes the alias and local key files that are not used by another alias. Then create the connection again and install the new public key on the server.

## Notes

- Existing keys are never overwritten. Remove the host first if you need to recreate it.
- The private key is never printed.
- Connection passwords are not stored; `ssh-copy-id` prompts when needed.
- The new account password is for `sudo` and console login. After hardening, SSH accepts only the key.
- Cloud users such as `ubuntu`, `debian`, or `ec2-user` are left on the server. Closing password SSH keeps the account for the provider Recovery Console.
- DigitalOcean Web Console signs in as root over SSH. If you close root SSH, use Recovery Console for emergency access, or keep root SSH open for keys only.
- Removing the root key deletes only this computer's public key from root. Other keys on root stay in place.
- Reopen password and root SSH restores the previous SSH settings. It does not put a removed key back into the root account.
- Account passwords stay in place for `sudo` and the provider console.
- **Manage accounts** opens one account at a time. If SSH password login is already open, the menu offers to close it. The same is true for sudo and a locked password. Allowing SSH password login is weaker than key login. Closing password SSH for every user removes those allows.
- SSH Agent is out of scope for this version.

## License

MIT. See [LICENSE](LICENSE). You can use, copy, modify, and distribute this project, including commercially. Keep the copyright notice and license text. The software is provided as is, without warranty.
