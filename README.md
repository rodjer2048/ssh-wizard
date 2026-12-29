# ssh-setup

Numbered-menu wizard for SSH keys, `Host` aliases, and server hardening.

Bash is the runtime on purpose: the script needs only `bash` 3.2+ and OpenSSH. No `gum`, `dialog`, Python, or Go binary.

## Run

On this computer:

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

On the remote server, for local management or repair:

```bash
sudo bash start.sh --server
```

Server mode needs root. If you are not root, the script re-runs itself with `sudo`. First-time setup does not need the server menu.

## Recommended order

Press Enter to keep the default choice on each question. Type `0` to go back. The program runs the SSH checks itself.

First-time setup always starts on this computer.

1. On this computer: **This computer** → **Set up a new server connection**.
2. Choose how you can sign in now:
   - **I have a login and password** — create a key and copy it with the current server password.
   - **I need a public SSH key first** — create a key, paste the public key in the VPS panel, then enter IP, port, and login.
   - **I already have a working SSH key for this server** — pick that key and save the alias.
3. Wait until the program reports **Key login works**.
4. Choose **Configure this server now**.
5. The program asks **Create a separate user?** If yes, it creates the user, installs this computer's public key, switches the alias, and tests the new login.
6. It then asks **Remove this computer's key from root?** The recommended choice is to remove it. Keep the root key only as emergency access.
7. It then asks **Close SSH password login for the new user, keys only?** and **Close SSH password login for root?** Password login is closed only after the matching key login already works.
8. The last setup step is an audit. Safe results are green. Any remaining SSH login without a key is red.

Later changes use **Manage a saved server**. You do not need to create the connection again.

**Audit SSH access** is also a separate menu item. It can check one saved server, several servers, or all saved servers at once.

If SSH from this computer no longer works, use the provider console and **Remote server** → **Repair access**.

Do not start on the server first. Do not turn off passwords before key login works.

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

The drop-in name starts with `00` so it is read before cloud-init files such as `50-cloud-init.conf`. OpenSSH keeps the first value it reads.

To undo hardening, use **Manage a saved server** → **Undo hardening**, or delete `/etc/ssh/sshd_config.d/00-ssh-setup.conf` and reload SSH. Keep a working session open while you do that.

To set a host up again, use **This computer → Remove a server and its keys**. That deletes the alias and local key files that are not used by another alias. Then create the connection again and install the new public key on the server.

## Notes

- Existing keys are never overwritten. Remove the host first if you need to recreate it.
- The private key is never printed.
- Connection passwords are not stored; `ssh-copy-id` prompts when needed.
- The new account password is for `sudo` and console login. After hardening, SSH accepts only the key.
- Removing the root key deletes only this computer's public key from root. Other keys on root stay in place.
- SSH Agent is out of scope for this version.

## License

MIT. See [LICENSE](LICENSE). You can use, copy, modify, and distribute this project, including commercially. Keep the copyright notice and license text. The software is provided as is, without warranty.
