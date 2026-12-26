# Repository (Deutsch)

Signierte Paketquellen von FreeSynergy (jetzt APT, später RPM). Die Releases der Programm-Repos bleiben die Quelle der Wahrheit (`.deb` + `.asc`);
dieses Repo baut daraus nur eine abgeleitete, signierte Sicht. Nichts wird hier von selbst veröffentlicht.

## Aufbau (zuerst GitHub Pages, `https://freesynergy-net.github.io/Repository/`)

```
index.html                                  Fingerabdruck + Links
apt/freesynergy.sources                     fertige deb822-Datei
apt/freesynergy-archive-keyring.{pgp,asc}   öffentlicher Schlüssel (binär für Signed-By, ASCII für Menschen)
apt/dists/<suite>/{Release,InRelease,Release.gpg}
rpm/RPM-GPG-KEY-freesynergy                 öffentlicher Schlüssel (derselbe wie bei apt)
rpm/stable/{*.rpm,repodata/}                der EINE dnf-Kanal = alle Releases mit Versions-Tag, auch Vorabversionen (nie ein ungetaggter Bau); repodata/repomd.xml.asc = abgetrennte Signatur (repo_gpgcheck=1)
apt/dists/<suite>/main/binary-amd64/Packages{,.gz,.xz}
apt/pool/<suite>/<prefix>/<paket>/<paket>_<version>_<arch>.deb
crates/{config.json,MANIFEST.sha256,<Index-Dateien>,crates/<name>/<name>-<version>.crate}   das Crate-Repository (erst nachdem crates.yml lief; siehe "Crates-only deploy")
```

Suiten: `stable` (= Releases), `testing` (= Vorab-Releases). Architekturen `amd64` und `arm64` indexiert. Aufbewahrung: 3 Versionen je Paket, Architektur und Suite.
Ein späterer Spiegel (Codeberg Pages, eigene Domain) ist derselbe Baum; Vertrauen steckt in der Signatur, nicht im Ort (ADR 0062).

## Ablauf

1. `fetch-releases.sh`: `.deb` aus den Releases der genannten Repos, nur mit gültiger Signatur des Projektschlüssels.
2. `build-apt.sh`: `apt-ftparchive` (zustandslos, die Seite wird jedes Mal komplett aus den Releases neu gebaut).
3. Signatur nur im getrennten Job `sign` (`GPG_PRIVATE_KEY`, `GPG_PASSPHRASE`, `scripts/sign-apt.sh`, temporäres GNUPGHOME; die fs-release-Aktion `sign-apt` ist nicht gemergt und wird nicht benutzt).
4. `verify-apt.sh` gegen den öffentlichen Schlüssel aus fs-release, dann `make-site.sh`, dann (noch nicht ausgeführt) Pages-Deploy.

## Signier-Umgebung (Owner, einmalig; existiert noch nicht)

1. Settings > Environments > neue Umgebung `apt-signing`: Deployment-Branch nur `main`, kein required reviewer (niemand gibt einen Lauf frei; die Branch-Regel, die Form mit genau einem Key-Job und die Checks schützen den Signier-Job).
2. Secrets **nur in dieser Umgebung** (nicht im Repo, nicht in der Organisation): `GPG_PRIVATE_KEY` = Export **nur des Signier-Unterschlüssels**
   (`gpg --armor --export-secret-subkeys <Unterschlüssel-Fpr>!`; der Hauptschlüssel bleibt offline), `GPG_PASSPHRASE`.
3. Settings > Actions > General: „Require actions to be pinned to a full-length commit SHA“ einschalten.
4. Settings > Pages: Quelle = GitHub Actions. Dann `publish` starten (Eingaben: `repos`, `key_ref` = geprüfter fs-release-Commit, `deploy`).

## Neu signieren und `Valid-Until`

Standardmäßig hat `Release` kein `Valid-Until`, das Repo läuft für Clients nie ab. `build-apt.sh --valid-days N` setzt `Valid-Until = Date + N Tage`
(`APT::FTPArchive::Release::ValidTime`); dann MUSS planmäßig neu gebaut und signiert werden, sonst lehnen Clients das Repo ab. Entscheidung der Strategie offen.

## Grenzen (nicht belegt)

- `publish.yml` und Pages-Deploy sind nie gelaufen; alle Aktionen sind per voller SHA gepinnt (`upload-pages-artifact` v5.0.0, `deploy-pages` v5.0.1, am 23.11.2026 gegen die Tags geprüft); `key_ref` ist ein geprüfter fs-release-Commit.
- `fetch-releases.sh` und `make-site.sh` liefen nicht gegen echte Releases (Trockenlauf mit lokalen Testbauten zentinel 26.11.2-1, kanidmd 1.12.1-1).
- Der Schlüssel im Secret ist angenommen als nur Unterschlüssel; er läuft 2027-11-07 ab (vorher verlängern, Keyring neu veröffentlichen).
- Selbsttest und Trockenlauf (`scripts/test-container.sh`) in debian:13, debian:12, ubuntu:24.04: apt update/install, manipulierter Index/InRelease abgelehnt.

## rpm-Kanal

`freesynergy-release` (gebaut mit `fs-blueprint package release --fingerprint <festgelegter FPR> --pages-url https://freesynergy-net.github.io/Repository`) zeigt dnf auf `<pages>/rpm/stable` (EINE Sektion `[freesynergy]`, `name=FreeSynergy`, aktiv), mit `gpgcheck=1` und `repo_gpgcheck=1`.

Erstinstallation immer in dieser Reihenfolge: `<pages>/rpm/RPM-GPG-KEY-freesynergy` holen, Fingerabdruck vergleichen (`16A4 A3EE 563A EF51 FCF0 C55D ED7B 57C4 A190 4342`), `rpm --import`, dann `dnf install --setopt=localpkg_gpgcheck=1 <pages>/rpm/freesynergy-release.noarch.rpm` (Fedora prüft die Signatur lokaler/URL-Pakete sonst nicht, ein fehlender Schlüsselimport fiele nicht auf). Die Version von `freesynergy-release` folgt der fs-blueprint-Version; bei Schlüssel- oder URL-Wechsel MUSS `--pkg-version` im Job `release-pkg` von `publish.yml` erhöht werden.
Die Reihenfolge ist wichtig, weil das Signieren eines Pakets dessen Prüfsumme ändert: `fetch-releases.sh` (`FETCH_EXT=rpm`) -> `sign-rpm.sh ... packages DIR` (rpmsign, Schlüssel-Job) ->
`build-rpm.sh RPMDIR stable OUTDIR` (repodata mit `createrepo_c` aus dem Ubuntu-Archiv, im Schlüssel-Job) -> `sign-rpm.sh ... repo rpm/<kanal>` (`repomd.xml.asc`).
`gate-createrepo.sh` (Job `rpm-index-gate`, OHNE Schlüssel): createrepo_rs 0.1.9 (GPL-2.0, nur CI, nie ausgeliefert) baut den Index aus den signierten Paketen neu und muss dem Index des Schlüssel-Jobs gleichen; ein Unterschied macht den Lauf rot, nichts wird veröffentlicht (kein Rückfall).

Ein Key-Job, kein Freigabe-Klick: publish.yml hat genau EINEN Job mit dem Schlüssel, `sign` (Environment `apt-signing`: Deployment-Branch-Regel nur `main`, kein required reviewer): rpm-Pakete, Index, repomd.xml und die apt-Suiten werden dort signiert. `scripts/check-key-jobs.sh` (check.yml, mit 5 Mutanten in `test_check_key_jobs.sh`) hält diese Form: genau ein Job mit `secrets.GPG_`, in `apt-signing`, kein `cargo install`, kein fremdes `uses:`, das Gate in `deploy.needs`. Bedrohungsmodell (ehrlich): schützt vor VERSEHEN, nicht vor jemandem, der Workflow/Toolchain/Skripte ändern kann. Noch nicht live gezeigt: der erste echte Lauf (Gate grün; keine Freigabe konfiguriert); `scripts/test_fetch.sh` (Rot-Test: getaggte Releases und Vorabversionen kommen hinein, das ungetaggte `snapshot` nie) nutzt ein vorgetäuschtes `gh`, kein Netz.
Lokales Gate (podman, Wegwerf-Fedora-Container, Wegwerf-Schlüssel nur darin): `scripts/test-rpm-container.sh RPMDIR`. Es prüft: Installation klappt; manipuliertes Paket, manipuliertes repomd.xml und unsigniertes Paket werden aus dem richtigen Grund abgelehnt;
Verzeichniseigentum je Paket samt Requires-Kette (`unowned-dirs.sh`, Befund UNOWNED bleibt benannt sichtbar); rpmlint (jedes E = rot, W erlaubt).


### Snapshot (Testbauten ohne Tag)

`snapshot.yml` (Entwurf, von einer Person per `workflow_dispatch` gestartet: `repo`, `ref` = `main` oder eine volle Commit-SHA, die Vorfahr von origin/main ist (Branches und Tags werden im ersten Job vor Bau und Signatur abgelehnt; `scripts/snapshot-check-ref.sh`, Test `scripts/test_snapshot_ref.sh`), `package`, `bins`, `key_ref`) baut EIN Repository in der CI (ohne Secrets). Der Job `sign` prüft vor dem ersten Secret nochmals, dass der gebaute Commit (jeder Bau schreibt ihn auf) dem geprüften entspricht (`scripts/snapshot-verify-built.sh`). Signiert wird in der Umgebung `apt-signing` (dieselben Secrets, nichts Neues). Danach liegen die rpm-Dateien samt `.rpm.asc` im rollenden Vorab-Release `snapshot` dieses Repositorys (3 Versionen je Paket und Architektur, `scripts/snapshot-retain.sh`).
Version: `<nächste>~snapshot.<UTC-Zeit>.g<sha7>` (`scripts/snapshot-version.sh`; sortiert nach der letzten und vor der nächsten Release). `publish.yml` nimmt es NICHT auf (nur Releases mit Versions-Tag kommen in den einen Kanal `rpm/stable`): es ist ein Download für Tester. Nie geht etwas lokal Gebautes hinein.
Die Prüfung des Schlüssels nutzt `scripts/pubkey.sh` (genau ein Primärschlüssel, der festgelegte Fingerabdruck), die Signaturprüfung `scripts/check-rpm-signed.sh` (`rpm -K` allein meldet für ein UNSIGNIERTES Paket Erfolg; verlangt wird der Text `digests signatures OK`). Vor dem Signieren von `freesynergy-release` läuft `scripts/check-release-pkg.sh` (eigener Job `release-check` OHNE Environment und Secrets; das Paket wird nie entpackt: der Payload wird aufgelistet und muss genau Schlüsseldatei und Repo-Datei als reguläre Dateien enthalten, dann wird jede nach stdout gelesen; beide Dateien exakt root:root, 0644 mit den erwarteten Flags (Repo-Datei `%config(noreplace)`); keine Scriptlets, Trigger, Obsoletes oder Conflicts, soweit der prüfende rpm sie kennt: `release-check` läuft in einem per Digest festgelegten Fedora-45-Container (rpm 6.1, kennt auch `%preuntrans`/`%postuntrans`); das Skript lehnt einen rpm ohne diese Tags ab; keine Abhängigkeiten außer `rpmlib()` und den eigenen `config()`/Namens-Provides; der Schlüssel ist der festgelegte Primärschlüssel; die Repo-Datei hat eine strenge Zeilenform (keine Fortsetzungszeilen, keine Leerzeichen um `=`) und genau die erwarteten `baseurl`, `enabled`, `gpgcheck`, `repo_gpgcheck`, `gpgkey`). Der Schlüssel-Job `sign` vergleicht nur die sha256 des Pakets mit der von `release-check` freigegebenen.

## Crates-only deploy (`crates.yml`; Entwurf, nie gelaufen)

Was er tut: er legt einen neuen `crates/`-Baum (den sparse crate index, `config.json`, `MANIFEST.sha256`, die Klassendatei `crates-class.tsv` und die `.crate`-Dateien) in die Pages-Seite, OHNE den Signier-Job: kein Environment, keine Secrets, kein Schlüssel. Er signiert nichts. Ein Pages-Deploy ersetzt die ganze Seite, darum übernimmt er die signierten `apt/`, `rpm/` und die obersten Dateien der LIVE-Seite unverändert und fügt nur `crates/` hinzu.

Reihenfolge:
1. Ein Mensch startet einmal den vollen `publish` (mit dem Signier-Job): das legt `apt/` und `rpm/` auf die Live-Seite. Das ist die Vorbedingung; ohne sie schlägt `crates.yml` fehl.
2. Danach läuft `crates.yml`, beim ersten Mal mit `dry_run` (Standard), dann ohne.
3. Jeder spätere volle `publish` nimmt das Live-`crates/` mit (Job `carry-crates`, siehe unten); mit `with_crates` nimmt er stattdessen den neuen Baum des genannten Runs.

Inputs:
1. `crates_run_id`: die Run-ID des `index-nightly`-Runs von `FreeSynergy-Net/fs-tool-release`, der den crates-Baum gemacht hat (nur Ziffern; der Run muss ein erfolgreicher Run dieses Workflows auf `main` sein, dieselbe Prüfung wie in `publish.yml`).
2. `key_ref`: voller Commit-SHA von fs-release, aus dem `release-signing-key.asc` gelesen wird (wie in `publish.yml`; der Fingerabdruck ist im Workflow festgelegt).
3. `crates_artifact`: der Artifact-Name in diesem Run, Standard `crates-site` (der Name, den `index-nightly` heute benutzt).
4. `dry_run`: standardmäßig an: die zusammengesetzte Seite wird als gewöhnliches Artifact `crates-only-site` hochgeladen und NICHT deployt.

Was er prüft:
1. Job `fetch-signed` (ohne Deploy-Rechte): `scripts/fetch-site.sh` lädt nur die Dateien, die ein SIGNIERTER Index nennt, nie eine Verzeichnisliste: `InRelease`/`Release.gpg` -> `Release` -> `Packages` -> jede `.deb`; `repomd.xml.asc` -> `repomd.xml` -> `primary` -> jede `.rpm`; jede Signatur wird mit dem festgelegten Schlüssel geprüft, bevor einem Namen darin gefolgt wird, jede Datei wird beim Ankommen gegen ihren Hash geprüft. Nur https, keine Umleitung, höchstens 2 GiB und 20000 Dateien, kein Name mit `..`, `.` oder absolutem Pfad. Dann `scripts/verify-site.sh`: `verify-apt.sh` je Suite, `verify-repomd.sh`, `check-rpm-signed.sh` für jede `.rpm`, und die obersten Dateien (`index.html`, die apt-Schlüssel- und Quelldateien, `rpm/freesynergy.repo`, `rpm/RPM-GPG-KEY-freesynergy`) müssen Byte für Byte das sein, was `make-site.sh` und `pubkey.sh` aus dem geprüften Baum und dem festgelegten Schlüssel machen; `rpm/freesynergy-release.noarch.rpm` muss signiert und gleich dem Paket im Kanal sein. Der Baum muss GENAU die genannten Dateien enthalten (keine zusätzliche, keine fehlende Datei, kein Link).
2. Job `fetch-crates`: die Run-Metadaten, dann `scripts/verify-crates.sh` (`MANIFEST.sha256` nennt genau die Nicht-`.crate`-Dateien mit ihrer sha256; der `cksum` jeder Index-Zeile ist die sha256 der `.crate`, die sie nennt; keine zusätzliche und keine fehlende `.crate`), dann `scripts/verify-crate-attestations.sh`. Jede `.crate` hat EINE Klasse, die aus der Datei `crates-class.tsv` des Erzeugers GELESEN wird (nie aus einer fehlenden Attestation geschlossen): `attested` oder `imported` (siehe "Klassen von Crates" unten).
3. Job `assemble` (nur auf `main`; nur `contents: read`, KEIN `id-token`, kein Pages-Recht): `scripts/assemble-site.sh` baut EINE Seite; `apt/`, `rpm/` und die obersten Dateien müssen Byte für Byte gleich dem Geprüften sein (rekursive sha256-Liste vorher und nachher, und gleich der Liste, die der prüfende Job festgehalten hat); `crates/` ist neu. Dann prüft `fetch-site.sh --check-unchanged`, dass sich die signierten Wurzeln der Live-Seite seit dem Laden nicht geändert haben. Mit `dry_run` wird die Seite als gewöhnliches Artifact hochgeladen, ohne es als Pages-Artifact (`upload-pages-artifact`).
4. Job `deploy` (nur auf `main` und nur ohne `dry_run`): `deploy-pages` ALLEIN, kein Checkout und kein Run-Schritt. Er ist der einzige Job mit `id-token: write` und `pages: write`; so läuft kein Skript dieses Repos mit einem Token, das OIDC-Tokens ausstellen kann. Der ganze Workflow hält die Concurrency-Gruppe `pages` (keine Gruppe am Job), darum trennt kein anderer Deploy die Unverändert-Prüfung vom Deploy. `scripts/check-crates-workflow.sh` hält diese Form.

Klassen von Crates (`scripts/verify-crate-attestations.sh`; die beiden Listen sind DATEN dieses Repos, gelesen in der geprüften Fassung dieses Repos und nie aus dem heruntergeladenen Baum):
1. `crates-class.tsv` (wie die Index-Dateien in `MANIFEST.sha256` genannt; Pflicht; vom Erzeuger geschrieben): eine Zeile je `.crate`, keine andere Zeile, mit TAB getrennt: `name`, `version`, `class`, `sha256` (gleich dem `cksum` der Index-Zeile), `provenance`. Die Provenienz von `attested` ist `<Repository-URL>#<Tag>#<40-hex Signer-Commit>`; die von `imported` ist `import:<40-hex Commit der eingefrorenen Referenz>`. Die Datei muss genau die `.crate`-Dateien des Index abdecken.
2. Klasse `attested`: der Crate-Name muss in `data/crate-sources.toml` stehen (Crate-Name -> das EINE Repository, das ihn attestieren darf); ein Name, der nicht dort steht, wird abgelehnt. `gh attestation verify` läuft wie bisher (Owner, Signer-Workflow von fs-tool-release, Predicate-Type, OIDC-Issuer und Host), und das ausgegebene JSON wird noch einmal geprüft: Subject-Name und Digest gleich der Datei, GitHub-gehosteter Runner, `sourceRepositoryURI` GLEICH dem eingetragenen Repository (nicht irgendein Repository der Organisation), `sourceRepositoryRef` gleich `refs/tags/v<version>` und der Signer-Commit gleich dem in `crates-class.tsv` genannten. Eine fehlende Attestation ist rot.
3. Klasse `imported` (Crates aus dem alten Index, gebaut vor der Attestation und unverändert ausgeliefert; NICHT attestiert, Integrität nur durch den eingetragenen Hash): das genaue Tripel (Name, Version, sha256) muss in `data/crate-import.toml` stehen; eine Datei, deren Tripel nicht dort steht, wird abgelehnt. Es wird keine Attestation behauptet. Eine Version hat eine Klasse und einen Hash: eine `attested`-Crate darf nie ein (Name, Version) tragen, das die Importliste hält, und ein importierter Name darf nicht in `data/crate-sources.toml` stehen. Nach dem Löschen des alten Index ist `data/crate-import.toml` die EINZIGE Integritätsquelle dieser Bytes. Beide Datendateien sind leer ausgeliefert; der echte Inhalt kommt aus fs-tool-release.
4. Texte sagen für Klasse `imported` "imported, not attested", nie "attested".

Was er NICHT tut: er signiert nichts und ändert nichts in `apt/` oder `rpm/`; er schaut in eine `.crate` nicht weiter als bis zu ihrem Hash und ihrer Attestation; er vertraut den Listen dieses Repos (sie kommen aus der geprüften Fassung dieses Repos; die signierte Liste von fs-tool-release, die die von Hand gepflegte Datei ersetzen wird, gibt es noch nicht); er schützt nicht gegen jemanden, der den Workflow oder die Skripte ändern kann.

Mitnehmen in `publish.yml`: Job `carry-crates` (keine Secrets, kein Schlüssel) führt `fetch-site.sh ... crates` (Namen aus `MANIFEST.sha256` und den Index-Zeilen), `verify-crates.sh` und `verify-crate-attestations.sh` auf dem Live-`crates/` aus; Job `assemble` kopiert es nur dann in die Seite, wenn seine sha256-Liste gleich der ist, die `carry-crates` festgehalten hat. Der Job `recheck-crates` (`contents: read`, kein `id-token`) lädt danach als letzten Schritt vor `deploy` das Live-`crates/` noch einmal und vergleicht seine sha256-Liste mit der festgehaltenen (`scripts/recheck-live-crates.sh`); ein Crates-only-Deploy, der dazwischen gelandet ist, macht den Run rot, statt vom älteren Baum ersetzt zu werden. `deploy` ist `deploy-pages` allein. Ein Run mit `deploy` an hält die Concurrency-Gruppe `pages` für den ganzen Run (wie `crates.yml`); wartet er auf die Signier-Freigabe, wartet ein Crates-only-Run mit. Ein Live-`crates/`, das die Prüfung nicht besteht, macht den Run rot. Noch kein `crates/` auf der Live-Seite = ein Hinweis, nichts mitzunehmen.

Grenzen beim Laden: `fetch-site.sh` begrenzt auch EINE Datei nach ihrer Art (`MAX_FILE_BYTES` oben: `.crate`, `.deb`, `.rpm`, alles andere), zusätzlich zu den Grenzen für einen ganzen Lauf.

Tests: `scripts/test_crates_only.sh` (eine lokale Testseite, gebaut mit den Skripten dieses Repos, Wegwerf-Schlüssel, ein lokaler Server auf 127.0.0.1; jede Ablehnungs-Zeile hat einen Mutanten, der sie grün macht) `scripts/check-crates-workflow.sh` (Form von `crates.yml`) und `scripts/test_publish_assemble.sh` (Form von `publish.yml`, mit dem Prüf-Job). Offene Punkte: siehe CHECKLIST.md, Abschnitt "Crates-only deploy".

## GitHub Pages einschalten (Eigentümer, einmalig; nicht durch Agenten)

Repository `FreeSynergy-Net/Repository` > Settings > Pages > Build and deployment > Source: **GitHub Actions**. Dann den Workflow `publish` starten (Actions > publish > Run workflow, `deploy` anhaken).
