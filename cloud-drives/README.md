# Cloud drives on the VM, read-only

Optional pattern for mounting personal cloud drives with rclone so an agent can
read/list/search a scoped subset of documents. Mounts should default to
read-only, and outputs should go to a local drafts directory rather than back
into the drive.

> No secrets in this folder. rclone OAuth tokens live in
> `~/.config/rclone/rclone.conf` with mode `600`.

## Example mounts

| Drive | rclone remote | Mount point | Access |
| --- | --- | --- | --- |
| Microsoft OneDrive | `onedrive:` | `~/onedrive` | read-only |
| Google Drive | `gdrive:` | `~/gdrive` | read-only, preferably `drive.readonly` scope |

## Setup sketch

```bash
curl -fsSL https://rclone.org/install.sh | sudo bash
rclone config   # create remotes named onedrive and/or gdrive

cp systemd/onedrive-mount.service systemd/gdrive-mount.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now onedrive-mount.service gdrive-mount.service
```

Verify that mounts are read-only:

```bash
mount | grep -E 'onedrive|gdrive'
```

## Suggested allow-list pattern

Expose only approved folders through symlinks under a local context directory,
for example:

```text
~/claw-context/drive/papers -> ~/onedrive/papers
~/claw-context/drive/books  -> ~/onedrive/books
```

Tell agents to browse only the allow-list and write reports to `~/claw-drafts/`.
