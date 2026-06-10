# Private subdomain over Tailscale

Pattern: publish a convenient hostname such as `openclaw.example.com` that points
to a VM's Tailscale CGNAT address (`100.x.y.z`). Public DNS can return the name,
but the address is reachable only by devices in the same tailnet.

```text
openclaw.example.com --(public DNS A record)--> 100.x.y.z
                                                 |
                                   reachable only inside your tailnet
```

## Example steps

```bash
# Install Tailscale on Ubuntu
curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/jammy.noarmor.gpg \
  | sudo tee /usr/share/keyrings/tailscale-archive-keyring.gpg >/dev/null
curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/jammy.tailscale-keyring.list \
  | sudo tee /etc/apt/sources.list.d/tailscale.list >/dev/null
sudo apt-get update -qq && sudo apt-get install -y tailscale
sudo systemctl enable --now tailscaled
sudo tailscale up --ssh --hostname=openclaw-vm --accept-dns=false

tailscale ip -4   # use this 100.x address in DNS
```

Example DNS record:

| Type | Name | Value | TTL |
| --- | --- | --- | --- |
| A | `openclaw` | `<VM tailnet IP, 100.x.y.z>` | 600 |

Keep the OpenClaw gateway itself loopback-only unless you intentionally expose it
through a private tunnel/serve mechanism. Do not open the gateway directly to the
public internet.
