# WebpageSave

Kleine macOS-tool om een webpagina als PDF of als `.webarchive` op te slaan met WebKit, met optionele extra PDF, `.txt`- en `.png`-sidecars.

## Vereisten

- macOS (gebruikt WebKit en AppKit)
- Swift 5.5 of nieuwer (Xcode Command Line Tools is voldoende: `xcode-select --install`)

## Gebruik

```bash
./save-webpage.swift https://example.com --format pdf
./save-webpage.swift https://example.com --format webarchive --also-pdf --txt --png
./save-webpage.swift ./lokale-pagina.html --output ./uitvoer/pagina.pdf --txt
```

## Batch testen

Voor batchtests staat er een manifest in [test-webpages.tsv](./test-webpages.tsv) en een runner in [save-webpages.zsh](./save-webpages.zsh).

```bash
zsh ./save-webpages.zsh ./test-webpages.tsv ./saved-pages
```

Iedere regel in het manifest gebruikt tab-gescheiden velden:

```text
slug<TAB>source<TAB>format<TAB>sidecars<TAB>wait<TAB>width
```

Per entry maakt de runner een eigen directory aan, bijvoorbeeld:

```text
saved-pages/
  delayed-text/
  long-scroll/
  feature-layout/
  canvas-report/
```

In iedere map schrijft de runner:

- `page.pdf` en/of `page.webarchive`
- optioneel `page.txt`
- optioneel `page.png`
- `source.txt` met de gebruikte bron en instellingen

Opties:

- `--format pdf|webarchive` kiest het uitvoerformaat. Standaard is `pdf`.
- `--output BESTAND` kiest het uitvoerpad. Zonder deze optie wordt een bestandsnaam in de huidige map afgeleid.
- `--wait SECONDEN` wacht extra na `didFinish`, handig voor pagina's die nog client-side renderen. Standaard is `2`.
- `--width PIXELS` stelt de renderbreedte in. Standaard is `1280`.
- `--also-pdf` schrijft naast een `webarchive` ook een extra `page.pdf`.
- `--txt` schrijft naast het hoofdbestand ook een doorzoekbare `.txt` met de zichtbare pagina-inhoud.
- `--png` schrijft naast het hoofdbestand ook een `.png`-snapshot van de gerenderde pagina.

## Opmerkingen

- Dit script gebruikt de ingebouwde macOS WebKit API's, dus er zijn geen extra npm-pakketten nodig.
- Voor externe websites is netwerktoegang nodig op het moment dat je het script uitvoert.
- Een `.webarchive` is vooral handig op macOS en werkt het best in Safari/WebKit-omgevingen.
- PDF is vaak goed genoeg als visuele kopie, maar interactieve widgets, lazy-loaded inhoud, canvassen of lastige CSS kunnen soms net anders renderen. Een `.png` is dan een handige pixel-back-up.
- Voor tekstueel zoeken en latere verwerking is een `.txt`-sidecar meestal de meest robuuste keuze.
- Voor voorspelbare tests zijn er lokale fixtures toegevoegd in [test-pages](./test-pages), zodat je niet van internet afhankelijk bent.
