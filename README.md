# 9Remote Fedora Friendly

Pacchettizzazione comunitaria di **9Remote** in formato RPM per Fedora. Il codice dell'applicazione viene prelevato dal repository upstream [`decolua/9remote`](https://github.com/decolua/9remote); questo repository contiene l'automazione RPM e la documentazione, non un fork del codice applicativo.

> Distribuzione non ufficiale e non affiliata ai maintainer di 9Remote. Il pacchetto non è firmato digitalmente.

## Perché un repository separato

Nel branch `main` upstream non è presente una GitHub Action per generare RPM. Lo script `desktop/scripts/build-linux.sh` produce `.deb` e `.AppImage`, passando a Tauri `--bundles deb` oppure `--bundles deb,appimage`: non chiede mai il bundle `rpm`. Anche `desktop/scripts/collect-artifacts.sh` raccoglie solo `.deb` e `.AppImage`. Inoltre, `desktop/src-tauri/tauri.conf.json` dichiara requisiti Linux solo per Debian.

La pipeline di questo repository compila il tag della release upstream in un container Fedora 45 e richiede esplicitamente il bundle RPM a Tauri. Aggiunge i requisiti Fedora (`webkit2gtk4.1` e `libayatana-appindicator-gtk3`) e ricrea l'RPM con `rpmbuild`: il backend RPM di Tauri non valorizza il campo `Packager`, quindi il passaggio aggiuntivo registra correttamente il maintainer. Disattiva la generazione degli artefatti di aggiornamento firmati: la chiave privata di 9Remote non è disponibile e non serve per distribuire l'RPM.

## Download e installazione

1. Apri la pagina [Releases](https://github.com/pixel3design-hub/9remote-Fedora-Friendly/releases) e scarica l'RPM della versione desiderata.
2. Installalo con DNF, che risolve le dipendenze dichiarate:

   ```bash
   sudo dnf install ./9remote-<versione>-1.x86_64.rpm
   ```

Il pacchetto è prodotto nel container **Fedora 45** per **x86_64**. I requisiti runtime principali dichiarati sono `webkit2gtk4.1` e `libayatana-appindicator-gtk3`. L'RPM registra come Packager **Cristiano Gariboldo (pixel3design-hub)**, nome pubblico del profilo GitHub; non è inclusa un'email privata. L'RPM è unsigned: verifica il checksum `SHA256SUMS` allegato alla Release prima dell'installazione. Il checksum rileva download corrotti, ma non sostituisce una firma verificata.

## Automazione delle release

Il workflow **Build Fedora RPM** viene eseguito automaticamente ogni giorno alle **00:01 UTC**. Controlla l'ultima release stabile pubblicata su `decolua/9remote`; se la corrispondente release RPM non esiste ancora o non contiene l'RPM atteso con il relativo checksum, compila il sorgente e pubblica la release. Se entrambi gli asset sono presenti, termina senza ricompilare.

È possibile avviarlo anche da **Actions → Build Fedora RPM → Run workflow**:

- lascia `upstream_tag` vuoto per usare l'ultima release stabile;
- oppure specifica un tag upstream, ad esempio `v3.0.31`;
- seleziona `force_rebuild` per rigenerare e sostituire l'RPM già pubblicato per quella versione.

Per ogni build la pipeline:

1. usa il tag della release upstream, non il branch `main`;
2. verifica che la versione del tag coincida con quelle in `tauri.conf.json`, `Cargo.toml` e `desktop/package.json`;
3. usa le icone indicate dalla configurazione Tauri di quello stesso tag e verifica che i file esistano;
4. aggiunge i requisiti RPM Fedora, imposta il maintainer e controlla i metadata del pacchetto finale;
5. genera `SHA256SUMS` e crea la Release con il **testo delle release note upstream copiato**.

Il workflow richiede il permesso `contents: write` per creare le Release. I tag pubblicati hanno formato `9remote-<versione>-rpm`.

### Dipendenze di compilazione Fedora

Il container Fedora installa `webkit2gtk4.1-devel`, `libayatana-appindicator-gtk3-devel`, `gtk3-devel`, `librsvg2-devel`, `rpm-build`, `cpio` e le dipendenze Rust/Tauri necessarie. La ricostruzione finale dell'RPM consente di registrare `Packager` e lascia attivi i controlli automatici delle dipendenze ELF di RPM. Fedora è fissato alla major release 45; Rust stable e Tauri CLI 2.x seguono invece le versioni correnti compatibili, quindi build successive non sono garantite bit-per-bit identiche.

## Limiti

- L'upstream non fornisce oggi un RPM né una pipeline Actions RPM; questa pipeline crea un pacchetto aggiuntivo, senza modificare il repository upstream.
- Il workflow costruisce solo RPM x86_64 con Fedora 45; versioni precedenti di Fedora non sono garantite.
- Il pacchetto usa la configurazione applicativa upstream, incluso il suo endpoint di aggiornamento desktop. Non equivale a un fork autonomo di 9Remote.
- Prima di ogni distribuzione verificare la Release e provare l'installazione su Fedora pulita.
- Segnalare problemi di packaging in [Issues](https://github.com/pixel3design-hub/9remote-Fedora-Friendly/issues); i problemi dell'applicazione vanno segnalati a [decolua/9remote](https://github.com/decolua/9remote/issues).
