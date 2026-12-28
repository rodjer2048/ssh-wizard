# ssh-setup

Numbered-menu wizard for SSH keys, `Host` aliases, and server hardening.

Bash is the runtime on purpose: the script needs only `bash` 3.2+ and OpenSSH. No `gum`, `dialog`, Python, or Go binary.

## Run

On this computer:

```bash
sudo bash start.sh
```

Or:

```bash
sudo bash start.sh --client
```

On the remote server:

```bash
sudo bash start.sh --server
```

Server mode needs root. If you are not root, the script re-runs itself with `sudo`.

## Recommended order

Press Enter to keep the default choice on each question. The program runs the SSH checks itself.

1. On this computer: **This computer** → **Set up a new server connection**.
2. On the server: **Remote server** → **Quick harden**. Keep that window open.
3. If the server asks for a public key: on this computer choose **Show public key to copy**, then paste that line into the server window.
4. On this computer: **Get the server check code**, then type that code into the server program.
5. On the server: allow turning off password and root login.
6. On this computer: **Check that password login is off**.
7. Close the server session only after that check passes.

## What it writes

Client:

- `~/.ssh/<alias>_key`
- `~/.ssh/<alias>_key.pub`
- `Host <alias>` block in `~/.ssh/config`

Server:

- target user's `~/.ssh/authorized_keys`
- `/etc/ssh/sshd_config.d/99-hardening.conf`

To undo hardening, delete `/etc/ssh/sshd_config.d/99-hardening.conf` and reload SSH. Keep a root session open while you do that.

To set a host up again, use **This computer → Remove a server and its keys**. That deletes the alias and local `~/.ssh/<alias>_key` files. Then create the connection again and install the new public key on the server.

## Notes

- Existing keys are never overwritten. Remove the host first if you need to recreate it.
- The private key is never printed.
- Connection passwords are not stored; `ssh-copy-id` prompts when needed.
- The new account password is for `sudo` and console login. After hardening, SSH accepts only the key.
- SSH Agent is out of scope for v1.

## License

MIT. See [LICENSE](LICENSE). You can use, copy, modify, and distribute this project, including commercially. Keep the copyright notice and license text. The software is provided as is, without warranty.
