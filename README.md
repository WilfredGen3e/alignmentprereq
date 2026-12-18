# alignmentprereq

PowerShell-module **AlignmentReadiness**: laat per Microsoft 365-tenant zien wat je veilig kunt inschakelen vóór alignment met de baseline, en ruimt gericht op. Alles loopt via één interactief menu.

## Installeren (macOS / Linux)

Vereist: [PowerShell 7.4+](https://aka.ms/powershell) en `curl`.

```sh
curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh
```

Specifieke versie of direct vanaf een branch:

```sh
curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh -s -- --version 0.1.0
curl -fsSL https://raw.githubusercontent.com/WilfredGen3e/alignmentprereq/main/install.sh | sh -s -- --branch main
```

Het script installeert ook de benodigde modules (`Microsoft.Graph.Authentication`, `ExchangeOnlineManagement`).

## Gebruik

```powershell
alignment
```

Dat is het enige commando dat je hoeft te onthouden. Bij het starten controleert het menu of de benodigde modules aanwezig zijn (en biedt aan ze te installeren) en of er een nieuwere versie is. Daarna kies je met cijfers wat je wilt zien of doen.

| Nummers | Groep |
| --- | --- |
| 1–9 | Toegang (app-registratie, certificaat) |
| 10–19 | Uitlezen |
| 20–89 | Acties (altijd met selectie en bevestiging) |
| 90–99 | Module (bijwerken, vereisten, versie) |

## Bijwerken

Via het menu (optie 90) of:

```powershell
Update-AlignmentReadiness
```

## Ontwikkelen

- Nieuwe menuoptie: een bestand in `AlignmentReadiness/Options/` dat `Register-AlignmentMenuOption` aanroept.
- Tests: `Invoke-Pester ./Tests`
- Release: verhoog `ModuleVersion` in het manifest, tag `vX.Y.Z` en push de tag. GitHub Actions bouwt de pakketten.

Zie [docs/PRD.md](docs/PRD.md) voor de volledige productbeschrijving.
