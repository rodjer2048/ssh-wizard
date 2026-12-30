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
2. **Setup** — keys, aliases, and first-time server hardening
3. **Manage servers** — saved servers, accounts, hardening, logs, updates, audit, and local keys

Quick connect, including a later shell alias or app launcher:

```bash
bash start.sh --connect
bash start.sh --connect test_server_8
```

Open setup or server management directly:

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

1. Choose **Setup** → **From my computer**. Use **On VPS** only when this program is running on the server itself, usually in the provider console. On the VPS you can also paste a public key from your computer into `authorized_keys`.
2. Choose **Set up a new server connection**, or **Show a public key I already created** if you only need to copy an existing public key into a VPS panel.
3. For a new connection, choose how you can sign in now:
   - **I have a login and password** — create a key and copy it with the current server password.
   - **Create a public key and paste it in the VPS panel** — create a key, paste the public key in the VPS panel, then enter IP, port, and login.
   - **Sign in with a key already on this computer** — pick that key and save a new alias. Use **Show a public key I already created** when the server already exists in the saved list, or when a leftover key from an unfinished setup is still on this computer.
4. Wait until the program reports **Key login works**.
5. Choose **Configure this server now**.
6. The program asks **Create a separate user?** If yes, it creates a normal login, asks whether to grant sudo, installs this computer's public key, switches the alias if sudo works, and tests the new login. Sudo can also be granted or removed later in **Manage accounts**.
7. It then asks **Remove this computer's key from root?** The recommended choice is to remove it. The provider console is the emergency path.
8. It then asks two separate questions. The recommended answer on both is yes, and you can leave either one open.
   - **Close password SSH for every user, keys only?** Password SSH is closed for every user, including `ubuntu` or `debian`. Those accounts stay on the server. Their passwords still work on the provider Recovery Console.
   - **Close root SSH login?** Closing it is safer. Some provider Web Consoles, including DigitalOcean, sign in as root over SSH. If you keep root SSH, root can still sign in with a key and that Web Console can keep working. The Recovery Console does not need root SSH.
9. The program then offers **Updates and packages** on Ubuntu and Debian. The recommended answer is yes for **Install updates and enable security auto-updates**. Automatic reboot stays off. Package installs, including basic packages, zsh with vi-mode, kitty-terminfo, Node.js, Docker with Compose, and UFW, are optional. The same actions stay available later in **Manage servers**.
10. The last setup step is an audit. Safe SSH results are green: the saved sudo user can sign in with a key, and password SSH is closed. Root SSH can be closed, or left open for keys only if you chose that. On Ubuntu and Debian the audit also shows pending updates, security updates, whether security auto-updates are enabled, and whether a reboot is required.

If the saved login is still `root`, setup stops before closing passwords or root SSH. Create a user with sudo first. Updates and packages can still run as root.

Later changes use **Manage servers** → **Manage a saved server**. You do not need to create the connection again. Inside that menu you can edit the saved alias, HostName, User, Port, key, and description. **Edit a saved server** can also rename the alias. If the local key files use the old alias name, they are renamed with it. **Users and keys**, **SSH access**, and **Test / Audit** group the account, hardening, and check actions. **Server monitor** shows live load, memory, disk, uptime, and time. It refreshes the same screen every 5 seconds until you press a key. **Updates and packages** is for Ubuntu and Debian: pending updates, security auto-updates, basic packages, zsh with vi-mode, kitty-terminfo, Node.js, Docker with Compose, and UFW.

**Manage accounts** first asks you to pick an account. The next screen shows that account and only the actions that fit it: change the password, grant or remove sudo, lock or unlock the password, open or close SSH login, open or close SSH password login, and delete this account. `root` cannot be deleted. The saved login cannot be deleted or closed for SSH until the alias is switched to another user. Opening root SSH login uses keys only. Allowing SSH password login is weaker than key login and is never the recommended default.

**Audit SSH access** is also a separate item in **Manage servers**. It can check one saved server, several servers, or all saved servers at once. Inside one server, the same audit is under **Test / Audit**. Besides SSH access, the audit reports pending package updates and whether security auto-updates are enabled on Ubuntu and Debian.

**Show login logs** opens a menu: successful sign-ins, rejected attempts, all of those logs, and who is signed in on the server right now. Successful logins are green. Rejected attempts are red. Check the current sessions for an unknown user or address.

If SSH from this computer no longer works, use the provider console and **On VPS** → **Paste a public key** or **Repair access**.

Do not start on the server first. Do not turn off passwords before key login works.

## Files

- `start.sh` — entry point
- `lib/ui.sh` — menus and prompts
- `lib/common.sh` — shared helpers
- `lib/config.sh` — saved `Host` aliases
- `lib/ssh.sh` — keys, key-file management, and login checks
- `lib/remote.sh` — sudo actions on a saved server
- `lib/setup.sh` — first-time connection setup
- `lib/manage.sh` — manage a saved server
- `lib/audit.sh` — SSH access audit
- `lib/accounts.sh` — server accounts
- `lib/packages.sh` — Ubuntu/Debian updates and package installs
- `lib/server.sh` — repair menu on the VPS
- `lib/menus.sh` — Connect, Setup, and Manage servers screens

## What it writes

Client:

- `~/.ssh/<alias>_key`
- `~/.ssh/<alias>_key.pub`
- `Host <alias>` block in `~/.ssh/config`
- a `# ssh-setup: ...` comment above that block, with the description

The description is shown in **Connect**, **Show saved servers**, and the other server lists. If it was left as the alias name, the list shows `-`.

An existing local key can stay in its current file. The alias then points at that `IdentityFile`. Use **Setup** → **From my computer** → **Show a public key I already created** to copy that public key again.

Server:

- target user's `~/.ssh/authorized_keys`
- `/etc/ssh/sshd_config.d/00-ssh-setup.conf`
- `/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf` only if an account was given or denied SSH password login

The drop-in name starts with `00` so it is read before cloud-init files such as `50-cloud-init.conf`. OpenSSH keeps the first value it reads.

Hardening can close SSH password login and root SSH. The recommended choice is to close both. You can leave either one open. It does not lock account passwords, and it does not stop services on the server.

To open SSH access again, use **Manage servers** → **Manage a saved server** → **Reopen password and root SSH**, or delete `/etc/ssh/sshd_config.d/00-ssh-setup.conf` and `/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf` and reload SSH. Keep a working session open while you do that. If key login no longer works, use the provider console and **On VPS** → **Paste a public key** or **Repair access**.

To set a host up again, use **Manage servers** → **Remove a server and its keys**. That deletes the alias and local key files that are not used by another alias. Then create the connection again and install the new public key on the server.

**Manage local keys** can rename a key file and update every saved alias that uses it. It can also copy a private key to the clipboard after a warning. The private key is still not printed on the screen.

## Notes

- Existing keys are never overwritten. Remove the host first if you need to recreate it.
- If a saved server fingerprint no longer matches, the program explains that the VPS was likely rebuilt. It replaces the saved host key only after you confirm.
- The private key is never printed. Copying it to the clipboard is available in **Manage local keys** and needs confirmation.
- Connection passwords are not stored; `ssh-copy-id` prompts when needed.
- The new account password is for `sudo` and console login. After hardening, SSH accepts only the key.
- Cloud users such as `ubuntu`, `debian`, or `ec2-user` are left on the server. Closing password SSH keeps the account for the provider Recovery Console.
- DigitalOcean Web Console signs in as root over SSH. If you close root SSH, use Recovery Console for emergency access, or keep root SSH open for keys only.
- Removing the root key deletes only this computer's public key from root. Other keys on root stay in place.
- Reopen password and root SSH restores the previous SSH settings. It does not put a removed key back into the root account.
- Account passwords stay in place for `sudo` and the provider console.
- **Manage accounts** opens one account at a time. If SSH login is already open, the menu offers to close it. The same is true for sudo, a locked password, and SSH password login. Opening root SSH login keeps it keys only. Allowing SSH password login is weaker than key login. Closing password SSH for every user removes those allows.
- **Updates and packages** currently supports Ubuntu and Debian only. Other systems are detected and refused.
- **Install updates now** applies pending package updates. After that, the program checks `/var/run/reboot-required` and asks before rebooting. It does not reboot by itself.
- The recommended update action installs pending updates and turns on security auto-updates. Automatic reboot stays off unless you choose the careful auto-reboot item.
- Security auto-updates use `unattended-upgrades`. Kernel updates still need a later reboot unless you enabled automatic reboot.
- **UFW** allows the current SSH port first, then asks whether to allow ports 80 and 443, then enables the firewall. Keep the provider console available.
- Adding a user to the `docker` group is optional. That group is almost the same as root access.
- **vim** installs vim and writes a small visual `.vimrc` only when that file does not already exist. An existing `.vimrc` is left unchanged.
- **pip** installs `python3-pip` and `python3-venv`. On current Ubuntu/Debian, project packages should go into a virtualenv.
- **gh** installs GitHub CLI from the official GitHub apt repository. The Ubuntu/Debian `gh` package is too old for current GitHub APIs. After install, sign in on the server with `gh auth login`.
- **zsh with vi-mode** installs zsh for the saved login, writes a small `.zshrc` only when that file does not already exist, and can make zsh the login shell. An existing `.zshrc` is left unchanged.
- **kitty-terminfo** installs the `xterm-kitty` terminal description. It does not install the kitty desktop terminal.
- **Node.js** installs Node.js 24 LTS and npm from the NodeSource repository.
- SSH Agent is out of scope for this version.

## License

MIT. See [LICENSE](LICENSE). You can use, copy, modify, and distribute this project, including commercially. Keep the copyright notice and license text. The software is provided as is, without warranty.
