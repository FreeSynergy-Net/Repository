# FreeSynergy ausprobieren (Arbeitsstände)

**Das sind Arbeitsstände, nur leicht getestet, und sie können sich ändern.** Nichts davon ist ein fertiges Produkt; nach einem Update musst du Daten oder Einstellungen eventuell neu anlegen. Es gibt kein Datum für eine stabile Fassung und kein Versprechen, dass ein bestimmtes Programm funktioniert.

## Für wen

Heute für Leute mit Fedora (dnf). Debian und Ubuntu (apt) gehen auch, aber der apt-Kanal liefert bisher nur ein Werkzeug (`fs-tool-capture`, amd64); siehe [einrichtung-apt.md](einrichtung-apt.md). Windows: der Starter hat in seinen Releases ein MSI und ein zip; diese Seite behandelt sie nicht.

## Fedora

1. **Schlüssel laden und selbst prüfen, bevor du ihm vertraust.**

```sh
curl -fsSL https://freesynergy-net.github.io/Repository/rpm/RPM-GPG-KEY-freesynergy -o /tmp/key.asc
gpg --show-keys --with-fingerprint /tmp/key.asc
```

Vergleiche den primären Fingerabdruck mit dem auf <https://freesynergy-net.github.io/Repository/> (die Seite zeigt ihn). Weicht er ab: abbrechen.

2. **Schlüssel und Repository-Datei einrichten** (als root):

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

3. **Installieren:** `sudo dnf install fs-installer`. Das zieht den Starter (`fs-starter`) und die nötigen Module mit; fehlt etwas, nennt dnf es.

4. **Starten:** `fs-starter` ausführen und den Installer daraus öffnen. Ist die Angebotsseite leer, einmal das Referenz-Repository hinzufügen (Quelle > Neu lesen).

## Was heute geht

Das Installer-Fenster öffnet sich, liest die Angebote aus dem signierten Katalog und listet die Programme, die er selbst installiert hat. Aktualisieren und Entfernen für diese Programme sind neu in packages 0.4.2 und noch nicht von einem Menschen Ende-zu-Ende bestätigt.

## Was noch nicht geht

- Direkt aus einem Angebot installieren hat noch kein Mensch Ende-zu-Ende gesehen; der Schritt mit dem Systempasswort ist ungetestet.
- Der Installer zeigt nur Programme, die er selbst installiert hat, nicht die übrigen Programme deines Systems.
- Eine fette markierte Zeile und einige Schaltflächen-Zustände sind bekannte Anzeigefehler; sie werden im nächsten Starter-Release behoben.

## Sicherheit

Pakete sind signiert; den Schlüssel prüfst du. dnf und der Installer holen Pakete und den signierten Katalog von freesynergy-net.github.io; diese Anfrage zeigt GitHub deine Adresse. Keine Datei und keine Einstellung von dir wird gesendet. Der Installer fragt, bevor er installiert, aktualisiert oder entfernt.

## Probleme melden

Eine Stelle: <https://github.com/FreeSynergy-Net/Repository/issues>. Nenne dein System, die Ausgabe von `rpm -q fs-starter fs-installer` und was du angeklickt hast. Keine persönlichen Daten in eine Meldung.

*Claude (Anthropic) hat beim Schreiben dieses Textes geholfen.*
