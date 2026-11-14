# Threat model — 127.0.0.1

## Scope and evidence

- **Authorized target:** `127.0.0.1` only.
- **Stage 0 gate:** **passed** — DNS resolved, TCP `127.0.0.1:18089` connected, and HTTP returned `302`.
- **Stage 1:** completed successfully with one host up.
- **Not run:** vulnerability scan, CVE lookup, credential testing, exploitation, and deeper testing.

The results describe exposure from the scanning host. They do **not** establish whether these services are reachable from another LAN host or the Internet.

## Observed attack surface

| Port | Observed technology | Threat-model interpretation |
|---|---|---|
| `22/tcp` | OpenSSH `10.0p2 Debian 7+deb13u4`, SSH protocol 2.0 | Remote administration surface. Authentication methods, access controls, and account policy were not observed. |
| `25/tcp` | Exim SMTP `4.98.2` | Mail-service surface. `STARTTLS`, `AUTH`, `PIPELINING`, `PRDR`, and other SMTP capabilities were advertised. Advertisement does not prove that authentication is required or safely configured. |
| `53/tcp` | dnsmasq `2.91` | DNS service surface. Recursion, zone exposure, and query policy were not observed. |
| `80/tcp` | Apache `2.4.68` on Debian; title: “Apache2 Debian Default Page: It works” | HTTP web surface, apparently serving the default Apache page at scan time. Application routes, headers, and authentication behavior were not assessed. |
| `111/tcp` | rpcbind, RPC `2–4` | RPC discovery surface. The presence of rpcbind alongside NFS increases the importance of export and access-control review. |
| `443/tcp` | HTTPS service; no title reported | TLS-protected web surface. Certificate details, application identity, headers, and authentication behavior were not included in the supplied output. |
| `2049/tcp` | NFS versions 3–4 | File-service surface. Exported paths, client restrictions, and authorization mode were not observed. |
| `8443/tcp` | HTTPS alternate service; no title reported | Additional TLS web surface. Application identity and authentication/session behavior were not observed. |
| `9100/tcp` | `jetdirect?` | Possible raw printer/JetDirect-style service; identification is explicitly uncertain. No security properties can be inferred from this banner alone. |

Only `127.0.0.1` answered. Nmap reported the host as Linux with hostname information including `T14-Leitao`; this is an observed fingerprint, not proof of the complete operating-system configuration.

## Authentication and session model

### Observed

- SSH exposes protocol 2.0, but no supported authentication methods or login policy were reported.
- SMTP advertises an `AUTH` command and `STARTTLS`; the actual mechanisms, enforcement, and credential policy were not reported.
- The stage-0 HTTP check on port `18089` returned `302`; no `Location`, cookies, authorization challenge, or response headers were supplied.
- Ports `80`, `443`, and `8443` were identified as web/TLS services, but no login flow, cookies, session identifiers, CSRF controls, or access-control behavior were observed.
- NFS export authorization and rpcbind access policy were not observed.

### Inferred / unknown

- **Inferred:** The host presents multiple independently administered service boundaries, including remote administration, mail, DNS, web, RPC/NFS, and a possible raw-device service.
- **Unknown:** Whether any service requires authentication, permits anonymous access, restricts clients, uses MFA, or exposes privileged functionality.
- **Unknown:** Whether HTTP `302` at port `18089` represents login redirection, canonicalization, application routing, or another behavior.
- **Unknown:** Whether TLS is correctly configured beyond the fact that HTTPS services answered.
- **Unknown:** Whether the services are reachable beyond loopback. The scan does not establish firewall, container, namespace, or network-segmentation behavior.

## Threat hypotheses, not confirmed findings

1. **Remote administration exposure:** SSH is reachable from the scan vantage; weak account policy or exposed accounts would increase risk, but neither was tested.
2. **File-service exposure:** RPC/NFS ports are open together; overly broad exports or weak client restrictions would be high-impact, but exports were not enumerated.
3. **Web application exposure:** Three HTTP(S)-related surfaces are present (`80`, `443`, `8443`, plus the stage-0 service on `18089`); authentication and route separation remain unverified.
4. **Mail-service exposure:** Exim advertises authentication and STARTTLS; unsafe TLS or authentication configuration is possible but unconfirmed.
5. **DNS exposure:** dnsmasq is reachable; open recursion or unintended zone/query disclosure is possible but unconfirmed.
6. **Uncertain device protocol:** Port `9100` may be JetDirect, but the question-mark fingerprint is insufficient to classify it confidently.

## Conclusion

The stage-0 gate **passed**, and stage 1 confirmed a live Linux host with nine open TCP services, including SSH, SMTP, DNS, HTTP(S), rpcbind/NFS, and a possible JetDirect service. The principal risk is the breadth of the exposed service set, especially the combination of RPC/NFS and multiple web endpoints. No vulnerability, CVE, authentication bypass, exploitable condition, or mitigation should be considered confirmed from this output alone.
