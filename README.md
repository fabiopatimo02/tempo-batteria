<div align="center">

<img src="immagini/copertina.png" alt="Tempo Batteria" width="100%">

# 🔋 Tempo Batteria

**Quanto dura ancora il Mac, in ore e minuti, nella barra dei menu. Solo i numeri, senza icona. In carica, i watt che entrano.**

![Versione](https://img.shields.io/badge/versione-1.9-0D8C9E)
![macOS](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138?logo=swift&logoColor=white)
![Dipendenze](https://img.shields.io/badge/dipendenze-nessuna-2ea44f)
![Lingua](https://img.shields.io/badge/lingua-italiano-009246)

[Cosa fa](#-cosa-fa) · [Come si legge](#-come-si-legge) · [Installazione](#-installazione) · [Come funziona](#%EF%B8%8F-come-funziona) · [Novità](#-novità) · [I prompt usati](#-i-prompt-che-lhanno-creato)

</div>

---

## ✨ Cosa fa

| | |
|---|---|
| ⏱️ **Autonomia** | Ore e minuti che restano, calcolati sul consumo vero degli ultimi 10 minuti. |
| 🔌 **Potenza in ingresso** | Col caricatore attaccato mostra i watt che entrano davvero. |
| 🟢 **Caricamento ottimizzato** | I watt diventano verdi quando macOS mette in pausa la carica per proteggere la batteria. |
| 🟠 **Caricatore che non basta** | I watt diventano arancioni se la batteria cala anche in carica. |
| 📈 **Andamento della ricarica** | Nel menu dice se la ricarica è in aumento, stabile, in calo o ferma, e prova a spiegare perché cala. |
| 🔋 **Limite di ricarica all'80%** | Una voce del menu lo accende e lo spegne con un clic, senza password. Se la batteria è sopra l'80%, scende anche col caricatore attaccato e poi resta lì: la barra e il menu dicono tra quanto ci arriva. |
| ❤️ **Salute della batteria** | Nel menu, la capacità massima ufficiale di macOS e se è tutto normale. |
| 🔁 **Va e viene** | Nel menu avvisa se il caricatore si stacca e riattacca da solo. |
| 🔔 **Avvisi** | Un suono all'80%, e un altro suono al 100%. |
| 🕑 **Tempo in uso** | Nel menu dice da quanto stai usando il Mac dopo l'ultimo stop, e a che ora l'hai riattivato. |
| 🗂️ **App aperta da più tempo** | Nel menu, l'icona e il nome dell'app che è aperta da più tempo, e da quanto. Con un clic si apre. |
| 📋 **Menu** | Tempo alla carica completa, percentuale, consumo medio, potenza del caricatore: ogni voce ha la sua icona. |
| 🪶 **Leggero** | Si aggiorna ogni 10 secondi e ridisegna solo se il testo cambia. |

> [!NOTE]
> Serve un **Mac portatile**. Legge i dati della batteria direttamente dal Mac: nessuna connessione a Internet, nessun permesso da dare.

---

## 👀 Come si legge

<img src="immagini/stati.png" alt="Autonomia, watt in ingresso, caricamento ottimizzato, caricatore che non basta" width="100%">

| Nella barra | Significato |
|---|---|
| `3:45` | A batteria: restano **3 ore e 45 minuti** |
| `65 W` | In carica: entrano **65 watt** |
| `19 W` verde | Carica in pausa per il **caricamento ottimizzato** o il limite di carica |
| `19 W` arancione | Il caricatore **non basta**: la batteria cala lo stesso |
| `~10 min` in verde | La batteria scende apposta verso l'80%: quanto manca. Oltre l'ora, `~1:20` |
| `0 W` | Il caricatore è attaccato ma non dà corrente |

**Nel menu** i watt che entrano, il caricatore e l'andamento della ricarica hanno ognuno la sua riga e la sua icona. L'andamento è una riga sola: qui sotto si vede nelle sue tre versioni, con valori d'esempio.

<img src="immagini/menu.png" alt="Le righe del menu con le loro icone" width="420">

**Andamento della ricarica:** confronta la potenza che entra nella batteria adesso con quella di qualche minuto fa, fino a 10. Nei primi 4 minuti scrive "lo sto misurando".

| Nel menu | Significato |
|---|---|
| `Ricarica in aumento: 27 → 44 W alla batteria` | La ricarica si sta potenziando |
| `Ricarica stabile: 45 W alla batteria` | Nessun cambiamento importante |
| `Ricarica in calo: 43 → 24 W alla batteria · normale sopra l'80%` | Il Mac rallenta da solo per proteggere la batteria |
| `Ricarica ferma all'80%` | Il caricatore è attaccato, ma la batteria non si sta caricando |
| `Ricarica assente: la batteria cala` | Il caricatore non basta |
| `Ricarica finita` | Batteria al 100% |
| `… · batteria calda`, `il Mac consuma di più`, `arriva meno corrente` | Il motivo più probabile del calo sotto l'80% |

I watt alla batteria sono meno di quelli nella barra: il resto lo usa il Mac.

**Limite di ricarica (nel menu):** è lo stesso di Impostazioni > Batteria. Lo gestisce macOS, quindi vale anche a Mac in stop o con l'app chiusa. Da spento il Mac carica fino al 100%. Se il tuo Mac non lo permette, la voce non compare.

**Tempo in uso (nel menu):** `In uso da 2h 2m` e, sotto, `Riattivato alle 2:23`. Riparte da zero a ogni stop. I risvegli brevi a schermo spento, che macOS fa da solo, non contano. Se il Mac non è mai andato in stop, conta da quando è acceso.

**App aperta da più tempo (nel menu):** `Safari 2g 3h 29m`. Guarda solo le app con un'icona nel Dock, senza il Finder che è sempre aperto. Il tempo parte da quando l'hai aperta e comprende gli stop.

---

## 📦 Installazione

**Serve:** macOS 13 o più recente e gli strumenti per sviluppatori di Apple.

```bash
xcode-select --install          # solo la prima volta, se non li hai
git clone https://github.com/fabiopatimo02/tempo-batteria.git
cd tempo-batteria
./installa.sh
```

L'installazione compila l'app, la mette in `~/Applications` e la fa partire a ogni accensione del Mac.

**Riavviarla o aggiornarla:** di nuovo `./installa.sh`.
**Toglierla:** `./disinstalla.sh` (sposta tutto nel Cestino).

---

## ⚙️ Come funziona

```mermaid
flowchart LR
    A[Batteria del Mac] -- energia rimasta --> C[Tempo Batteria<br>barra dei menu]
    B[Consumo del Mac<br>ultimi 10 minuti] --> C
    D[Caricatore] -- watt in ingresso --> C
    C -- 80% e 100% --> E[Suoni]
```

**Il calcolo:** energia rimasta nella batteria divisa per il consumo medio degli ultimi 10 minuti.

| File | Cosa fa |
|---|---|
| [`TempoBatteria.swift`](TempoBatteria.swift) | Tutta l'app: legge la batteria, calcola l'autonomia, scrive nella barra e suona gli avvisi. |
| [`installa.sh`](installa.sh) | Compila l'app e attiva l'avvio automatico. |

**Prove:**

```bash
APP="$HOME/Applications/Tempo Batteria.app/Contents/MacOS/TempoBatteria"
"$APP" --stampa        # scrive i dati di adesso
"$APP" --prova-suoni   # fa sentire i due avvisi
"$APP" --prova-andamento   # controlla l'andamento con dati finti
"$APP" --prova-uso     # controlla il tempo in uso
```

---

## 🆕 Novità

| Versione | Data | Cosa è arrivato |
|---|---|---|
| **1.9** | 01/01/2027 | Nel menu, il **limite di ricarica all'80%** da accendere e spegnere con un clic, e la **salute della batteria**. Se la batteria è sopra l'80%, la barra dice **quanto manca** (`~10 min`) invece di `0 W`. Al 100% c'è solo un suono, senza più la voce |
| **1.8** | 29/12/2026 | Nel menu ogni dato ha la sua riga e la sua icona: autonomia, consumo medio, batteria o alimentatore, tempo in uso, ora in cui il Mac si è riattivato. C'è anche l'app che consuma di più. Watt che entrano, caricatore e andamento della ricarica sono tre righe separate, e l'andamento si vede sempre col caricatore attaccato |
| **1.7.1** | 29/12/2026 | L'app aperta da più tempo ha la sua icona, come nel menu Batteria di macOS, e con un clic si apre. Oltre un giorno si leggono anche i minuti: `2g 10h 58m` |
| **1.7** | 29/12/2026 | Nel menu, l'app aperta da più tempo. |
| **1.6.1** | 29/12/2026 | Il tempo in uso è scritto come `2h 26m`, così non si confonde con un orario |
| **1.6** | 29/12/2026 | Nel menu, da quanto il Mac è in uso dopo l'ultimo stop |
| **1.5** | 25/12/2026 | Andamento della ricarica nel menu: in aumento, stabile o in calo, con il motivo. Niente più falso "va e viene" appena attacchi il caricatore |
| **1.4** | 25/12/2026 | Watt in verde durante il caricamento ottimizzato, con una riga nel menu |
| **1.3** | 23/12/2026 | Anche l'autonomia è in carattere condensato, come i watt: occupa meno spazio |
| **1.2** | 19/12/2026 | Watt in arancione, senza simboli, quando il caricatore non basta |
| **1.1** | 16/12/2026 | Suoni all'80% e al 100%, avviso se il caricatore va e viene |
| **1.0** | 16/12/2026 | Autonomia in ore e minuti, watt in ingresso, tempo alla carica completa |

---

## 💬 I prompt che l'hanno creato

Il progetto è nato chiedendo le cose a Claude, una alla volta. Questi sono i messaggi principali, in ordine:

<details>
<summary><b>Mostra i 6 prompt</b></summary>

1. L'app coconut battery ha l'icona della status bar che ha una batteria e accanto la durata di quanto mi rimane ancora il mac acceso. se puoi semplicemente rimuovere l'icona della batteria e lasciare solo i numeri accanto
2. no claude mi interessa il tempo rimanente di autonomia, non la percentuale
3. compatta il testo del wattaggio con la versione condensed del font
4. quando è in carica, al posto della durata di autonomia, non mostrare nulla, mostra solo la potenza di input, e vorrei che si vedesse nel menu che si apre cliccando l'icona il tempo alla carica completa
5. mi indica 0W ma ho attaccato un caricatore da 19W, c'è qualcosa che non va
6. usa un punto esclamativo senza triangolo per la batteria, così usiamo meno spazio

</details>

> [!IMPORTANT]
> I dati della batteria e il limite di ricarica passano da una parte di macOS non documentata: con un aggiornamento, o su Mac molto diversi, alcuni valori potrebbero mancare.

---

<div align="center">
<sub>Fatto su un Mac, in italiano, con Claude Code. Licenza MIT.</sub>
</div>
