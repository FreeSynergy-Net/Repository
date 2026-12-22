# Try FreeSynergy (working versions)

**These are working versions, only lightly tested, and they may change.** Nothing here is a finished product; after an update you may have to redo data or settings. There is no date for a stable release and no promise that a given program works.

## Who this is for

People on Fedora (dnf) today. Debian and Ubuntu (apt) work too, but the apt channel serves only one tool so far (`fs-tool-capture`, amd64); see [setup-apt.md](setup-apt.md). Windows: the starter has an MSI and a zip in its releases; this page does not cover them.

## Fedora

1. **Fetch the key and check it yourself before you trust it.**

```sh
curl -fsSL https://freesynergy-net.github.io/Repository/rpm/RPM-GPG-KEY-freesynergy -o /tmp/key.asc
gpg --show-keys --with-fingerprint /tmp/key.asc
```

Compare the primary fingerprint with the one on <https://freesynergy-net.github.io/Repository/> (the page shows it). If they differ, stop.

2. **Install the key and the repository file** (as root):

```sh
install -m 0644 /tmp/key.asc /etc/pki/rpm-gpg/RPM-GPG-KEY-freesynergy
cat > /etc/yum.repos.d/freesynergy.repo <<'REPO'
[freesynergy]
name=FreeSynergy
baseurl=https://freesynergy-net.github.io/Repository/rpm/stable
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-freesynergy
REPO
```

3. **Install:** `sudo dnf install fs-installer`. It pulls in the starter (`fs-starter`) and the modules it needs; if something is missing, dnf names it.

4. **Start:** run `fs-starter` and open the installer from it. If the offers page is empty, add the reference repository once (Source > Read again).

## What works today

The installer window opens, reads the offers from the signed catalog, and lists the programs it installed. Update and Remove for those programs are new in packages 0.4.2 and have not yet been confirmed end to end by a person.

## What does not work yet

- Installing straight from an offer has not been seen end to end by a person; the system password step is untested.
- The installer shows only programs it installed itself, not the other programs on your system.
- A bold selected row and some button states are known display faults; they are fixed in the next starter release.

## Safety

Packages are signed; you check the key. dnf and the installer fetch packages and the signed catalog from freesynergy-net.github.io; that request shows your address to GitHub. No file or setting of yours is sent. The installer asks before it installs, updates or removes.

## Report problems

One place: <https://github.com/FreeSynergy-Net/Repository/issues>. Say your system, the output of `rpm -q fs-starter fs-installer`, and what you clicked. Do not put personal data in a report.

*Claude (Anthropic) helped write this text.*
