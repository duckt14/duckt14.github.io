# enricoturletti.com

Sito personale di Enrico Turletti, costruito con [Quarto](https://quarto.org) e gestito con il pannello [Sveltia CMS](https://sveltiacms.app).
GitHub Actions lo genera e lo pubblica a ogni push sul branch `main`.

## Aggiornare il sito (uso quotidiano)

1. Apri il progetto in RStudio (`enricowebtest.Rproj`).
2. Nel Terminale di RStudio avvia l'anteprima:
   ```
   quarto preview --profile preview
   ```
   Il profilo `preview` mostra anche le schede segnate come bozza; senza `--profile preview` vedi il sito esattamente com'è pubblicato.
3. In **Chrome** (o Edge) apri `http://localhost:PORTA/admin/`, usando la porta indicata dal comando precedente.
4. Clicca **Work with Local Repository** e scegli la cartella del sito.
5. Modifica, aggiungi o cancella schede e salva. L'anteprima si aggiorna da sola.
6. Quando sei soddisfatto, dal pannello **Git** di RStudio fai *Commit* e *Push*.
   Dopo un paio di minuti il sito online è aggiornato (lo stato si vede nella scheda *Actions* su GitHub).

## Dove sta ogni cosa

| Cartella / file | Contenuto |
|---|---|
| `index.md` | Homepage: bio e contatti |
| `artworks/` | Una scheda per ogni opera |
| `events/` | Una scheda per ogni evento, con le opere esposte |
| `lab/` | Una scheda per ogni progetto hardware/software |
| `library/` | Una scheda per categoria (Books, Music, Films…) |
| `_data/cv.yml` | Contenuto del CV (pagina web e PDF) |
| `artworks.md`, `events.md`, `lab.md`, `library.md` | Nome e posizione delle sezioni nel menu |
| `images/` | Immagini (quelle caricate dal pannello finiscono in `images/uploads/`) |
| `admin/config.yml` | Struttura dei moduli del pannello |
| `_filters/site.lua` | Motore che costruisce le pagine e i collegamenti automatici |
| `assets/site.css` | Grafica |

## Campi obbligatori e uniformità

Ogni tipo di scheda ha campi obbligatori: il pannello non salva una scheda incompleta.
Quando il sito viene generato (`quarto render` o `quarto preview`), le schede incomplete già esistenti sono elencate nel terminale con la riga `[site] INCOMPLETE …`.
Un evento incompleto resta visibile sul sito, ma non entra nel CV finché non è completo.

Le sezioni del CV hanno un **tipo** (Formazione, Attività didattica, Collaborazioni di ricerca, Conferenze, Pubblicazioni, Competenze, Mostre, Collezioni).
Il tipo decide i campi di ogni voce e lo schema con cui la voce viene scritta, così tutte le voci di una sezione si leggono allo stesso modo.
Mostre e Collezioni si compilano da sole, dagli Events e dagli Artworks.

## Collegamenti automatici

- Nella scheda di un **evento** scegli le opere esposte: la voce *Exhibited at* della scheda dell'opera si compila da sola.
- Nella scheda di un'**opera** scegli gli strumenti del Lab usati: nella scheda del progetto Lab compare *Used in*.
- Nel **CV**, una sezione con *Contenuto automatico = Elenco degli Events* si costruisce dagli eventi
  (si può escludere un evento con *Non mostrare nel CV*).
