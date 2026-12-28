# ssh-setup

Numbered-menu wizard for SSH keys, `Host` aliases, and server hardening.

Bash is the runtime on purpose: the script needs only `bash` 3.2+ and OpenSSH. No `gum`, `dialog`, Python, or Go binary.

## Run

On this computer:

```bash
sudo bash ssh-setup.sh
```

Or:

```bash
sudo bash ssh-setup.sh --client
```

On the remote server:

```bash
sudo bash ssh-setup.sh --server
```

Server mode needs root. If you are not root, the script re-runs itself with `sudo`.

## Recommended order

1. Client: set up a new host, install the public key, save the alias, test `ssh -o BatchMode=yes <alias>`.
2. Server: create a user with your own login and password if needed, install the key.
3. Challenge 1: from a **new** client window, log in with the key and read `~/.ssh-setup-challenge`.
4. Server: apply hardening only after Challenge 1.
5. Client: **Verify hardening**.
6. Close the original server session only after key login still works and password/root login fail.

## What it writes

Client:

- `~/.ssh/<alias>_key`
- `~/.ssh/<alias>_key.pub`
- `Host <alias>` block in `~/.ssh/config`

Server:

- target user's `~/.ssh/authorized_keys`
- `/etc/ssh/sshd_config.d/99-hardening.conf`

Undo hardening: delete the drop-in, run `sshd -t`, reload `ssh` or `sshd`.

## Notes

- Existing keys are never overwritten.
- The private key is never printed.
- Connection passwords are not stored; `ssh-copy-id` prompts when needed.
- The new account password is for `sudo` and console login. After hardening, SSH accepts only the key.
- SSH Agent is out of scope for v1.

## License

MIT. See [LICENSE](LICENSE). You can use, copy, modify, and distribute this project, including commercially. Keep the copyright notice and license text. The software is provided as is, without warranty.
