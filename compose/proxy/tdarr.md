# Tdarr proxy and dashboard

Tdarr is hosted on the media-management VM, not on the proxy VM. The proxy
Compose containers are unchanged: Nginx Proxy Manager and Homarr already
provide the required services. Their live settings are maintained in runtime
state, not committed to this public repository.

## Nginx Proxy Manager

Create a Proxy Host after Tdarr is running and the first Tdarr admin account has
been created. Confirm the management VM at 192.168.51.15 is the host running
the media stack before applying the forwarding destination.

| Field | Value |
| --- | --- |
| Domain Names | tdarr.intellectualrockstar.com |
| Scheme | http |
| Forward Hostname / IP | 192.168.51.15 |
| Forward Port | 8265 |
| Websockets Support | Enabled |
| Block Common Exploits | Enabled |
| Access | Existing trusted management-network access policy |

Use the existing valid TLS certificate covering the hostname (or request one
using the existing DNS/certificate workflow), enable Force SSL, and keep DNS
and access private to the management network. The node API is published on
TCP 8266 for direct connections from authorized LAN/VLAN clients. Restrict
access using the network firewall, require node authentication, and do not
forward this port through NPM or expose it to the Internet. Do not set up a
public unauthenticated proxy host. No additional Nginx service/container is required.

## Technitium / internal DNS

Add tdarr.intellectualrockstar.com using the same internal DNS convention as
Radarr/Sonarr: point it to the Nginx Proxy Manager VM's address, not directly
to the media-management VM. If an existing internal wildcard already resolves
there, no additional record is needed.

## Homarr

Add a Tdarr application/link to the existing media automation dashboard:

- Name: Tdarr
- URL: https://tdarr.intellectualrockstar.com
- Icon: Tdarr (if available), or the built-in application icon
- Group: alongside Radarr, Sonarr and other media automation services.

Use the normal Homarr editing interface. No API key is required for a link.
Never commit Homarr, NPM, or Tdarr database files or credentials.

## Verify

From a trusted client, confirm the hostname resolves to NPM, the HTTPS
certificate is valid, the Tdarr login screen responds, and the internal
MediaNode appears after logging in. Confirm that no public route to the
Tdarr ports exists. The proxy/dashboard/DNS changes must be applied in
their live administration interfaces; adding this document to Git does not
apply them automatically.
